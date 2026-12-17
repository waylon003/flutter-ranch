import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:ranch_core/ranch_core.dart';

/// 复刻并收口自旧版 moxton-camera `BleProvisionController` 与 `DeviceProfileResolver`：
/// 保留 Nordic UART 风格 Service/Control/Status UUID、分片写入 (`ble_chunk`)、
/// 粘包/断包 JSON 拼接与局部状态恢复、10s 心跳、以及 `release_session` 释放语义。

final Guid kCameraBleServiceUuid = Guid('6E400001-B5A3-F393-E0A9-E50E24DCCA9E');
final Guid kCameraBleControlUuid = Guid('6E400002-B5A3-F393-E0A9-E50E24DCCA9E');
final Guid kCameraBleStatusUuid = Guid('6E400003-B5A3-F393-E0A9-E50E24DCCA9E');

const int _kBleCommandChunkDataChars = 360;
const int _kBleDirectWriteSafeBytes = 480;

/// 只解析当前广播声明的完整序列号，不使用系统缓存的名称或 MAC 地址。
String? cameraAdvertisedSn(String name, Iterable<List<int>> serviceData) {
  final values = <String>{};
  for (final bytes in serviceData) {
    final text = utf8.decode(bytes, allowMalformed: true);
    for (final field in text.split(RegExp(r'[;&,\s]'))) {
      final pair = field.split('=');
      if (const {'sn', 'device_sn'}.contains(pair.first.toLowerCase())) {
        if (pair.length != 2 || pair.last.isEmpty) return null;
        values.add(pair.last);
      }
    }
  }
  final match = RegExp(
    r'^(?:RV1126B-SHEEP|SheepCounter|Sheep)[-_: ](.+)$',
    caseSensitive: false,
  ).firstMatch(name);
  if (match != null) values.add(match[1]!);
  return values.length == 1 ? values.single : null;
}

String? advertisedCameraSerial(ScanResult result) => cameraAdvertisedSn(
  result.advertisementData.advName,
  result.advertisementData.serviceData.values,
);

bool matchesCameraSerial(ScanResult result, String expected) {
  if (expected.isEmpty || expected.trim() != expected) return false;
  final adv = result.advertisementData;
  return advertisedCameraSerial(result) == expected ||
      (adv.advName == expected && adv.serviceData.isEmpty);
}

enum CameraDeviceKind { hasScreen, noScreen, unknown }

CameraDeviceKind resolveCameraDeviceKind(String? skuId) {
  final normalized = (skuId ?? '').trim().toLowerCase();
  if (normalized.isEmpty) return CameraDeviceKind.unknown;
  const noScreenPatterns = [
    'noscreen',
    'no_screen',
    'headless',
    'without_screen',
  ];
  const hasScreenPatterns = ['screen', 'display', 'with_screen'];
  if (noScreenPatterns.any(normalized.contains)) {
    return CameraDeviceKind.noScreen;
  }
  if (hasScreenPatterns.any(normalized.contains)) {
    return CameraDeviceKind.hasScreen;
  }
  return CameraDeviceKind.unknown;
}

enum CameraBleScanBlockReason {
  bleUnsupported,
  adapterOff,
  permissionDenied,
  startFailed,
}

class CameraBlePermissionReport {
  const CameraBlePermissionReport({
    required this.bluetoothScan,
    required this.bluetoothConnect,
    required this.locationWhenInUse,
  });

  final PermissionStatus bluetoothScan;
  final PermissionStatus bluetoothConnect;
  final PermissionStatus locationWhenInUse;

  bool get canScan =>
      bluetoothScan.isGranted &&
      bluetoothConnect.isGranted &&
      (Platform.isIOS || locationWhenInUse.isGranted);

  bool get shouldOpenSettings =>
      bluetoothScan.isPermanentlyDenied ||
      bluetoothConnect.isPermanentlyDenied ||
      locationWhenInUse.isPermanentlyDenied;
}

class CameraBleScanStartReport {
  const CameraBleScanStartReport({
    required this.started,
    required this.scanSessionId,
    this.blockReason,
    this.message = '',
    this.permissions,
  });

  final bool started;
  final int scanSessionId;
  final CameraBleScanBlockReason? blockReason;
  final String message;
  final CameraBlePermissionReport? permissions;
}

