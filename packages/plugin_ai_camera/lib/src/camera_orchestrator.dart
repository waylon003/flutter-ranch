import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:http/http.dart' as http;

import 'camera_ble.dart';
import 'camera_crypto.dart';
import 'camera_wifi.dart';

/// 复刻旧版 moxton-camera `DeviceConnectionOrchestrator`：
/// BLE 发现/复用 → 读取 SN/SKU → `pairing_open` → X25519 + Ed25519 `LOCAL_OPS_KEY` 握手
/// → 等待设备热点 `HTTP_READY` → Android 自动连 SoftAP → `session/open(OPS_LOCAL)` → `start_counter_service`。

class CameraBleConnectResult {
  const CameraBleConnectResult({
    required this.host,
    required this.port,
    required this.apSsid,
    required this.deviceSn,
    required this.skuId,
    required this.kind,
    required this.status,
    required this.session,
  });

  final String host;
  final int port;
  final String apSsid;
  final String deviceSn;
  final String skuId;
  final CameraDeviceKind kind;
  final Map<String, dynamic> status;
  final CameraEstablishedSession session;
}

class CameraBleConnectOrchestrator {
  CameraBleConnectOrchestrator({
    required this.ble,
    CameraWifiChannel? wifi,
    CameraLocalOpsKeyStore? opsKeyStore,
    this.tenantId = '100',
    this.deptId = '0',
    String? bindServerBase,
  }) : wifi = wifi ?? const CameraWifiChannel(),
       opsKeyStore = opsKeyStore ?? CameraLocalOpsKeyStore(),
       bindServerBase = (bindServerBase ?? configuredBindServerBase).trim();

  static const String configuredBindServerBase = String.fromEnvironment(
    'CAMERA_BIND_SERVER_BASE',
  );

  static const List<String> _opsScopes = <String>[
    'READ_STATUS',
    'CONFIG_WRITE',
    'FIRMWARE_UPGRADE',
  ];

  final CameraBleController ble;
  final CameraWifiChannel wifi;
  final CameraLocalOpsKeyStore opsKeyStore;
  final String tenantId;
  final String deptId;
  final String bindServerBase;

