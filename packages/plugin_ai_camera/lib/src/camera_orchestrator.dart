import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:http/http.dart' as http;
import 'package:ranch_core/ranch_core.dart';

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
    required String expectedSn,
    required RanchScope scope,
    required Future<void> Function() authorize,
    void Function(String stage)? onStage,
  }) async {
    if (expectedSn.isEmpty || expectedSn != expectedSn.trim()) {
      throw const RanchFailure(FailureKind.conflict, code: 'CAMERA_IDENTITY');
    }
    await authorize();
    var requestedWifi = false;
    try {
      return await _connect(
        expectedSn: expectedSn,
        scope: scope,
        authorize: authorize,
        onStage: onStage,
        onWifi: () => requestedWifi = true,
      );
    } catch (_) {
      if (requestedWifi) await wifi.disconnectHotspot().catchError((_) {});
      await ble.disconnect(releaseSession: false);
      rethrow;
    }
  }

  Future<CameraBleConnectResult> _connect({
    required String expectedSn,
    required RanchScope scope,
    required Future<void> Function() authorize,
    required void Function() onWifi,
    void Function(String stage)? onStage,
  }) async {
    await ble.init();
    Map<String, dynamic> status;

    if (ble.isConnected && ble.connectedSn == expectedSn) {
      ble.stopKeepAlive();
      await authorize();
      onStage?.call('cameraStageSync');
      status = await ble.refreshStatus(
        timeout: const Duration(seconds: 6),
        brief: false,
      );
    } else {
      if (ble.isConnected) await ble.disconnect(releaseSession: false);
      onStage?.call('cameraStageSearch');
      final target = await _scanForTarget(expectedSn);
      await authorize();
      onStage?.call('cameraStageConnect');
      status = await ble.connectAndQueryInfo(target, expectedSn: expectedSn);
    }

    final deviceSn = expectedSn;
    final skuId = status['sku_id']?.toString().trim() ?? '';
    if (status['device_sn'] != deviceSn || skuId.isEmpty) {
      throw const RanchFailure(FailureKind.conflict, code: 'CAMERA_IDENTITY');
    }

    Future<void> verifyTarget() async {
      await authorize();
      if (!ble.isConnected || ble.connectedSn != expectedSn) {
        throw const RanchFailure(FailureKind.conflict, code: 'CAMERA_IDENTITY');
      }
    }

    await verifyTarget();
    final kind = resolveCameraDeviceKind(skuId);
    final opsKey = await opsKeyStore.ensureKey(
      userId: scope.userId,
      ranchId: scope.ranchId,
      deviceSn: deviceSn,
    );

    CameraEstablishedSession established;
    try {
      established = await _performLocalOpsHandshake(
        verifyTarget: verifyTarget,
        deviceSn: deviceSn,
        skuId: skuId,
        opsKey: opsKey,
        onStage: onStage,
      );
    } catch (e) {
      if (!_looksLikeOpsKeyNotRegistered(e) || bindServerBase.isEmpty) {
        rethrow;
      }
      await verifyTarget();
      onStage?.call('cameraStagePermissions');
      final memberAuth = await _authorizeControlMember(
        deviceSn: deviceSn,
        skuId: skuId,
        opsKey: opsKey,
      );
      established = await _performLocalOpsHandshake(
        verifyTarget: verifyTarget,
        deviceSn: deviceSn,
        skuId: skuId,
        opsKey: opsKey,
        memberAuthorization: memberAuth,
        onStage: onStage,
      );
    }

    if (established.apSsid.trim().isEmpty) {
      throw const RanchFailure(FailureKind.conflict, code: 'CAMERA_IDENTITY');
    }
    onStage?.call('cameraStageWait');
    await _waitForHotspotReady(
      expectedSsid: established.apSsid,
      verifyTarget: verifyTarget,
    );
    await verifyTarget();

    final apiUri = Uri.parse(
      established.apiBase.isNotEmpty
          ? established.apiBase
          : 'http://10.42.0.1:8080',
    );
    final expectedHost = apiUri.host.isNotEmpty ? apiUri.host : '10.42.0.1';
    final expectedPort = apiUri.hasPort ? apiUri.port : 8080;

    onWifi();
    onStage?.call('cameraStageWifi');
    await wifi.connectHotspot(
      ssid: established.apSsid,
      psk: established.apPsk,
      timeoutSec: 35,
      expectedHost: expectedHost,
      expectedPort: expectedPort,
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await verifyTarget();

    final localClient = CameraLocalSecureClient.fromApiBase(
      apiBase: 'http://$expectedHost:$expectedPort',
      session: established,
    );
    onStage?.call('cameraStageSession');
    final sig = await opsKeyStore.signCanonical(opsKey, <String, dynamic>{
      'purpose': 'local_session_open',
      'sid': established.sessionId,
      'device_sn': deviceSn,
      'sku_id': skuId,
      'tenant_id': tenantId,
      'dept_id': deptId,
      'ops_kid': opsKey.kid,
    });
    final opened = await localClient.sessionOpenOpsLocal(
      opsKid: opsKey.kid,
      signature: sig,
    );
    if (opened['ok'] != true) throw const RanchFailure(FailureKind.forbidden);
    final info = await localClient.deviceInfo();
    if (info['ok'] != true ||
        info['bound'] != true ||
        info['device_sn'] != deviceSn ||
        info['sku_id'] != skuId ||
        info['tenant_id'] != tenantId ||
        info['dept_id'] != deptId) {
      throw const RanchFailure(FailureKind.conflict, code: 'CAMERA_IDENTITY');
    }

    await verifyTarget();
    onStage?.call('cameraStageStart');
    await ble.startCounterService(timeout: const Duration(seconds: 20));

    await verifyTarget();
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

  Future<ScanResult> _scanForTarget(String expectedSn) async {
    final report = await ble.startScan(timeout: const Duration(seconds: 10));
    if (!report.started) {
      throw StateError(report.message.isNotEmpty ? report.message : '无法启动蓝牙扫描');
    }

    final completer = Completer<ScanResult>();
    void listener() {
      if (completer.isCompleted) return;
      final matches = ble.targetResults.where(
        (r) => matchesCameraSerial(r, expectedSn),
      );
      if (matches.length == 1) completer.complete(matches.single);
    }

    ble.addListener(listener);
    listener();
    try {
      return await completer.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () => throw const RanchFailure(
          FailureKind.notFound,
          code: 'CAMERA_NOT_FOUND',
        ),
      );
    } finally {
      ble.removeListener(listener);
      await ble.stopScan();
    }
  }

  Future<CameraEstablishedSession> _performLocalOpsHandshake({
    required Future<void> Function() verifyTarget,
    required String deviceSn,
    required String skuId,
    required CameraLocalOpsKey opsKey,
    Map<String, dynamic>? memberAuthorization,
    void Function(String stage)? onStage,
  }) async {
    await verifyTarget();
    onStage?.call('cameraStagePair');
    await ble.pairingOpen(ttlSeconds: 120);

    onStage?.call('cameraStageSecure');
    final engine = CameraHandshakeEngine();
    final hello = await engine.buildHandshakeHello(
      purpose: 'OPS',
      deviceSn: deviceSn,
      skuId: skuId,
    );
    await verifyTarget();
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
    await verifyTarget();
    final ok = await ble.handshakeAuth(
      authType: authObj['type']?.toString() ?? 'LOCAL_OPS_KEY',
      authFields: authObj,
      clientProof: auth['client_proof']?.toString() ?? '',
    );
    return engine.consumeHandshakeOk(ok);
  }

  Future<void> _waitForHotspotReady({
    required String expectedSsid,
    required Future<void> Function() verifyTarget,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    try {
      final event = await ble.waitForEvent(
        'HTTP_READY',
        timeout: const Duration(seconds: 8),
      );
      final data = event['data'];
      if (data is Map &&
          (data['ap_ssid'] ?? data['ssid']) != null &&
          (data['ap_ssid'] ?? data['ssid']) != expectedSsid) {
        throw const RanchFailure(FailureKind.conflict, code: 'CAMERA_IDENTITY');
      }
      return;
    } on TimeoutException {
      // 部分固件在订阅前已发出 HTTP_READY，改为查询状态。
    }

    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      await verifyTarget();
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
