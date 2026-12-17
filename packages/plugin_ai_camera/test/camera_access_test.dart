import 'dart:async';
import 'dart:convert';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plugin_ai_camera/plugin_ai_camera.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

const scope = RanchScope(userId: 'a', ranchId: 'farm');
const device = {
  'ranch_id': 'farm',
  'id': 'camera-id',
  'device_sn': 'SC-0018',
  'name': 'counter',
  'product_type': 'ai_camera',
  'status': 'active',
};

ScanResult signal(String name, {String? data, int rssi = -40}) => ScanResult(
  device: BluetoothDevice.fromId('01:02:03:04:05:06'),
  rssi: rssi,
  timeStamp: DateTime.now(),
  advertisementData: AdvertisementData(
    advName: name,
    txPowerLevel: null,
    appearance: null,
    connectable: true,
    manufacturerData: const {},
    serviceUuids: [kCameraBleServiceUuid],
    serviceData: {if (data != null) kCameraBleServiceUuid: utf8.encode(data)},
  ),
);

class _Ble extends CameraBleController {
  @override
  Future<void> init() async {}
  final scanned = Completer<void>();
  @override
  List<ScanResult> targetResults = [signal('Sheep-OTHER-0018')];
  void discover(ScanResult result) {
    targetResults.add(result);
    notifyListeners();
  }

  @override
  Future<CameraBleScanStartReport> startScan({
    Duration timeout = Duration.zero,
  }) async {
    scanned.complete();
    return const CameraBleScanStartReport(started: true, scanSessionId: 1);
  }

  @override
  Future<void> stopScan() async {}
  final attempts = <String>[];
  bool? released;
  Map<String, dynamic> reply = {};
  @override
  Future<Map<String, dynamic>> connectAndQueryInfo(
    ScanResult result, {
    required String expectedSn,
    void Function(String stage)? onStage,
  }) async {
    attempts.add(result.advertisementData.advName);
    connectionState = BluetoothConnectionState.connected;
    lastStatusData = reply;
    return reply;
  }

  @override
  Future<void> disconnect({bool releaseSession = true}) async {
    released = releaseSession;
    await super.disconnect(releaseSession: releaseSession);
  }
}