class CameraBleController extends ChangeNotifier {
  final Map<String, ScanResult> _scanResults = <String, ScanResult>{};
  final List<String> _logs = <String>[];
  final StringBuffer _notifyBuffer = StringBuffer();

  StreamSubscription<BluetoothAdapterState>? _adapterSub;
  StreamSubscription<bool>? _scanningSub;
  StreamSubscription<List<ScanResult>>? _scanResultsSub;
  StreamSubscription<BluetoothConnectionState>? _connectionSub;
  StreamSubscription<List<int>>? _notifySub;
  Timer? _keepAliveTimer;
  Timer? _scanFallbackTimer;
  int _scanSeq = 0;
  int _writeSeq = 0;
  bool _gattRecovering = false;

  BluetoothAdapterState adapterState = BluetoothAdapterState.unknown;
  bool isScanning = false;
  bool isBleSupported = true;
  bool _initialized = false;
  bool _disposed = false;
  CameraBleScanStartReport? lastScanStartReport;

  BluetoothDevice? connectedDevice;
  BluetoothConnectionState connectionState =
      BluetoothConnectionState.disconnected;
  BluetoothCharacteristic? _controlChar;
  BluetoothCharacteristic? _statusChar;

  Map<String, dynamic>? lastEvent;
  Map<String, dynamic>? lastStatusData;

  Completer<Map<String, dynamic>>? _statusReadyCompleter;
  final Map<String, List<Completer<Map<String, dynamic>>>> _eventWaiters =
      <String, List<Completer<Map<String, dynamic>>>>{};
  bool keepAliveEnabled = true;

  List<ScanResult> get allResults => _scanResults.values.toList();

  List<ScanResult> get targetResults =>
      allResults.where(_isTargetDevice).toList()
        ..sort((a, b) => b.rssi.compareTo(a.rssi));

  List<String> get logs => List<String>.unmodifiable(_logs);
  String get connectedId => connectedDevice?.remoteId.str ?? '';
  String get connectedSn {
    final sn = lastStatusData?['device_sn'];
    return sn is String && sn == sn.trim() ? sn : '';
  }

  bool get isConnected => connectionState == BluetoothConnectionState.connected;
  bool get isAdapterOn => adapterState == BluetoothAdapterState.on;
  int get scanSessionId => _scanSeq;

  void _resetConnectionState({bool notify = true}) {
    lastStatusData = null;
    lastEvent = null;
    _controlChar = null;
    _statusChar = null;
    stopKeepAlive();
    connectedDevice = null;
    connectionState = BluetoothConnectionState.disconnected;
    _statusReadyCompleter = null;
    _notifyBuffer.clear();
    _clearEventWaiters();
    if (notify) notifyListeners();
  }

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    try {
      isBleSupported = await FlutterBluePlus.isSupported;
    } catch (_) {
      isBleSupported = false;
      return;
    }
    if (!isBleSupported) return;