  Future<CameraBleConnectResult> connectByBle({
    String? expectedSn,
    ScanResult? scanResult,
    void Function(String stage)? onStage,
  }) async {
    await ble.init();
    Map<String, dynamic> status;

    final canReuse =
        ble.isConnected &&
        (expectedSn == null ||
            expectedSn.isEmpty ||
            ble.connectedSn.isEmpty ||
            ble.connectedSn == expectedSn);

    if (canReuse) {
      onStage?.call('复用蓝牙连接并同步设备状态...');
      status = await ble.refreshStatus(
        timeout: const Duration(seconds: 6),
        brief: true,
      );
    } else {
      ScanResult? target = scanResult;
      if (target == null) {
        onStage?.call('正在搜索附近数羊仪...');
        target = await _scanForTarget(expectedSn: expectedSn);
      }
      onStage?.call('正在连接设备蓝牙...');
      status = await ble.connectAndQueryInfo(target);
    }

    final deviceSn =
        (status['device_sn']?.toString().trim().isNotEmpty ?? false)
        ? status['device_sn'].toString().trim()
        : (expectedSn ?? '').trim();
    final skuId = status['sku_id']?.toString().trim() ?? '';
    if (deviceSn.isEmpty) {
      throw StateError('设备未返回序列号（device_sn）');
    }
    if (expectedSn != null && expectedSn.isNotEmpty && deviceSn != expectedSn) {
      throw StateError('附近蓝牙设备序列号（$deviceSn）与当前设备（$expectedSn）不一致');
    }

    final kind = resolveCameraDeviceKind(skuId);
    final opsKey = await opsKeyStore.ensureKey();

    CameraEstablishedSession established;
    try {
      established = await _performLocalOpsHandshake(
        deviceSn: deviceSn,
        skuId: skuId,
        opsKey: opsKey,
        onStage: onStage,
      );
    } catch (e) {
      if (!_looksLikeOpsKeyNotRegistered(e) || bindServerBase.isEmpty) {
        rethrow;
      }
      onStage?.call('向授权服务申请成员控制授权...');
      final memberAuth = await _authorizeControlMember(
        deviceSn: deviceSn,
        skuId: skuId,
        opsKey: opsKey,
      );
      established = await _performLocalOpsHandshake(
        deviceSn: deviceSn,
        skuId: skuId,
        opsKey: opsKey,
        memberAuthorization: memberAuth,
        onStage: onStage,
      );
    }

    onStage?.call('等待设备热点就绪...');
    await _waitForHotspotReady(expectedSsid: established.apSsid);

    final apiUri = Uri.parse(
      established.apiBase.isNotEmpty
          ? established.apiBase
          : 'http://10.42.0.1:8080',
    );
    final expectedHost = apiUri.host.isNotEmpty ? apiUri.host : '10.42.0.1';
    final expectedPort = apiUri.hasPort ? apiUri.port : 8080;

    if (established.apSsid.isNotEmpty) {
      onStage?.call('正在自动连接设备热点 ${established.apSsid}...');
      await wifi.connectHotspot(
        ssid: established.apSsid,
        psk: established.apPsk,
        timeoutSec: 35,
        expectedHost: expectedHost,
        expectedPort: expectedPort,
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }

    final localClient = CameraLocalSecureClient.fromApiBase(
      apiBase: 'http://$expectedHost:$expectedPort',
      session: established,
    );
    onStage?.call('打开本地安全控制会话...');
    final sig = await opsKeyStore.signCanonical(opsKey, <String, dynamic>{
      'purpose': 'local_session_open',
      'sid': established.sessionId,
      'device_sn': deviceSn,
      'sku_id': skuId,
      'tenant_id': tenantId,
      'dept_id': deptId,
      'ops_kid': opsKey.kid,
    });
    await localClient.sessionOpenOpsLocal(opsKid: opsKey.kid, signature: sig);

    onStage?.call('启动设备计数服务...');
    await ble.startCounterService(timeout: const Duration(seconds: 20));

    final info = await localClient.deviceInfo();
    final merged = <String, dynamic>{...status, ...info};

    return CameraBleConnectResult(
      host: expectedHost,
      port: expectedPort,
      apSsid: established.apSsid,
      deviceSn: deviceSn,
      skuId: skuId,
      kind: kind,
      status: merged,
      session: established,
    );
  }

  Future<ScanResult> _scanForTarget({String? expectedSn}) async {
    final report = await ble.startScan(timeout: const Duration(seconds: 10));
    if (!report.started) {
      throw StateError(report.message.isNotEmpty ? report.message : '无法启动蓝牙扫描');
    }

    final completer = Completer<ScanResult>();
    void listener() {
      final targets = ble.targetResults;
      if (targets.isEmpty) return;
      ScanResult? matched;
      if (expectedSn != null && expectedSn.isNotEmpty) {
        final suffix = expectedSn.length >= 4
            ? expectedSn.substring(expectedSn.length - 4).toLowerCase()
            : expectedSn.toLowerCase();
        for (final item in targets) {
          final name = ble.displayName(item).toLowerCase();
          if (name.contains(expectedSn.toLowerCase()) ||
              name.contains(suffix)) {
            matched = item;
            break;
          }
        }
      }
      matched ??= targets.first;
      if (!completer.isCompleted) completer.complete(matched);
    }

    ble.addListener(listener);
    listener();
    try {
      return await completer.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () => throw TimeoutException('附近未扫描到数羊仪蓝牙信号，请确认设备已开机并靠近手机'),
      );
    } finally {
      ble.removeListener(listener);
      await ble.stopScan();
    }
  }