void main() {
  final denied = throwsA(isA<RanchFailure>());
  test('只接受完整序列号，拒绝同尾号、子串和自相矛盾的广播', () {
    for (final name in [
      'Sheep-0018',
      'Sheep-SC-00180',
      'Sheep-XSC-0018',
      'RV1126B-SHEEP',
    ]) {
      expect(matchesCameraSerial(signal(name), 'SC-0018'), isFalse);
    }
    expect(
      matchesCameraSerial(signal('RV1126B-SHEEP-SC-0018'), 'SC-0018'),
      isTrue,
    );
    expect(
      matchesCameraSerial(
        signal(
          'RV1126B-SHEEP',
          data: 'type=sheep_counter;sn=SC-0018;ip=10.42.0.1',
        ),
        'SC-0018',
      ),
      isTrue,
    );
    expect(
      matchesCameraSerial(
        signal('Sheep-SC-0018', data: 'device_sn=SC-0019'),
        'SC-0018',
      ),
      isFalse,
    );
  });
  test('强信号邻机先出现时继续扫描，目标状态缺失或不符均断开且不发配对命令', () async {
    for (final reply in <CameraJson>[
      {'sku_id': 'sheep'},
      {'device_sn': 'SC-0019', 'sku_id': 'sheep'},
    ]) {
      final ble = _Ble()..reply = reply;
      addTearDown(ble.dispose);
      final result = CameraBleConnectOrchestrator(ble: ble).connectByBle(
        expectedSn: 'SC-0018',
        scope: scope,
        authorize: () async {},
      );
      await ble.scanned.future;
      await Future<void>.delayed(Duration.zero);
      expect(ble.attempts, isEmpty);
      ble.discover(signal('Sheep-SC-0018', rssi: -85));
      await expectLater(
        result,
        throwsA(
          isA<RanchFailure>().having((f) => f.code, 'code', 'CAMERA_IDENTITY'),
        ),
      );
      expect(ble.attempts, ['Sheep-SC-0018']);
      expect(ble.released, isFalse);
      expect(ble.isConnected, isFalse);
      expect(ble.connectedSn, isEmpty);
    }
  });
  test('未授权时不开始扫描，扫描中撤权时不建立连接', () async {
    final ble = _Ble();
    addTearDown(ble.dispose);
    var allowed = false;
    Future<CameraBleConnectResult> connect() =>
        CameraBleConnectOrchestrator(ble: ble).connectByBle(
          expectedSn: 'SC-0018',
          scope: scope,
          authorize: () async {
            if (!allowed) throw const RanchFailure(FailureKind.forbidden);
          },
        );
    await expectLater(connect(), denied);
    expect(ble.scanned.isCompleted, isFalse);
    allowed = true;
    final result = connect();
    await ble.scanned.future;
    allowed = false;
    ble.discover(signal('Sheep-SC-0018'));
    await expectLater(result, denied);
    expect(ble.attempts, isEmpty);
  });
  test('账号、牧场、角色及暂停状态决定控制范围，切换后不会复用旧蓝牙', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(ranchAuthSessionProvider.notifier).state = RanchAuthSession(
      userId: 'a',
      accessToken: 'token',
      expiresAt: DateTime.utc(2100),
    );
    container.read(activeRanchIdProvider.notifier).state = 'farm';
    for (final role in RanchRole.values) {
      container.read(ranchMembershipsProvider.notifier).state = [
        RanchMembership(ranch: const {'id': 'farm'}, role: role),
      ];
      expect(
        container.read(cameraControlScopeProvider),
        role == RanchRole.viewer ? null : scope,
      );
    }
    container.read(ranchMembershipsProvider.notifier).state = [
      const RanchMembership(ranch: {'id': 'farm'}, role: RanchRole.operator),
    ];
    final ble = container.read(cameraBleControllerProvider);
    container.read(ranchCloudPausedRanchesProvider.notifier).state = {scope};
    expect(container.read(cameraControlScopeProvider), isNull);
    expect(container.read(cameraBleControllerProvider), isNot(same(ble)));
    container.read(ranchCloudPausedRanchesProvider.notifier).state = {};
    container.read(activeRanchIdProvider.notifier).state = 'other';
    expect(container.read(cameraControlScopeProvider), isNull);
  });
  test('绑定只接受相同账号和牧场的启用设备，拒绝已解绑、调试模拟和过期本地卡片', () async {
    final db = RanchDatabase.memory();
    addTearDown(db.close);
    final archive = CameraArchive(
      db,
      () => throw StateError('cloud'),
      scope,
      'SC-0018',
    );
    addTearDown(archive.close);
    await db.cacheDevices(const RanchScope(userId: 'other', ranchId: 'farm'), [
      device,
    ]);
    await db.cacheDevices(const RanchScope(userId: 'a', ranchId: 'other'), [
      device,
    ]);
    await expectLater(archive.requireBinding(), denied);
    for (final patch in <CameraJson>[
      {'ranch_id': 'other'},
      {'id': 'mock-farm-0018'},
      {'status': 'inactive'},
      {'unbound_at': 'yesterday'},
      {'product_type': 'wool_analyzer'},
      {'id': ''},
    ]) {
      await db.cacheDevices(scope, [
        {...device, ...patch},
      ]);
      await expectLater(archive.remember('10.42.0.1'), denied);
    }
    expect(await archive.address(), isNull);
    await db.cacheDevices(scope, [device]);
    await archive.requireBinding();
    final changes = StreamIterator(archive.watchBinding());
    addTearDown(changes.cancel);
    expect(await changes.moveNext(), isTrue);
    expect(changes.current, isTrue);
    await db.cacheDevices(scope, []);
    expect(await changes.moveNext(), isTrue);
    expect(changes.current, isFalse);
    await expectLater(archive.requireBinding(), denied);
  });
  test('仅断网可使用已确认的归属，服务器拒绝或解绑立即阻止后续控制', () async {
    final db = RanchDatabase.memory();
    addTearDown(db.close);
    await db.cacheDevices(scope, [device]);
    final cloud = CloudHttpClient(
      Uri.parse('https://example.invalid'),
      credentials: const CloudCredential('test'),
      transport: MockClient((req) async {
        expect(req.url.path, '/api/v1/ranches/farm/devices');
        return http.Response('[]', 200);
      }),
    );
    addTearDown(cloud.close);
    final archive = CameraArchive(db, () => cloud, scope, 'SC-0018');
    addTearDown(archive.close);
    Future<void> check(FailureKind? error) => archive.authorizeConnection(
      canControl: () => true,
      refreshIdentity: () async {
        if (error != null) throw RanchFailure(error);
      },
    );
    await check(FailureKind.network);
    await expectLater(check(FailureKind.forbidden), denied);
    final requests = <String>[];
    final board = CameraBoard(
      '10.42.0.1',
      authorize: archive.requireBinding,
      client: MockClient((req) async {
        requests.add(req.method);
        return http.Response(jsonEncode({...device, 'sku_id': 'sheep'}), 200);
      }),
    );
    addTearDown(board.close);
    await board.identify(expected: 'SC-0018');
    await expectLater(check(null), denied);
    await expectLater(check(FailureKind.network), denied);
    await expectLater(board.record(true), denied);
    await expectLater(
      board.uploadUpdateChunk(sessionId: '1', offset: 0, bytes: [1]),
      denied,
    );
    expect(requests, ['GET', 'GET']);
  });
  test('本地控制密钥按账号、牧场和设备分开保存', () async {
    final seeds = <String, String>{};
    final store = CameraLocalOpsKeyStore(
      readSeed: (k) async => seeds[k],
      writeSeed: (k, v) async {
        seeds[k] = v;
      },
    );
    for (final (user, ranch, sn) in [
      ('a', 'r', '1'),
      ('a', 'r', '2'),
      ('b', 'r', '1'),
      ('a', 's', '1'),
    ]) {
      await store.ensureKey(userId: user, ranchId: ranch, deviceSn: sn);
    }
    expect(seeds.values.toSet(), hasLength(4));
  });
}