    _adapterSub = FlutterBluePlus.adapterState.listen((state) {
      adapterState = state;
      notifyListeners();
    });
    _scanningSub = FlutterBluePlus.isScanning.listen((scanning) {
      isScanning = scanning;
      notifyListeners();
    });
    _scanResultsSub = FlutterBluePlus.onScanResults.listen((results) {
      for (final result in results) {
        _scanResults[result.device.remoteId.str] = result;
      }
      notifyListeners();
    }, onError: (Object e) => _addLog('BLE scan error: $e'));
  }

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _adapterSub?.cancel();
    _scanningSub?.cancel();
    _scanResultsSub?.cancel();
    _connectionSub?.cancel();
    _notifySub?.cancel();
    _keepAliveTimer?.cancel();
    _scanFallbackTimer?.cancel();
    _clearEventWaiters();
    unawaited(connectedDevice?.disconnect());
    super.dispose();
  }

  Future<bool> turnOnBluetooth() async {
    if (!Platform.isAndroid) return false;
    try {
      await FlutterBluePlus.turnOn();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openSystemSettings() => openAppSettings();

  Future<CameraBlePermissionReport> requestPermissions() async {
    final scan = await Permission.bluetoothScan.request();
    final connect = await Permission.bluetoothConnect.request();
    final location = await Permission.locationWhenInUse.request();
    try {
      await Permission.nearbyWifiDevices.request();
    } catch (_) {
      // 部分 Android 版本无此权限，忽略即可。
    }
    return CameraBlePermissionReport(
      bluetoothScan: scan,
      bluetoothConnect: connect,
      locationWhenInUse: location,
    );
  }

  Future<CameraBleScanStartReport> startScan({
    Duration timeout = const Duration(seconds: 12),
  }) async {
    await init();
    if (!isBleSupported) {
      final report = CameraBleScanStartReport(
        started: false,
        scanSessionId: _scanSeq,
        blockReason: CameraBleScanBlockReason.bleUnsupported,
        message: '当前设备不支持 BLE',
      );
      lastScanStartReport = report;
      _addLog(report.message);
      notifyListeners();
      return report;
    }
    if (!isAdapterOn) {
      try {
        adapterState = await FlutterBluePlus.adapterState.first.timeout(
          const Duration(milliseconds: 800),
        );
      } catch (_) {}
    }
    if (!isAdapterOn) {
      final report = CameraBleScanStartReport(
        started: false,
        scanSessionId: _scanSeq,
        blockReason: CameraBleScanBlockReason.adapterOff,
        message: '蓝牙未开启，请先打开蓝牙',
      );
      lastScanStartReport = report;
      _addLog(report.message);
      notifyListeners();
      return report;
    }

    final perm = await requestPermissions();
    if (!perm.canScan) {
      final report = CameraBleScanStartReport(
        started: false,
        scanSessionId: _scanSeq,
        blockReason: CameraBleScanBlockReason.permissionDenied,
        message: '蓝牙或定位权限不足，无法扫描附近设备',
        permissions: perm,
      );
      lastScanStartReport = report;
      _addLog(report.message);
      notifyListeners();
      return report;
    }

    await stopScan();
    _scanResults.clear();
    notifyListeners();

    try {
      final scanSeq = ++_scanSeq;
      _scanFallbackTimer?.cancel();
      await FlutterBluePlus.startScan(
        timeout: timeout,
        withServices: <Guid>[kCameraBleServiceUuid],
      );
      _addLog('开始扫描附近数羊仪（UUID 过滤）');
      _scanFallbackTimer = Timer(const Duration(milliseconds: 1800), () {
        unawaited(_fallbackToUnfilteredScanIfNeeded(scanSeq, timeout));
      });
      final report = CameraBleScanStartReport(
        started: true,
        scanSessionId: _scanSeq,
      );
      lastScanStartReport = report;
      notifyListeners();
      return report;
    } catch (e) {
      final report = CameraBleScanStartReport(
        started: false,
        scanSessionId: _scanSeq,
        blockReason: CameraBleScanBlockReason.startFailed,
        message: '启动蓝牙扫描失败: $e',
      );
      lastScanStartReport = report;
      _addLog(report.message);
      notifyListeners();
      return report;
    }
  }

  Future<void> _fallbackToUnfilteredScanIfNeeded(
    int scanSeq,
    Duration timeout,
  ) async {
    if (scanSeq != _scanSeq || _scanResults.isNotEmpty || !isScanning) return;
    try {
      await stopScan();
      await FlutterBluePlus.startScan(timeout: timeout);
      _addLog('切换为全量蓝牙扫描以匹配名称/广播数据');
    } catch (e) {
      _addLog('回退扫描失败: $e');
    }
  }

  Future<void> stopScan() async {
    _scanFallbackTimer?.cancel();
    try {
      await FlutterBluePlus.stopScan();
    } catch (_) {}
  }

  Future<Map<String, dynamic>> connectAndQueryInfo(
    ScanResult result, {
    required String expectedSn,
    void Function(String stage)? onStage,
  }) async {
    if (_disposed || !matchesCameraSerial(result, expectedSn)) {
      throw const RanchFailure(FailureKind.conflict, code: 'CAMERA_IDENTITY');
    }
    if (isConnected &&
        connectedId == result.device.remoteId.str &&
        _controlChar != null) {
      onStage?.call('status_syncing');
      return refreshStatus(timeout: const Duration(seconds: 6), brief: true);
    }

    await stopScan();
    await _connectionSub?.cancel();
    await _notifySub?.cancel();
    _resetConnectionState(notify: false);
    connectedDevice = result.device;
    connectionState = BluetoothConnectionState.disconnected;
    notifyListeners();

    _connectionSub = result.device.connectionState.listen((state) {
      connectionState = state;
      if (state == BluetoothConnectionState.connected) {
        connectedDevice = result.device;
      } else if (state == BluetoothConnectionState.disconnected) {
        _resetConnectionState(notify: false);
      }
      notifyListeners();
    });

    try {
      await result.device.disconnect();
    } catch (_) {}

    if (_disposed) throw const RanchFailure(FailureKind.forbidden);
    onStage?.call('ble_connecting');
    await result.device.connect(
      timeout: const Duration(seconds: 15),
      license: License.nonprofit,
    );
    if (_disposed) {
      await result.device.disconnect();
      throw const RanchFailure(FailureKind.forbidden);
    }
    connectedDevice = result.device;
    connectionState = BluetoothConnectionState.connected;
    notifyListeners();
    _addLog('BLE 已连接: ${result.device.remoteId.str}');

    onStage?.call('gatt_discovering');
    await _discoverGatt(result.device);

    onStage?.call('status_syncing');
    try {
      return await refreshStatus(
        timeout: const Duration(seconds: 6),
        brief: true,
      );
    } catch (_) {
      try {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return await refreshStatus(
          timeout: const Duration(seconds: 6),
          brief: true,
        );
      } catch (_) {
        await disconnect(releaseSession: false);
        rethrow;
      }
    }
  }

  void startKeepAlive(
    String expectedSn,
    Future<void> Function() requireBinding,
  ) {
    _keepAliveTimer?.cancel();
    if (!keepAliveEnabled) return;
    _keepAliveTimer = Timer.periodic(const Duration(seconds: 10), (_) async {
      if (!isConnected || _controlChar == null || _gattRecovering) return;
      try {
        await requireBinding();
        if (connectedSn.isEmpty &&
            _statusReadyCompleter?.isCompleted == false) {
          return;
        }
        if (connectedSn != expectedSn) {
          throw const RanchFailure(FailureKind.forbidden);
        }
      } catch (_) {
        await disconnect(releaseSession: false);
        return;
      }
      try {
        await sendOp('get_status');
      } catch (_) {}
    });
  }

  void stopKeepAlive() {
    _keepAliveTimer?.cancel();
    _keepAliveTimer = null;
  }

  Future<Map<String, dynamic>> refreshStatus({
    Duration timeout = const Duration(seconds: 10),
    bool brief = false,
  }) async {
    final preferredOp = brief ? 'get_status_brief' : 'get_status';
    try {
      return await _refreshStatusByOp(op: preferredOp, timeout: timeout);
    } on TimeoutException {
      if (!brief) rethrow;
      return _refreshStatusByOp(op: 'get_status', timeout: timeout);
    }
  }

  Future<Map<String, dynamic>> _refreshStatusByOp({
    required String op,
    required Duration timeout,
  }) async {
    // 不允许上次状态补齐本次缺失的序列号。
    lastStatusData = null;
    _statusReadyCompleter = Completer<Map<String, dynamic>>();
    await sendOp(op);
    try {
      final status = await _statusReadyCompleter!.future.timeout(
        timeout,
        onTimeout: () => throw TimeoutException('等待设备状态超时'),
      );
      if (!_hasCoreVersionFields(status)) {
        final ok = await _readStatusCharacteristicOnce();
        if (ok && lastStatusData != null) return lastStatusData!;
      }
      return status;
    } on TimeoutException {
      final ok = await _readStatusCharacteristicOnce();
      if (ok && lastStatusData != null) return lastStatusData!;
      rethrow;
    }
  }

  bool _hasCoreVersionFields(Map<String, dynamic> status) =>
      (status['device_sn']?.toString().trim().isNotEmpty ?? false) &&
      (status['sku_id']?.toString().trim().isNotEmpty ?? false) &&
      (status['app_version']?.toString().trim().isNotEmpty ?? false) &&
      (status['model_version']?.toString().trim().isNotEmpty ?? false);

  Future<bool> _readStatusCharacteristicOnce() async {
    if (!isConnected || _statusChar == null) return false;
    try {
      final bytes = await _statusChar!.read();
      if (bytes.isEmpty) return false;
      _notifyBuffer.clear();
      _onNotify(bytes);
      return lastStatusData != null;
    } catch (_) {
      return false;
    }
  }

  Future<void> sendOp(String op, {Map<String, dynamic>? extra}) async {
    if (_disposed || !isConnected || _controlChar == null) {
      throw StateError('设备蓝牙未连接或控制特征不可用');
    }
    final payload = <String, dynamic>{'op': op, ...?extra};
    final text = jsonEncode(payload);
    try {
      await _writeControlJson(text);
    } catch (e) {
      final msg = e.toString();
      if (msg.contains('GATT_INVALID_HANDLE') ||
          msg.contains('invalid handle')) {
        await _recoverGattIfNeeded();
        await _writeControlJson(text);
        return;
      }
      rethrow;
    }
  }

  Future<void> _writeControlJson(String text) async {
    final control = _controlChar;
    if (control == null) throw StateError('Control characteristic unavailable');
    final bytes = utf8.encode(text);
    if (bytes.length <= _kBleDirectWriteSafeBytes) {
      await control.write(bytes, withoutResponse: false);
      return;
    }
    final encoded = base64Url.encode(bytes).replaceAll('=', '');
    final total =
        (encoded.length + _kBleCommandChunkDataChars - 1) ~/
        _kBleCommandChunkDataChars;
    final id = '${DateTime.now().millisecondsSinceEpoch}-${++_writeSeq}';
    for (var seq = 0; seq < total; seq++) {
      final start = seq * _kBleCommandChunkDataChars;
      final end = (start + _kBleCommandChunkDataChars < encoded.length)
          ? start + _kBleCommandChunkDataChars
          : encoded.length;
      final frame = <String, dynamic>{
        'op': 'ble_chunk',
        'id': id,
        'seq': seq,
        'total': total,
        'data': encoded.substring(start, end),
      };
      await control.write(
        utf8.encode(jsonEncode(frame)),
        withoutResponse: false,
      );
    }
  }

  Future<Map<String, dynamic>> waitForEvent(
    String eventName, {
    Duration timeout = const Duration(seconds: 8),
  }) => _waitForAnyEvents(<String>[eventName], timeout: timeout);

  Future<Map<String, dynamic>> sendOpAndWaitForEvent(
    String op, {
    Map<String, dynamic>? extra,
    required String successEvent,
    List<String> errorEvents = const <String>['ERROR'],
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final watchEvents = <String>{
      successEvent,
      ...errorEvents,
    }.where((e) => e.trim().isNotEmpty).toList();
    final waiter = _waitForAnyEvents(watchEvents, timeout: timeout);
    await sendOp(op, extra: extra);
    final event = await waiter;
    final name = event['event']?.toString() ?? '';
    if (name != successEvent) {
      final data = event['data'];
      final msg = data is Map
          ? '${data['code'] ?? ''} ${data['message'] ?? ''}'.trim()
          : event.toString();
      throw StateError('$op failed ($name): $msg');
    }
    return event;
  }

  Future<Map<String, dynamic>> pairingOpen({
    int ttlSeconds = 120,
    Duration timeout = const Duration(seconds: 8),
  }) => sendOpAndWaitForEvent(
    'pairing_open',
    extra: <String, dynamic>{'ttl_s': ttlSeconds},
    successEvent: 'PAIRING_STATUS',
    timeout: timeout,
  );

  Future<Map<String, dynamic>> handshakeHello({
    required String purpose,
    required String clientNonce,
    required String clientPub,
    required String deviceSn,
    required String skuId,
    Duration timeout = const Duration(seconds: 8),
  }) => sendOpAndWaitForEvent(
    'handshake_hello',
    extra: <String, dynamic>{
      'purpose': purpose,
      'client_nonce': clientNonce,
      'client_pub': clientPub,
      'device_sn': deviceSn,
      'sku_id': skuId,
    },
    successEvent: 'HANDSHAKE_CHALLENGE',
    timeout: timeout,
  );

  Future<Map<String, dynamic>> handshakeAuth({
    required String authType,
    String? proof,
    Map<String, dynamic>? assertion,
    Map<String, dynamic>? authFields,
    required String clientProof,
    Duration timeout = const Duration(seconds: 8),
  }) {
    final auth = <String, dynamic>{'type': authType, ...?authFields};
    if (proof != null && proof.trim().isNotEmpty) {
      auth['proof'] = proof;
    }
    if (assertion != null && assertion.isNotEmpty) {
      auth['assertion'] = assertion;
    }
    return sendOpAndWaitForEvent(
      'handshake_auth',
      extra: <String, dynamic>{'auth': auth, 'client_proof': clientProof},
      successEvent: 'HANDSHAKE_OK',
      timeout: timeout,
    );
  }

  Future<Map<String, dynamic>> startCounterService({
    Duration timeout = const Duration(seconds: 20),
  }) => sendOpAndWaitForEvent(
    'start_counter_service',
    successEvent: 'COUNTER_STATUS',
    timeout: timeout,
  );

  Future<Map<String, dynamic>> stopCounterService({
    Duration timeout = const Duration(seconds: 15),
  }) => sendOpAndWaitForEvent(
    'stop_counter_service',
    successEvent: 'COUNTER_STATUS',
    timeout: timeout,
  );

  Future<Map<String, dynamic>> counterStart({
    Duration timeout = const Duration(seconds: 8),
  }) => sendOpAndWaitForEvent(
    'counter_start',
    successEvent: 'COUNTER_STATUS',
    timeout: timeout,
  );

  Future<Map<String, dynamic>> counterStop({
    Duration timeout = const Duration(seconds: 8),
  }) => sendOpAndWaitForEvent(
    'counter_stop',
    successEvent: 'COUNTER_STATUS',
    timeout: timeout,
  );

  Future<Map<String, dynamic>> counterReset({
    Duration timeout = const Duration(seconds: 8),
  }) => sendOpAndWaitForEvent(
    'counter_reset',
    successEvent: 'COUNTER_STATUS',
    timeout: timeout,
  );

  Future<Map<String, dynamic>> counterGetStatus({
    Duration timeout = const Duration(seconds: 8),
  }) => sendOpAndWaitForEvent(
    'counter_get_status',
    successEvent: 'COUNTER_STATUS',
    timeout: timeout,
  );

  Future<void> setControlMode(String mode) =>
      sendOp('set_control_mode', extra: <String, dynamic>{'mode': mode});

  Future<Map<String, dynamic>> localSecureCall({
    required String path,
    required Map<String, dynamic> envelope,
    String method = 'POST',
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final event = await sendOpAndWaitForEvent(
      'local_secure_call',
      extra: <String, dynamic>{
        'method': method,
        'path': path,
        'envelope': envelope,
      },
      successEvent: 'LOCAL_SECURE_RESPONSE',
      timeout: timeout,
    );
    final rawData = event['data'];
    if (rawData is! Map) {
      throw const FormatException('LOCAL_SECURE_RESPONSE missing data');
    }
    return rawData.map((k, v) => MapEntry(k.toString(), v));
  }

  /// 主动断开连接：先发送 `release_session` 让设备重新恢复广播，再断开 BLE。
  Future<void> disconnect({bool releaseSession = true}) async {
    final device = connectedDevice;
    stopKeepAlive();
    try {
      if (releaseSession && isConnected && _controlChar != null) {
        try {
          await sendOp('release_session');
        } catch (_) {}
      }
      await device?.disconnect();
      _addLog('BLE 已主动释放并断开');
    } catch (e) {
      _addLog('BLE 断开失败: $e');
    } finally {
      _resetConnectionState();
    }
  }

  void ingestExternalEvent(
    Map<String, dynamic> event, {
    String source = 'HTTP',
  }) => _applyEvent(event, source: source);

  String displayName(ScanResult result) {
    final advName = result.advertisementData.advName.trim();
    if (advName.isNotEmpty) return advName;
    final platformName = result.device.platformName.trim();
    if (platformName.isNotEmpty) return platformName;
    return result.device.remoteId.str;
  }

  Future<Map<String, dynamic>> _waitForAnyEvents(
    List<String> eventNames, {
    required Duration timeout,
  }) {
    final normalized = eventNames
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList();
    final completer = Completer<Map<String, dynamic>>();
    void unregister() {
      for (final name in normalized) {
        final list = _eventWaiters[name];
        list?.remove(completer);
        if (list != null && list.isEmpty) _eventWaiters.remove(name);
      }
    }

    for (final name in normalized) {
      _eventWaiters
          .putIfAbsent(name, () => <Completer<Map<String, dynamic>>>[])
          .add(completer);
    }
    return completer.future
        .timeout(
          timeout,
          onTimeout: () =>
              throw TimeoutException('等待 BLE 事件超时: ${normalized.join("/")}'),
        )
        .whenComplete(unregister);
  }

  void _clearEventWaiters() {
    for (final waiters in _eventWaiters.values) {
      for (final c in waiters) {
        if (!c.isCompleted) {
          c.complete(<String, dynamic>{
            'event': 'WAIT_ABORTED',
            'data': <String, dynamic>{'message': 'BLE 连接已中止'},
          });
        }
      }
    }
    _eventWaiters.clear();
  }

  void _resolveEventWaiters(String eventName, Map<String, dynamic> event) {
    final waiters = _eventWaiters[eventName];
    if (waiters == null || waiters.isEmpty) return;
    for (final c in List<Completer<Map<String, dynamic>>>.from(waiters)) {
      if (!c.isCompleted) c.complete(event);
    }
  }

  Future<void> _recoverGattIfNeeded() async {
    if (_gattRecovering || !isConnected || connectedDevice == null) return;
    _gattRecovering = true;
    try {
      await _discoverGatt(connectedDevice!);
    } finally {
      _gattRecovering = false;
    }
  }

  Future<void> _discoverGatt(BluetoothDevice device) async {
    await _notifySub?.cancel();
    _notifySub = null;
    if (_statusChar != null) {
      try {
        await _statusChar!.setNotifyValue(false);
      } catch (_) {}
    }
    final services = await device.discoverServices();
    for (final service in services) {
      for (final characteristic in service.characteristics) {
        if (characteristic.uuid == kCameraBleControlUuid) {
          _controlChar = characteristic;
        }
        if (characteristic.uuid == kCameraBleStatusUuid) {
          _statusChar = characteristic;
        }
      }
    }
    if (_controlChar == null || _statusChar == null) {
      throw StateError('未发现数羊仪 BLE 控制/状态特征');
    }
    await _statusChar!.setNotifyValue(true);
    _notifySub = _statusChar!.onValueReceived.listen(_onNotify);
    _addLog('已订阅设备 BLE 状态通知');
  }

  void _onNotify(List<int> bytes) {
    final chunk = utf8.decode(bytes, allowMalformed: true);
    _notifyBuffer.write(chunk);
    var data = _notifyBuffer.toString();

    while (true) {
      final start = data.indexOf('{');
      if (start < 0) {
        _notifyBuffer.clear();
        return;
      }
      final end = _findJsonObjectEnd(data, start);
      if (end < 0) {
        final tail = data.substring(start);
        if (tail.length > 768) {
          _tryRecoverStatusFromRawText(tail);
          _notifyBuffer.clear();
          return;
        }
        _notifyBuffer
          ..clear()
          ..write(tail);
        return;
      }

      final packet = data.substring(start, end + 1);
      _handleEvent(packet);
      data = data.substring(end + 1);
      _notifyBuffer
        ..clear()
        ..write(data);
    }
  }

  int _findJsonObjectEnd(String text, int start) {
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = start; i < text.length; i++) {
      final c = text.codeUnitAt(i);
      if (inString) {
        if (escaped) {
          escaped = false;
          continue;
        }
        if (c == 0x5C) {
          escaped = true;
        } else if (c == 0x22) {
          inString = false;
        }
        continue;
      }
      if (c == 0x22) {
        inString = true;
        continue;
      }
      if (c == 0x7B) {
        depth++;
      } else if (c == 0x7D) {
        depth--;
        if (depth == 0) return i;
        if (depth < 0) return -1;
      }
    }
    return -1;
  }

  void _handleEvent(String text) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map) return;
      final event = decoded.map((k, v) => MapEntry(k.toString(), v));
      _applyEvent(event, source: 'BLE');
    } catch (_) {
      _tryRecoverStatusFromRawText(text);
    }
  }

  void _applyEvent(Map<String, dynamic> event, {required String source}) {
    lastEvent = event;
    final eventName = event['event']?.toString() ?? '';
    if (eventName.isNotEmpty) {
      _resolveEventWaiters(eventName, event);
    }
    final rawData = event['data'];
    if (rawData is Map) {
      final data = rawData.map((k, v) => MapEntry(k.toString(), v));
      if (eventName == 'STATUS_REPORT') {
        lastStatusData = <String, dynamic>{...?lastStatusData, ...data};
      } else if (eventName == 'HTTP_READY') {
        final merged = <String, dynamic>{
          ...?lastStatusData,
          'http_running': true,
        };
        if (data.containsKey('port')) merged['http_port'] = data['port'];
        final url = data['url']?.toString() ?? '';
        if (url.isNotEmpty) {
          merged['http_url'] = url;
          final ip = Uri.tryParse(url)?.host;
          if (ip != null && ip.isNotEmpty) merged['ap_ip'] = ip;
        }
        lastStatusData = merged;
      } else if (eventName == 'COUNTER_STATUS') {
        final merged = <String, dynamic>{
          ...?lastStatusData,
          'counter_state': data['state'],
          'counter_running': data['running'],
          'counter_paused': data['paused'],
          'counter_session_id': data['session_id'],
          'counter_left_to_right': data['left_to_right'],
          'counter_right_to_left': data['right_to_left'],
          'counter_total': data['total'],
        };
        for (final key in const [
          'control_mode',
          'recognition_running',
          'udp_enabled',
          'udp_client_active',
          'udp_client_ip',
          'udp_client_port',
        ]) {
          if (data.containsKey(key)) merged[key] = data[key];
        }
        lastStatusData = merged;
      }
    }

    final shouldComplete =
        eventName == 'STATUS_REPORT' ||
        (eventName == 'HTTP_READY' &&
            lastStatusData != null &&
            _hasCoreVersionFields(lastStatusData!));
    if (shouldComplete &&
        _statusReadyCompleter != null &&
        !_statusReadyCompleter!.isCompleted &&
        lastStatusData != null) {
      _statusReadyCompleter!.complete(lastStatusData!);
    }
    notifyListeners();
  }

  bool _isTargetDevice(ScanResult result) {
    if (result.advertisementData.serviceUuids.contains(kCameraBleServiceUuid)) {
      return true;
    }
    final serviceData = result.advertisementData.serviceData;
    if (serviceData.isNotEmpty) {
      final text = serviceData.entries
          .map((e) => '${e.key}:${utf8.decode(e.value, allowMalformed: true)}')
          .join(';');
      if (text.contains('type=sheep_counter') ||
          text.contains('ip=') ||
          text.contains('http=')) {
        return true;
      }
    }
    final name = displayName(result).toLowerCase();
    return name.contains('sheep') || name.contains('rv1126');
  }

  void _tryRecoverStatusFromRawText(String text) {
    if (!text.contains('STATUS_REPORT') &&
        !text.contains('"app_version"') &&
        !text.contains('"model_version"')) {
      return;
    }
    final data = <String, dynamic>{};
    for (final key in const [
      'device_sn',
      'sku_id',
      'app_version',
      'model_version',
      'wifi_mode',
      'ap_ssid',
      'ap_ip',
      'control_mode',
    ]) {
      final m = RegExp('"$key"\\s*:\\s*"([^"]*)"').firstMatch(text);
      if (m != null && m.group(1) != null) data[key] = m.group(1)!;
    }
    for (final key in const ['http_port', 'stream_port', 'counter_total']) {
      final m = RegExp('"$key"\\s*:\\s*(-?\\d+)').firstMatch(text);
      if (m != null && m.group(1) != null) {
        final v = int.tryParse(m.group(1)!);
        if (v != null) data[key] = v;
      }
    }
    for (final key in const ['http_running', 'recognition_running']) {
      final m = RegExp('"$key"\\s*:\\s*(true|false)').firstMatch(text);
      if (m != null && m.group(1) != null) data[key] = m.group(1) == 'true';
    }
    if (data.isEmpty) return;
    final merged = <String, dynamic>{...?lastStatusData, ...data};
    lastStatusData = merged;
    if (_statusReadyCompleter != null &&
        !_statusReadyCompleter!.isCompleted &&
        _hasCoreVersionFields(merged)) {
      _statusReadyCompleter!.complete(merged);
    }
    notifyListeners();
  }

  void _addLog(String text) {
    final now = DateTime.now();
    final ts =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    _logs.add('[$ts] $text');
    if (_logs.length > 200) _logs.removeAt(0);
  }
}

/// 返回首页可保留蓝牙，切换账号、牧场或失去控制权限时销毁旧连接。
final cameraControlScopeProvider = Provider<RanchScope?>((ref) {
  final scope = ref.watch(activeRanchScopeProvider);
  if (scope == null ||
      ref.watch(activeRanchRoleProvider)?.canImport != true ||
      !ref.watch(ranchCloudAuthorizedProvider) ||
      ref.watch(ranchCloudPausedRanchesProvider).contains(scope) ||
      ref.watch(ranchAccountsLeavingProvider).contains(scope.userId)) {
    return null;
  }
  return scope;
});

final cameraBleControllerProvider = ChangeNotifierProvider<CameraBleController>(
  (ref) {
    ref.watch(cameraControlScopeProvider);
    return CameraBleController();
  },
);
