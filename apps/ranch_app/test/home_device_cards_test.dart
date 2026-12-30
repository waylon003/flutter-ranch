import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_app/home_products.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

class _Storage implements RanchKeyValueStorage {
  final values = <String, String>{};
  @override
  Future<String?> read({required String key}) async => values[key];
  @override
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }

  @override
  Future<void> delete({required String key}) async {
    values.remove(key);
  }
}

void main() {
  const a = RanchScope(userId: 'a', ranchId: 'one');
  const b = RanchScope(userId: 'b', ranchId: 'one');
  const c = RanchScope(userId: 'a', ranchId: 'two');
  late RanchDatabase db;
  late RanchSecureTokenStore store;
  late List<String> opened;
  setUp(() async {
    store = RanchSecureTokenStore(storage: _Storage());
    db = RanchDatabase.memory();
    opened = [];
    for (final scope in [a, b, c]) {
      await db.cacheDevices(scope, [
        for (final (sn, type) in [
          ('A1', 'wool_analyzer'),
          ('A2', 'wool_analyzer'),
          ('C1', 'ai_camera'),
          ('P1', 'rfid_printer'),
        ])
          {
            'device_sn': sn,
            'name': 'Device $sn',
            'product_type': type,
            'status': 'active',
          },
      ]);
    }
  });
  tearDown(() async => db.close());

  Future<void> show(
    WidgetTester tester,
    RanchScope scope, {
    bool viewer = false,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          if (viewer) ...[
            ranchAuthSessionProvider.overrideWith(
              (_) => RanchAuthSession(
                userId: scope.userId,
                accessToken: 'test',
                expiresAt: DateTime.utc(2100),
              ),
            ),
            activeRanchIdProvider.overrideWith((_) => scope.ranchId),
            ranchMembershipsProvider.overrideWith(
              (_) => [
                RanchMembership(
                  ranch: {'id': scope.ranchId, 'name': 'Demo'},
                  role: RanchRole.viewer,
                ),
              ],
            ),
          ],
          ranchSecureTokenStoreProvider.overrideWithValue(store),
          ranchDatabaseProvider.overrideWithValue(db),
          woolDatabaseProvider.overrideWithValue(db),
          ranchInternetProvider.overrideWith((_) => Stream.value(false)),
          ranchMapsConfiguredProvider.overrideWith((_) async => false),
        ],
        child: MaterialApp(
          theme: moxtonTheme(),
          localizationsDelegates: ranchLocalizationsDelegates,
          supportedLocales: ranchSupportedLocales,
          locale: const Locale('en', 'AU'),
          home: RanchHomePage(
            scope: scope,
            onScan: () => fail('unexpected scan'),
            products: homeProducts(
              scope,
              (device) => opened.add(device.deviceSn),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder card(String sn) => find.ancestor(
    of: find.text('Device $sn'),
    matching: find.byType(MoxtonDeviceCard),
  );
  Future<void> dismiss(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }

  testWidgets('每台设备的大小与排序按用户和牧场保存，访客无管理入口', (tester) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await show(tester, a);
    final small = tester.getSize(card('A1')).width;
    await tester.longPress(find.text('Device A1'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.text('Device settings'), findsNothing);
    expect(find.text('Move to paddock'), findsNothing);
    await tester.tap(find.text('Size'));
    await tester.pumpAndSettle();
    expect(tester.getSize(card('A1')).width, greaterThan(small));
    expect(tester.getSize(card('A2')).width, small);
    expect(opened, isEmpty);
    await tester.tap(find.byTooltip('Done'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Card options for Device A1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reorder devices'));
    await tester.pumpAndSettle();
    await tester.timedDrag(
      find.byIcon(Icons.drag_handle).first,
      const Offset(0, 124),
      const Duration(milliseconds: 650),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await dismiss(tester);
    for (final scope in [b, c]) {
      await show(tester, scope);
      expect(tester.getSize(card('A1')).width, small);
      expect(
        tester.getTopLeft(card('A1')).dx,
        lessThan(tester.getTopLeft(card('A2')).dx),
      );
    }
    await show(tester, a);
    expect(tester.getSize(card('A1')).width, greaterThan(small));
    expect(
      tester.getTopLeft(card('A2')).dy,
      lessThan(tester.getTopLeft(card('A1')).dy),
    );
    await dismiss(tester);
  });

  testWidgets('未登录不能通过缓存卡片打开数羊仪控制页', (tester) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await show(tester, a);
    await tester.tap(find.text('Device C1'));
    await tester.pumpAndSettle();
    expect(
      find.text('Your farm role does not allow this action'),
      findsOneWidget,
    );
    expect(find.text('Live preview'), findsNothing);
    expect(find.text('BLE auto-connect'), findsNothing);
    await dismiss(tester);
  });

  testWidgets('数羊仪与耳标打印机打开各自页面，不触发测毛仪连接', (tester) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await show(tester, a, viewer: true);
    for (final (sn, title) in [('C1', 'Live preview'), ('P1', 'Print jobs')]) {
      await tester.tap(find.text('Device $sn'));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      if (sn == 'C1') {
        expect(find.text('BLE auto-connect'), findsNothing);
        expect(find.text('Connect and preview'), findsNothing);
        await tester.tap(find.text('Device'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('unavailable while disconnected'),
          findsOneWidget,
        );
      }
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Device A2'));
    await tester.pumpAndSettle();
    expect(opened, ['A2']);
    await dismiss(tester);
  });

  testWidgets('管理员长按进入米家式多选编辑态，支持多选置顶、批量切大小与单选设置', (tester) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ranchSecureTokenStoreProvider.overrideWithValue(store),
          ranchDatabaseProvider.overrideWithValue(db),
          woolDatabaseProvider.overrideWithValue(db),
          ranchInternetProvider.overrideWith((_) => Stream.value(false)),
          ranchMapsConfiguredProvider.overrideWith((_) async => false),
          ranchAuthSessionProvider.overrideWith(
            (_) => RanchAuthSession(
              userId: a.userId,
              accessToken: 'token',
              expiresAt: DateTime.utc(2100),
            ),
          ),
          activeRanchIdProvider.overrideWith((_) => a.ranchId),
          ranchMembershipsProvider.overrideWith(
            (_) => [
              const RanchMembership(
                ranch: {'id': 'one', 'name': 'Moxton Station'},
                role: RanchRole.owner,
              ),
            ],
          ),
        ],
        child: MaterialApp(
          theme: moxtonTheme(),
          localizationsDelegates: ranchLocalizationsDelegates,
          supportedLocales: ranchSupportedLocales,
          locale: const Locale('zh', 'CN'),
          home: RanchHomePage(
            scope: a,
            onScan: () {},
            products: homeProducts(a, (device) => opened.add(device.deviceSn)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final smallWidth = tester.getSize(card('P1')).width;
    await tester.longPress(find.text('Device P1'));
    await tester.pumpAndSettle();
    expect(find.text('已选择 1'), findsOneWidget);
    expect(find.text('切换大小'), findsOneWidget);
    expect(find.text('移到顶部'), findsOneWidget);
    expect(find.text('移动分区'), findsOneWidget);
    expect(find.text('设备设置'), findsOneWidget);

    // 单击追加多选第二台设备。
    await tester.tap(find.text('Device C1'));
    await tester.pumpAndSettle();
    expect(find.text('已选择 2'), findsOneWidget);

    // 批量切换大小 + 移到顶部。
    await tester.tap(find.text('切换大小'));
    await tester.pumpAndSettle();
    final deviceScroll = find
        .descendant(
          of: find.byType(ListView).last,
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Device P1'),
      200,
      scrollable: deviceScroll,
    );
    await tester.pumpAndSettle();
    expect(tester.getSize(card('P1')).width, greaterThan(smallWidth));
    expect(tester.getSize(card('C1')).width, greaterThan(smallWidth));
    // AI 计数相机大卡不展示冗长的常驻 cameraGuide 引导文案，保持紧凑垂直密度。
    expect(find.textContaining('连接数羊仪热点'), findsNothing);
    expect(tester.getSize(card('C1')).height, lessThan(160));

    await tester.tap(find.text('移到顶部'));
    await tester.pumpAndSettle();
    final layout =
        await store.readCachedJson(a.userId, 'home.cards.v1.${a.ranchId}')
            as Map;
    expect(layout['order'], ['C1', 'P1', 'A1', 'A2']);
    // 点完成退出编辑态。
    await tester.tap(find.byTooltip('完成'));
    await tester.pumpAndSettle();
    expect(find.text('已选择 2'), findsNothing);
    expect(opened, isEmpty);
    await dismiss(tester);
  });

  testWidgets('卡片右下角一键快连按钮与主体点击互不干扰，且 WoolDevicePage autoConnect 自动触发连接', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final quickConnected = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ranchSecureTokenStoreProvider.overrideWithValue(store),
          ranchDatabaseProvider.overrideWithValue(db),
          woolDatabaseProvider.overrideWithValue(db),
          ranchInternetProvider.overrideWith((_) => Stream.value(false)),
          ranchMapsConfiguredProvider.overrideWith((_) async => false),
          ranchAuthSessionProvider.overrideWith(
            (_) => RanchAuthSession(
              userId: a.userId,
              accessToken: 'token',
              expiresAt: DateTime.utc(2100),
            ),
          ),
          activeRanchIdProvider.overrideWith((_) => a.ranchId),
          ranchMembershipsProvider.overrideWith(
            (_) => const [
              RanchMembership(
                ranch: {'id': 'one', 'name': 'Moxton Station'},
                role: RanchRole.owner,
              ),
            ],
          ),
        ],
        child: MaterialApp(
          theme: moxtonTheme(),
          localizationsDelegates: ranchLocalizationsDelegates,
          supportedLocales: ranchSupportedLocales,
          locale: const Locale('zh', 'CN'),
          home: RanchHomePage(
            scope: a,
            onScan: () {},
            products: homeProducts(
              a,
              (device) => opened.add(device.deviceSn),
              quickConnectAnalyzer: (device) =>
                  quickConnected.add(device.deviceSn),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 测毛仪与数羊仪均显示一键快连按钮。
    expect(find.byTooltip('快速连接 Device A1'), findsOneWidget);
    expect(find.byTooltip('快速连接 Device C1'), findsOneWidget);
    // 打印机不展示快连按钮。
    expect(find.byTooltip('快速连接 Device P1'), findsNothing);

    // 点快连按钮只触发 quickConnectAnalyzer，不触发普通打开。
    await tester.tap(find.byTooltip('快速连接 Device A1'));
    await tester.pumpAndSettle();
    expect(quickConnected, ['A1']);
    expect(opened, isEmpty);

    // 长按进入编辑态时隐藏快连按钮。
    await tester.longPress(find.text('Device A1'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('快速连接 Device A1'), findsNothing);
    await tester.tap(find.byTooltip('完成'));
    await tester.pumpAndSettle();

    // 验证 WoolDevicePage(autoConnect: true) 首帧自动触发 onConnectScan。
    await dismiss(tester);
    var scanTriggered = 0;
    final localA1 = (await findLocalDeviceBySn(
      database: db,
      scope: a,
      sn: 'A1',
    ))!;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ranchDatabaseProvider.overrideWithValue(db),
          woolDatabaseProvider.overrideWithValue(db),
          ranchAuthSessionProvider.overrideWith(
            (_) => RanchAuthSession(
              userId: a.userId,
              accessToken: 'token',
              expiresAt: DateTime.utc(2100),
            ),
          ),
          activeRanchIdProvider.overrideWith((_) => a.ranchId),
          ranchMembershipsProvider.overrideWith(
            (_) => const [
              RanchMembership(
                ranch: {'id': 'one', 'name': 'Moxton Station'},
                role: RanchRole.owner,
              ),
            ],
          ),
        ],
        child: MaterialApp(
          theme: moxtonTheme(),
          localizationsDelegates: ranchLocalizationsDelegates,
          supportedLocales: ranchSupportedLocales,
          locale: const Locale('zh', 'CN'),
          home: WoolDevicePage(
            scope: a,
            device: localA1,
            autoConnect: true,
            onConnectScan: (_) async {
              scanTriggered++;
              return null;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(scanTriggered, 1);
    await dismiss(tester);
  });
}
