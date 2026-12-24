import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_device_api/ranch_device_api.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

class _FakeNearbyScanner extends RanchNearbyScanner {
  _FakeNearbyScanner(this._snapshot, {this.inspectedSn, this.failCount = 0});

  NearbyScanSnapshot _snapshot;
  final String? inspectedSn;
  int failCount;
  int inspectCalls = 0;
  bool turnOnCalled = false;

  @override
  NearbyScanSnapshot get snapshot => _snapshot;

  @override
  Future<void> startScan({
    Duration timeout = const Duration(seconds: 12),
  }) async {}

  @override
  Future<void> stopScan() async {}

  @override
  Future<bool> turnOnBluetooth() async {
    turnOnCalled = true;
    _snapshot = const NearbyScanSnapshot(
      scanning: false,
      issue: NearbyScanIssue.none,
      devices: [
        NearbyDiscoveredDevice(
          id: 'AA:BB:CC:DD:EE:FF',
          name: 'Moxton-Sheep-018',
          rssi: -52,
        ),
      ],
    );
    notifyListeners();
    return true;
  }

  @override
  Future<bool> openSettings() async => true;

  @override
  Future<({String? sn, DeviceProductType? productType})?> inspectDevice(
    NearbyDiscoveredDevice device,
  ) async {
    inspectCalls++;
    if (failCount > 0) {
      failCount--;
      return null;
    }
    return (sn: inspectedSn, productType: device.productType);
  }
}

void main() {
  const scope = RanchScope(userId: 'u1', ranchId: 'r1');

  Widget buildApp(
    RanchNearbyScanner scanner, {
    bool disableAnimations = false,
    RanchDatabase? database,
  }) {
    return ProviderScope(
      overrides: [
        if (database != null) ranchDatabaseProvider.overrideWithValue(database),
        ranchAuthSessionProvider.overrideWith(
          (_) => RanchAuthSession(
            userId: 'u1',
            accessToken: 'token',
            expiresAt: DateTime.utc(2100),
          ),
        ),
        ranchMembershipsProvider.overrideWith(
          (_) => const [
            RanchMembership(
              ranch: {'id': 'r1', 'name': 'Demo Ranch'},
              role: RanchRole.owner,
            ),
          ],
        ),
      ],
      child: MaterialApp(
        theme: moxtonTheme(),
        locale: const Locale('zh', 'CN'),
        supportedLocales: ranchSupportedLocales,
        localizationsDelegates: ranchLocalizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: disableAnimations),
          child: child!,
        ),
        home: RanchAddDeviceHubPage(
          scope: scope,
          nearbyScanner: scanner,
          scanDuration: const Duration(seconds: 10),
        ),
      ),
    );
  }

  testWidgets('添加设备中心在蓝牙关闭时提示开启，开启并发现设备后可展示附近数羊仪', (tester) async {
    final scanner = _FakeNearbyScanner(
      const NearbyScanSnapshot(
        scanning: false,
        issue: NearbyScanIssue.adapterOff,
      ),
      inspectedSn: 'SC-018',
    );
    addTearDown(scanner.dispose);

    await tester.pumpWidget(buildApp(scanner));
    await tester.pumpAndSettle();

    expect(find.text('当前手机蓝牙已关闭，开启后可自动搜索附近设备'), findsOneWidget);
    expect(find.text('开启蓝牙'), findsOneWidget);

    await tester.tap(find.text('开启蓝牙'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(scanner.turnOnCalled, isTrue);
    expect(find.text('附近发现 1 台设备'), findsOneWidget);
    expect(find.text('Moxton-Sheep-018'), findsOneWidget);
  });

  testWidgets('点击附近设备弹出连接状态底板，失败可回退并在重试后恢复连接', (tester) async {
    final db = RanchDatabase.memory();
    addTearDown(db.close);
    final scanner = _FakeNearbyScanner(
      const NearbyScanSnapshot(
        scanning: false,
        issue: NearbyScanIssue.none,
        devices: [
          NearbyDiscoveredDevice(
            id: 'AA:BB:CC:DD:EE:FF',
            name: 'Moxton-Sheep-018',
            rssi: -48,
          ),
        ],
      ),
      inspectedSn: 'SC-018',
      failCount: 1,
    );
    addTearDown(scanner.dispose);

    await tester.pumpWidget(
      buildApp(scanner, disableAnimations: true, database: db),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Moxton-Sheep-018'));
    await tester.pumpAndSettle();

    // 首次读取失败停留在连接弹窗失败态，提供重试与手动设置入口。
    expect(find.byType(MoxtonDeviceConnectionSurface), findsOneWidget);
    expect(find.text('重新连接'), findsOneWidget);
    expect(find.text('手动设置'), findsOneWidget);
    expect(scanner.inspectCalls, 1);

    // 点击重试后读取成功，自动跳转绑定页并预填 SN。
    await tester.tap(find.text('重新连接'));
    await tester.pumpAndSettle();
    expect(scanner.inspectCalls, 2);
    expect(find.byType(RanchAddDevicePage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
