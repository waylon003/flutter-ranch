import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_device_api/ranch_device_api.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

class _FakeNearbyScanner extends RanchNearbyScanner {
  _FakeNearbyScanner(this._snapshot, {this.inspectedSn});

  NearbyScanSnapshot _snapshot;
  final String? inspectedSn;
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
  ) async => (sn: inspectedSn, productType: device.productType);
}

void main() {
  const scope = RanchScope(userId: 'u1', ranchId: 'r1');

  Widget buildApp(RanchNearbyScanner scanner) {
    return ProviderScope(
      overrides: [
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
}