  Future<CameraEstablishedSession> _performLocalOpsHandshake({
    required String deviceSn,
    required String skuId,
    required CameraLocalOpsKey opsKey,
    Map<String, dynamic>? memberAuthorization,
    void Function(String stage)? onStage,
  }) async {
    onStage?.call('打开设备配对窗口...');
    await ble.pairingOpen(ttlSeconds: 120);

    onStage?.call('执行本地安全握手（OPS）...');
    final engine = CameraHandshakeEngine();
    final hello = await engine.buildHandshakeHello(
      purpose: 'OPS',
      deviceSn: deviceSn,
      skuId: skuId,
    );
    final challenge = await ble.handshakeHello(
      purpose: hello['purpose']?.toString() ?? 'OPS',
      clientNonce: hello['client_nonce']?.toString() ?? '',
      clientPub: hello['client_pub']?.toString() ?? '',
      deviceSn: hello['device_sn']?.toString() ?? deviceSn,
      skuId: hello['sku_id']?.toString() ?? skuId,
    );
    final localOpsAuth = <String, dynamic>{
      'ops_kid': opsKey.kid,
      'public_key_b64': opsKey.publicKeyB64,
      if (memberAuthorization != null && memberAuthorization.isNotEmpty)
        'member_authorization': memberAuthorization,
    };
    final auth = await engine.buildHandshakeAuth(
      challengeEvent: challenge,
      authType: 'LOCAL_OPS_KEY',
      localOpsAuth: localOpsAuth,
      signTranscriptHash: (hash) => opsKeyStore.signBytes(opsKey, hash),
    );
    final authObj = (auth['auth'] as Map).map(
      (k, v) => MapEntry(k.toString(), v),
    );
    final ok = await ble.handshakeAuth(
      authType: authObj['type']?.toString() ?? 'LOCAL_OPS_KEY',
      authFields: authObj,
      clientProof: auth['client_proof']?.toString() ?? '',
    );
    return engine.consumeHandshakeOk(ok);
  }

  Future<void> _waitForHotspotReady({
    required String expectedSsid,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    try {
      await ble.waitForEvent('HTTP_READY', timeout: const Duration(seconds: 8));
      return;
    } catch (_) {}

    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      try {
        final status = await ble.refreshStatus(
          timeout: const Duration(seconds: 2),
          brief: false,
        );
        final apSsid = status['ap_ssid']?.toString().trim() ?? '';
        final httpRunning = status['http_running'] == true;
        final hasPort =
            (status['http_port'] is num) &&
            (status['http_port'] as num).toInt() > 0;
        if ((expectedSsid.isEmpty || apSsid == expectedSsid) &&
            (httpRunning || hasPort)) {
          return;
        }
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 800));
    }
    throw TimeoutException('设备热点尚未就绪，请重试');
  }

  Future<Map<String, dynamic>> _authorizeControlMember({
    required String deviceSn,
    required String skuId,
    required CameraLocalOpsKey opsKey,
  }) async {
    final base = bindServerBase.endsWith('/')
        ? bindServerBase
        : '$bindServerBase/';
    final uri = Uri.parse('${base}api/v1/device/control-member/authorize');
    final resp = await http
        .post(
          uri,
          headers: const <String, String>{'Content-Type': 'application/json'},
          body: jsonEncode(<String, dynamic>{
            'tenantId': tenantId,
            'deptId': deptId,
            'deviceSn': deviceSn,
            'skuId': skuId,
            'opsKid': opsKey.kid,
            'opsPublicKeyB64': opsKey.publicKeyB64,
            'scopes': _opsScopes,
          }),
        )
        .timeout(const Duration(seconds: 12));
    if (resp.statusCode != 200) {
      throw HttpException('成员控制授权失败: HTTP ${resp.statusCode}');
    }
    final decoded = jsonDecode(resp.body);
    if (decoded is! Map) return const <String, dynamic>{};
    final map = decoded.map((k, v) => MapEntry(k.toString(), v));
    final result = map['result'] is Map
        ? (map['result'] as Map).map((k, v) => MapEntry(k.toString(), v))
        : null;
    final auth = result != null
        ? (result['controlMemberAuthorization'] ??
              result['control_member_authorization'])
        : (map['controlMemberAuthorization'] ??
              map['control_member_authorization']);
    return auth is Map
        ? auth.map((k, v) => MapEntry(k.toString(), v))
        : const <String, dynamic>{};
  }

  bool _looksLikeOpsKeyNotRegistered(Object error) {
    final text = error.toString().toLowerCase();
    return text.contains('local ops key not registered') ||
        text.contains('member authorization required') ||
        text.contains('ops key not registered');
  }
}
