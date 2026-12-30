import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_app/home_products.dart';
import 'package:ranch_app/main.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

class _MemoryStorage implements RanchKeyValueStorage {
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
  const scopeA = RanchScope(userId: 'user-a', ranchId: 'ranch-a');
  const scopeB = RanchScope(userId: 'user-b', ranchId: 'ranch-a');
  const scopeRanch2 = RanchScope(userId: 'user-a', ranchId: 'ranch-b');
  const recordId = '8e23c140-3cd1-4b6a-ab76-212f1af95328';

  late RanchDatabase db;
  late RanchSecureTokenStore store;

  Future<void> seedZone(
    RanchScope scope,
    String id,
    String name, {
    bool withBoundary = false,
  }) async {
    await db.customStatement(
      'INSERT OR REPLACE INTO local_zones (account_id,ranch_id,zone_id,name,boundary_geo_json,version,updated_at) VALUES (?,?,?,?,?,1,0)',
      [
        scope.userId,
        scope.ranchId,
        id,
        name,
        withBoundary
            ? '{"type":"Polygon","coordinates":[[[150,-30],[150.02,-30],[150.02,-30.02],[150,-30]]]}'
            : null,
      ],
    );
  }

  setUp(() async {
    db = RanchDatabase.memory();
    store = RanchSecureTokenStore(storage: _MemoryStorage());
  });

  tearDown(() async => db.close());

  testWidgets('首页地图折叠按账号和牧场独立保存，切 Tab 与全屏返回保持折叠态', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await seedZone(scopeA, 'z1', 'North paddock', withBoundary: true);
    await seedZone(scopeA, 'z2', 'Empty paddock');
    await seedZone(scopeRanch2, 'z3', 'East paddock');
    await db.cacheDevices(scopeA, [
      {
        'id': 'dev-1',
        'device_sn': 'WA-001',
        'name': 'Analyzer 01',
        'product_type': 'wool_analyzer',
        'zone_id': 'z1',
        'status': 'active',
      },
    ]);

    Future<void> mountShell(RanchScope current) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ranchSecureTokenStoreProvider.overrideWithValue(store),
            cloudHttpClientProvider.overrideWith(
              (ref) => ref.watch(appCloudHttpClientProvider),
            ),
            appRanchDatabaseProvider.overrideWithValue(db),
            ranchDatabaseProvider.overrideWithValue(db),
            woolDatabaseProvider.overrideWithValue(db),
            ranchInternetProvider.overrideWith((_) => Stream.value(false)),
            ranchMapsConfiguredProvider.overrideWith((_) async => false),
            ranchAuthSessionProvider.overrideWith(
              (_) => RanchAuthSession(
                userId: current.userId,
                accessToken: 'token',
                expiresAt: DateTime.utc(2100),
              ),
            ),
            activeRanchIdProvider.overrideWith((_) => current.ranchId),
            ranchMembershipsProvider.overrideWith(
              (_) => [
                RanchMembership(
                  ranch: {'id': current.ranchId, 'name': 'Moxton Station'},
                  role: RanchRole.owner,
                ),
              ],
            ),
          ],
          child: const MainApp(),
        ),
      );
      await tester.pumpAndSettle();
    }

    await mountShell(scopeA);
    expect(find.byType(RanchMapCard), findsOneWidget);
    expect(find.text('Set farm location'), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);

    // 选空分区提示切回全部分区。
    await tester.ensureVisible(
      find.widgetWithText(MoxtonZoneTab, 'Empty paddock'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MoxtonZoneTab, 'Empty paddock'));
    await tester.pumpAndSettle();
    expect(find.text('Show all paddocks'), findsOneWidget);
    final showAll = find.widgetWithText(OutlinedButton, 'Show all paddocks');
    final syncPill = find.byKey(const ValueKey('global-sync-queue-pill'));
    expect(
      tester.getRect(showAll).bottom,
      lessThanOrEqualTo(tester.getRect(syncPill).top),
    );
    await tester.ensureVisible(find.text('Show all paddocks'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show all paddocks'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(
      find.widgetWithText(MoxtonZoneTab, 'North paddock'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MoxtonZoneTab, 'North paddock'));
    await tester.pumpAndSettle();
    // 地图下方联动手柄：先切到紧凑态，再点击折叠地图。
    final mapHandle = find.byType(MoxtonLinkedPanelHandle);
    expect(mapHandle, findsOneWidget);
    await tester.tap(mapHandle);
    await tester.pumpAndSettle();
    expect(find.byType(RanchMapCard), findsOneWidget);
    await tester.tap(find.byTooltip('Collapse map'));
    await tester.pumpAndSettle();
    expect(find.byType(RanchMapCard), findsNothing);
    expect(find.textContaining('Show map'), findsOneWidget);

    // 切到我的 Tab 再返回首页，地图保持折叠且选中分区不变。
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Farm'));
    await tester.pumpAndSettle();
    expect(find.byType(RanchMapCard), findsNothing);
    expect(find.textContaining('Show map'), findsOneWidget);
    expect(find.text('Analyzer 01'), findsOneWidget);

    // 从折叠横条进入全屏地图再返回，仍保持折叠且底栏在全屏时隐藏。
    await tester.tap(find.byTooltip('Expand map'));
    await tester.pumpAndSettle();
    expect(find.byType(RanchMapWorkspacePage), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.byType(RanchMapCard), findsNothing);
    expect(find.textContaining('Show map'), findsOneWidget);

    // 切换其他账号或其他牧场，地图默认保持展开，互不串扰。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await mountShell(scopeB);
    expect(find.byType(RanchMapCard), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await mountShell(scopeRanch2);
    expect(find.byType(RanchMapCard), findsOneWidget);

    // 切回原账号和原牧场，恢复折叠状态。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await mountShell(scopeA);
    expect(find.byType(RanchMapCard), findsNothing);
    expect(find.textContaining('Show map'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('三主 Tab 下的所有二级页均隐藏底栏，牧场切换和右上角入口层级正确', (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await seedZone(scopeA, 'z1', 'North paddock');
    await seedZone(scopeA, 'z2', 'South paddock');
    await db.cacheDevices(scopeA, [
      {
        'id': 'cloud-dev-1',
        'device_sn': 'WA-001',
        'name': 'Analyzer 01',
        'product_type': 'wool_analyzer',
        'zone_id': 'z1',
        'status': 'active',
      },
    ]);
    await db.persistBoardImport(
      BoardImport(
        scope: scopeA,
        deviceSn: 'WA-001',
        batchName: 'Summer batch',
        recordId: recordId,
        sourceBatchId: 1,
        animalId: 'AU-0001',
        record: {
          'record_id': recordId,
          'batch_id': 1,
          'animal_id': 'AU-0001',
          'time': '2026-12-15 09:00:00',
          'measured_at': '2026-12-15T09:00:00+10:00',
          'mode': 0,
          'source': 0,
          'unit': 'μm',
          'stats': {
            'mean': 19.5,
            'stddev': 3.1,
            'cv': 15.8,
            'minimum': 14,
            'maximum': 25,
            'median': 19,
            'points': 200,
            'bins': List.generate(31, (i) => i == 19 ? 200 : 0),
          },
          'distribution': {
            'bin_width_um': 1,
            'bins': List.generate(256, (i) => i == 19 ? 200 : 0),
          },
          'complete': true,
          'requested': 200,
          'captured': 200,
          'analyzed': 200,
          'light': 80,
          'comparison_id': '',
          'comparison_round': 0,
          'retest_group': null,
          'retest_number': 0,
        },
        availability: const {'details_available': false, 'original_count': 0},
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ranchSecureTokenStoreProvider.overrideWithValue(store),
          cloudHttpClientProvider.overrideWith(
            (ref) => ref.watch(appCloudHttpClientProvider),
          ),
          appRanchDatabaseProvider.overrideWithValue(db),
          ranchDatabaseProvider.overrideWithValue(db),
          woolDatabaseProvider.overrideWithValue(db),
          ranchInternetProvider.overrideWith((_) => Stream.value(false)),
          ranchMapsConfiguredProvider.overrideWith((_) async => false),
          ranchAuthSessionProvider.overrideWith(
            (_) => RanchAuthSession(
              userId: scopeA.userId,
              accessToken: 'token',
              expiresAt: DateTime.utc(2100),
            ),
          ),
          activeRanchIdProvider.overrideWith((_) => scopeA.ranchId),
          ranchMembershipsProvider.overrideWith(
            (_) => [
              RanchMembership(
                ranch: const {'id': 'ranch-a', 'name': 'Moxton Station'},
                role: RanchRole.owner,
                effectivePerms: defaultRanchPermissions(RanchRole.owner),
              ),
              RanchMembership(
                ranch: const {'id': 'ranch-b', 'name': 'River Station'},
                role: RanchRole.viewer,
                effectivePerms: defaultRanchPermissions(RanchRole.viewer),
              ),
            ],
          ),
        ],
        child: const MainApp(),
      ),
    );
    await tester.pumpAndSettle();

    // 左上角牧场名弹出底部选择器。
    await tester.tap(find.text('Moxton Station'));
    await tester.pumpAndSettle();
    expect(find.text('Switch farm'), findsOneWidget);
    expect(find.text('River Station'), findsOneWidget);
    expect(find.text('Create farm or accept invitations'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    // 右上角「＋」菜单仅两项，进入添加设备中心隐藏底栏并展示手机雷达动画。
    await tester.tap(find.byTooltip('Device actions'));
    await tester.pumpAndSettle();
    expect(find.text('Add device'), findsOneWidget);
    expect(find.text('Scan QR code'), findsOneWidget);
    await tester.tap(find.text('Add device'));
    await tester.pumpAndSettle();
    expect(find.byType(AddDeviceHubPage), findsOneWidget);
    expect(find.byType(MoxtonPhoneRadar), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();

    // 分区栏管理图标进入「管理分区」隐藏底栏。
    await tester.tap(find.byTooltip('Manage paddocks'));
    await tester.pumpAndSettle();
    expect(find.byType(RanchZoneManagementPage), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();

    // 测毛仪大卡进入单次检测详情隐藏底栏。
    await tester.tap(find.byTooltip('Card options for Analyzer 01'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Large'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('View test details'));
    await tester.pumpAndSettle();
    expect(find.byType(WoolRecordPage), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);

    // 从「资产 → 畜群」顶栏快捷入口进入测毛与硬件报告，再进入单次检测详情，均隐藏底栏。
    await tester.tap(find.text('Assets'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(SegmentedButton<String>),
        matching: find.text('Livestock'),
      ),
    );
    await tester.pumpAndSettle();
    final reportsEntry = find.byKey(
      const ValueKey('livestock-reports-entry-btn'),
    );
    expect(reportsEntry, findsOneWidget);
    expect(tester.getSize(reportsEntry).height, greaterThanOrEqualTo(48));
    await tester.tap(reportsEntry);
    await tester.pumpAndSettle();
    expect(find.byType(WoolReportsPage), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    await tester.scrollUntilVisible(
      find.text('AU-0001'),
      300,
      scrollable: find
          .descendant(
            of: find.byType(WoolReportsPage),
            matching: find.byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            ),
          )
          .first,
    );
    await tester.ensureVisible(find.text('AU-0001'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AU-0001'));
    await tester.pumpAndSettle();
    expect(find.byType(WoolRecordPage), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(WoolReportsPage), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);

    // 我的页进入离线同步队列（云队列）和账号二级页均隐藏底栏。
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('profile-sync-queue-row')));
    await tester.pumpAndSettle();
    expect(find.byType(RanchCloudQueuePage), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Current account'));
    await tester.pumpAndSettle();
    expect(find.byType(RanchAccountPage), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('只读成员禁用首页添加入口，进入管理分区仅保留个人排序', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await seedZone(scopeA, 'z1', 'North paddock');
    await seedZone(scopeA, 'z2', 'South paddock');

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ranchSecureTokenStoreProvider.overrideWithValue(store),
          cloudHttpClientProvider.overrideWith(
            (ref) => ref.watch(appCloudHttpClientProvider),
          ),
          appRanchDatabaseProvider.overrideWithValue(db),
          ranchDatabaseProvider.overrideWithValue(db),
          woolDatabaseProvider.overrideWithValue(db),
          ranchInternetProvider.overrideWith((_) => Stream.value(false)),
          ranchMapsConfiguredProvider.overrideWith((_) async => false),
          ranchAuthSessionProvider.overrideWith(
            (_) => RanchAuthSession(
              userId: scopeA.userId,
              accessToken: 'token',
              expiresAt: DateTime.utc(2100),
            ),
          ),
          activeRanchIdProvider.overrideWith((_) => scopeA.ranchId),
          ranchMembershipsProvider.overrideWith(
            (_) => [
              const RanchMembership(
                ranch: {'id': 'ranch-a', 'name': 'Moxton Station'},
                role: RanchRole.viewer,
              ),
            ],
          ),
        ],
        child: const MainApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Device actions'));
    await tester.pumpAndSettle();
    expect(find.text('Add device'), findsNothing);

    await tester.tap(find.byTooltip('Manage paddocks'));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('New paddock'), findsNothing);
    expect(find.byTooltip('Manage North paddock'), findsNothing);
    expect(find.byIcon(Icons.drag_indicator), findsNWidgets(2));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  for (final locale in const [Locale('zh', 'CN'), Locale('en', 'AU')]) {
    testWidgets('360dp 1.3x 文字缩放下首页折叠地图与管理分区无溢出 (${locale.languageCode})', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await seedZone(scopeA, 'z1', '北部超长牧区测试名称一二三', withBoundary: true);
      await seedZone(scopeA, 'z2', '育幼区');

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
                userId: scopeA.userId,
                accessToken: 'token',
                expiresAt: DateTime.utc(2100),
              ),
            ),
            activeRanchIdProvider.overrideWith((_) => scopeA.ranchId),
            ranchMembershipsProvider.overrideWith(
              (_) => [
                const RanchMembership(
                  ranch: {'id': 'ranch-a', 'name': '莫克斯顿牧场示范基地'},
                  role: RanchRole.owner,
                ),
              ],
            ),
          ],
          child: MaterialApp(
            theme: moxtonTheme(),
            locale: locale,
            localizationsDelegates: ranchLocalizationsDelegates,
            supportedLocales: ranchSupportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!,
            ),
            home: RanchHomePage(scope: scopeA, onScan: () {}, onAdd: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final strings = await RanchStrings.loadLocale(locale.languageCode);
      await tester.tap(find.byType(MoxtonLinkedPanelHandle));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip(strings.text('homeCollapseMap')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip(strings.text('zoneManage')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  }

  testWidgets('空分区状态同时展示添加设备与查看全部分区，且分区标签颜色互异', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await seedZone(scopeA, 'z1', 'North paddock', withBoundary: true);
    await seedZone(scopeA, 'z2', 'Empty paddock', withBoundary: true);
    await db.cacheDevices(scopeA, [
      {
        'id': 'dev-1',
        'device_sn': 'WA-001',
        'name': 'Analyzer 01',
        'product_type': 'wool_analyzer',
        'zone_id': 'z1',
        'status': 'active',
      },
    ]);

    String? addedInZone;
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
              userId: scopeA.userId,
              accessToken: 'token',
              expiresAt: DateTime.utc(2100),
            ),
          ),
          activeRanchIdProvider.overrideWith((_) => scopeA.ranchId),
          ranchMembershipsProvider.overrideWith(
            (_) => [
              const RanchMembership(
                ranch: {'id': 'ranch-a', 'name': 'Moxton Station'},
                role: RanchRole.owner,
              ),
            ],
          ),
        ],
        child: MaterialApp(
          theme: moxtonTheme(),
          locale: const Locale('zh', 'CN'),
          localizationsDelegates: ranchLocalizationsDelegates,
          supportedLocales: ranchSupportedLocales,
          home: RanchHomePage(
            scope: scopeA,
            onScan: () {},
            onAddInZone: (zoneId) => addedInZone = zoneId,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 验证不同分区使用不同的主题区分色。
    final tabs = tester
        .widgetList<MoxtonZoneTab>(find.byType(MoxtonZoneTab))
        .toList();
    expect(tabs.length, 3);
    expect(tabs[0].indicatorColor, isNull);
    expect(tabs[1].indicatorColor, isNotNull);
    expect(tabs[2].indicatorColor, isNotNull);
    expect(tabs[1].indicatorColor, isNot(equals(tabs[2].indicatorColor)));

    // 切到空分区后，同时展示“添加设备”和“查看全部分区”。
    await tester.ensureVisible(
      find.widgetWithText(MoxtonZoneTab, 'Empty paddock'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MoxtonZoneTab, 'Empty paddock'));
    await tester.pumpAndSettle();
    expect(find.text('添加设备'), findsOneWidget);
    expect(find.text('查看全部分区'), findsOneWidget);

    await tester.tap(find.text('添加设备'));
    await tester.pumpAndSettle();
    expect(addedInZone, 'z2');

    await tester.tap(find.text('查看全部分区'));
    await tester.pumpAndSettle();
    expect(find.text('Analyzer 01'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('Shots 1605: 全局离线同步队列胶囊在主壳常驻可见且点击可展开明细抽屉', (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await db.queueFieldMutation(
      scopeA,
      mutationId: 'shell-m1',
      kind: 'finance_transaction',
      targetId: 'tx-1',
      clientUuid: 'shell-uuid-1',
      payload: const {'direction': 'OUT', 'amount': 32.0},
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ranchSecureTokenStoreProvider.overrideWithValue(store),
          cloudHttpClientProvider.overrideWith(
            (ref) => ref.watch(appCloudHttpClientProvider),
          ),
          appRanchDatabaseProvider.overrideWithValue(db),
          ranchDatabaseProvider.overrideWithValue(db),
          woolDatabaseProvider.overrideWithValue(db),
          ranchInternetProvider.overrideWith((_) => Stream.value(false)),
          ranchMapsConfiguredProvider.overrideWith((_) async => false),
          ranchAuthSessionProvider.overrideWith(
            (_) => RanchAuthSession(
              userId: scopeA.userId,
              accessToken: 'token',
              expiresAt: DateTime.utc(2100),
            ),
          ),
          activeRanchIdProvider.overrideWith((_) => scopeA.ranchId),
          ranchMembershipsProvider.overrideWith(
            (_) => [
              const RanchMembership(
                ranch: {'id': 'ranch-a', 'name': 'Moxton Station'},
                role: RanchRole.owner,
              ),
            ],
          ),
        ],
        child: const MainApp(),
      ),
    );
    await tester.pumpAndSettle();

    final pill = find.byType(MoxtonSyncQueuePill);
    expect(pill, findsOneWidget);
    expect(tester.getSize(pill).height, greaterThanOrEqualTo(48));
    await tester.tap(pill);
    await tester.pumpAndSettle();
    expect(find.byType(MoxtonSyncStepList), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('4 角色动态 3–5 Tab 架构：牧场主 5 Tab、现场员工 4 Tab、专职财务 3–4 Tab、极简只读 3 Tab', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Future<List<String>> mountForRole({
      required RanchRole role,
      required Map<String, dynamic> effectivePerms,
      Locale locale = const Locale('zh', 'CN'),
    }) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appLocaleProvider.overrideWith((_) => locale),
            ranchSecureTokenStoreProvider.overrideWithValue(store),
            cloudHttpClientProvider.overrideWith(
              (ref) => ref.watch(appCloudHttpClientProvider),
            ),
            appRanchDatabaseProvider.overrideWithValue(db),
            ranchDatabaseProvider.overrideWithValue(db),
            woolDatabaseProvider.overrideWithValue(db),
            ranchInternetProvider.overrideWith((_) => Stream.value(false)),
            ranchMapsConfiguredProvider.overrideWith((_) async => false),
            ranchAuthSessionProvider.overrideWith(
              (_) => RanchAuthSession(
                userId: scopeA.userId,
                accessToken: 'token',
                expiresAt: DateTime.utc(2100),
              ),
            ),
            activeRanchIdProvider.overrideWith((_) => scopeA.ranchId),
            ranchMembershipsProvider.overrideWith(
              (_) => [
                RanchMembership(
                  ranch: const {'id': 'ranch-a', 'name': 'Moxton Station'},
                  role: role,
                  effectivePerms: effectivePerms,
                ),
              ],
            ),
          ],
          child: const MainApp(),
        ),
      );
      await tester.pumpAndSettle();
      final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(bar.destinations.length, lessThanOrEqualTo(5));
      expect(bar.destinations.length, greaterThanOrEqualTo(3));
      return bar.destinations
          .cast<NavigationDestination>()
          .map((d) => d.label)
          .toList(growable: false);
    }

    // 1. 牧场主（Owner）：5 Tab（牧场 / 资产 / 作业 / 财务 / 我的），原「报告」已移出底栏。
    final ownerTabs = await mountForRole(
      role: RanchRole.owner,
      effectivePerms: defaultRanchPermissions(RanchRole.owner),
    );
    expect(ownerTabs, const ['牧场', '资产', '作业', '财务', '我的']);
    expect(ownerTabs, hasLength(5));
    expect(ownerTabs, isNot(contains('报告')));

    // 牧场主进入「作业」可切换「任务中心 / 牧场日程」。
    await tester.tap(find.text('作业'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('operations-segment-control')),
      findsOneWidget,
    );
    expect(find.text('任务中心'), findsOneWidget);
    expect(find.text('牧场日程'), findsOneWidget);
    expect(find.byType(FarmTasksPage), findsOneWidget);
    await tester.tap(find.text('牧场日程'));
    await tester.pumpAndSettle();
    expect(find.byType(RanchCalendarPage), findsOneWidget);

    // 牧场主在「资产 → 畜群」顶栏一步直达「测毛与硬件报告」。
    await tester.tap(find.text('资产'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(SegmentedButton<String>),
        matching: find.text('畜群'),
      ),
    );
    await tester.pumpAndSettle();
    final reportsBtn = find.byKey(
      const ValueKey('livestock-reports-entry-btn'),
    );
    expect(reportsBtn, findsOneWidget);
    expect(find.text('报告'), findsOneWidget);
    expect(find.byTooltip('测毛与硬件报告'), findsOneWidget);
    expect(tester.getSize(reportsBtn).height, greaterThanOrEqualTo(48));
    await tester.tap(reportsBtn);
    await tester.pumpAndSettle();
    expect(find.byType(WoolReportsPage), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(BackButton), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    // 2. 现场员工（Operator）：无 finance:read，自动隐藏财务，收口为 4 Tab。
    final operatorTabs = await mountForRole(
      role: RanchRole.operator,
      effectivePerms: defaultRanchPermissions(RanchRole.operator),
    );
    expect(operatorTabs, const ['牧场', '资产', '作业', '我的']);
    expect(operatorTabs, hasLength(4));
    expect(operatorTabs, isNot(contains('财务')));

    // 3. 专职财务（仅 finance 权限，无 asset:read 与 task:read）：3–4 Tab（此处 4 Tab），进入「作业」直接呈现只读牧场日程。
    final financeTabs = await mountForRole(
      role: RanchRole.viewer,
      effectivePerms: const {
        'iot': {'level': 'none'},
        'asset': {'level': 'none'},
        'task': {'level': 'none', 'scope': 'assigned_only'},
        'finance': {'level': 'admin', 'sensitive': true},
      },
    );
    expect(financeTabs, const ['牧场', '作业', '财务', '我的']);
    expect(financeTabs.length, inInclusiveRange(3, 4));
    await tester.tap(find.text('作业'));
    await tester.pumpAndSettle();
    expect(find.byType(RanchCalendarPage), findsOneWidget);
    expect(find.byType(FarmTasksPage), findsNothing);
    expect(
      find.byKey(const ValueKey('operations-segment-control')),
      findsNothing,
    );
    expect(find.byType(FloatingActionButton), findsNothing);

    // 4. 无扩展权限观察者：极简 3 Tab。
    final minimalTabs = await mountForRole(
      role: RanchRole.viewer,
      effectivePerms: const {
        'iot': {'level': 'read'},
        'asset': {'level': 'none'},
        'task': {'level': 'none', 'scope': 'assigned_only'},
        'finance': {'level': 'none', 'sensitive': false},
      },
    );
    expect(minimalTabs, const ['牧场', '作业', '我的']);
    expect(minimalTabs, hasLength(3));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  for (final locale in const [Locale('zh', 'CN'), Locale('en', 'AU')]) {
    testWidgets(
      '390dp 窄屏与 1.3x 字号下 5 Tab 满配底栏、作业分段与畜群报告入口零溢出 (${locale.languageCode})',
      (tester) async {
        final errors = <FlutterErrorDetails>[];
        final prevOnError = FlutterError.onError!;
        FlutterError.onError = (details) {
          errors.add(details);
          prevOnError(details);
        };
        addTearDown(() => FlutterError.onError = prevOnError);

        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await seedZone(scopeA, 'z1', 'North paddock', withBoundary: true);

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 844),
              textScaler: TextScaler.linear(1.3),
            ),
            child: ProviderScope(
              overrides: [
                appLocaleProvider.overrideWith((_) => locale),
                ranchSecureTokenStoreProvider.overrideWithValue(store),
                cloudHttpClientProvider.overrideWith(
                  (ref) => ref.watch(appCloudHttpClientProvider),
                ),
                appRanchDatabaseProvider.overrideWithValue(db),
                ranchDatabaseProvider.overrideWithValue(db),
                woolDatabaseProvider.overrideWithValue(db),
                ranchInternetProvider.overrideWith((_) => Stream.value(false)),
                ranchMapsConfiguredProvider.overrideWith((_) async => false),
                ranchAuthSessionProvider.overrideWith(
                  (_) => RanchAuthSession(
                    userId: scopeA.userId,
                    accessToken: 'token',
                    expiresAt: DateTime.utc(2100),
                  ),
                ),
                activeRanchIdProvider.overrideWith((_) => scopeA.ranchId),
                ranchMembershipsProvider.overrideWith(
                  (_) => [
                    RanchMembership(
                      ranch: const {'id': 'ranch-a', 'name': 'Moxton Station'},
                      role: RanchRole.owner,
                      effectivePerms: defaultRanchPermissions(RanchRole.owner),
                    ),
                  ],
                ),
              ],
              child: const MainApp(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
        expect(bar.destinations, hasLength(5));
        expect(errors, isEmpty);
        expect(tester.takeException(), isNull);

        final strings = await RanchStrings.loadLocale(locale.languageCode);

        // 切至「资产 → 畜群」检查顶栏「测毛与硬件报告」快捷按钮不溢出且满足 48dp 触控区。
        await tester.tap(find.text(strings.text('assetsTabTitle')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(SegmentedButton<String>),
            matching: find.text(strings.text('livestock')),
          ),
        );
        await tester.pumpAndSettle();
        final reportsBtn = find.byKey(
          const ValueKey('livestock-reports-entry-btn'),
        );
        expect(reportsBtn, findsOneWidget);
        expect(tester.getSize(reportsBtn).height, greaterThanOrEqualTo(48));
        expect(errors, isEmpty);

        // 切至「作业」检查顶部「任务中心 / 牧场日程」分段零溢出且触控高度 >= 48dp。
        await tester.tap(find.text(strings.text('operationsTabTitle')));
        await tester.pumpAndSettle();
        final seg = find.byKey(const ValueKey('operations-segment-control'));
        expect(seg, findsOneWidget);
        expect(tester.getSize(seg).height, greaterThanOrEqualTo(48));
        expect(errors, isEmpty);

        await tester.tap(find.text(strings.text('operationsSegmentCalendar')));
        await tester.pumpAndSettle();
        expect(find.byType(RanchCalendarPage), findsOneWidget);
        expect(errors, isEmpty);

        // 切至「财务」与「我的」确认零溢出。
        await tester.tap(find.text(strings.text('financeTitle')));
        await tester.pumpAndSettle();
        expect(errors, isEmpty);

        final profileLabel = locale.languageCode == 'zh' ? '我的' : 'Profile';
        await tester.tap(find.text(profileLabel));
        await tester.pumpAndSettle();
        expect(errors, isEmpty);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  }

  testWidgets('顶栏天气胶囊与全局悬浮离线同步胶囊：在线隐藏同步胶囊，离线/待同步/失败跨 Tab 浮现', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final weatherClient = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('token'),
      transport: MockClient((request) async {
        if (request.url.path.endsWith('/weather')) {
          return http.Response(
            jsonEncode({
              'available': true,
              'current': {
                'temperature_c': 13,
                'condition_code': 'LIGHT_RAIN',
                'description': 'Light rain',
              },
              'forecast': [
                {
                  'date': '2026-12-30T00:00:00Z',
                  'high_c': 16,
                  'low_c': 9,
                  'precipitation_probability': 70,
                  'rain_mm': 5.2,
                  'rain_warning': true,
                },
              ],
            }),
            200,
          );
        }
        return http.Response('[]', 200);
      }),
    );
    addTearDown(weatherClient.close);

    Future<void> mountShell({required bool online}) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appLocaleProvider.overrideWith((_) => const Locale('zh', 'CN')),
            ranchSecureTokenStoreProvider.overrideWithValue(store),
            cloudHttpClientProvider.overrideWithValue(weatherClient),
            appRanchDatabaseProvider.overrideWithValue(db),
            ranchDatabaseProvider.overrideWithValue(db),
            woolDatabaseProvider.overrideWithValue(db),
            ranchInternetProvider.overrideWith((_) => Stream.value(online)),
            ranchMapsConfiguredProvider.overrideWith((_) async => false),
            ranchAuthSessionProvider.overrideWith(
              (_) => RanchAuthSession(
                userId: scopeA.userId,
                accessToken: 'token',
                expiresAt: DateTime.utc(2100),
              ),
            ),
            activeRanchIdProvider.overrideWith((_) => scopeA.ranchId),
            ranchMembershipsProvider.overrideWith(
              (_) => const [
                RanchMembership(
                  ranch: {'id': 'ranch-a', 'name': 'Moxton Station'},
                  role: RanchRole.owner,
                ),
              ],
            ),
          ],
          child: const MainApp(),
        ),
      );
      await tester.pumpAndSettle();
    }

    // 1. 在线且无待同步/异常项时：隐藏全局悬浮同步胶囊，首页顶栏在「+」左侧显示天气胶囊。
    await mountShell(online: true);
    expect(find.byKey(const ValueKey('global-sync-queue-pill')), findsNothing);
    expect(find.byType(MoxtonWeatherPillBar), findsNothing);
    final weatherBtn = find.byKey(const ValueKey('home-top-weather-btn'));
    expect(weatherBtn, findsOneWidget);
    expect(find.text('13°C'), findsOneWidget);
    expect(find.byTooltip('设备操作'), findsOneWidget);
    expect(
      tester.getRect(weatherBtn).right,
      lessThanOrEqualTo(tester.getRect(find.byTooltip('设备操作')).left + 1),
    );

    // 2. 离线状态：天气隐藏，左下角浮现全局离线同步胶囊且切 Tab 仍保持可见。
    await mountShell(online: false);
    expect(find.byKey(const ValueKey('home-top-weather-btn')), findsNothing);
    final offlinePill = find.byKey(const ValueKey('global-sync-queue-pill'));
    expect(offlinePill, findsOneWidget);
    expect(find.text('离线模式'), findsOneWidget);
    expect(tester.getSize(offlinePill).height, greaterThanOrEqualTo(48));

    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    expect(offlinePill, findsOneWidget);

    // 3. 在线但存在待同步/失败队列时：全局悬浮胶囊展示待同步计数与受阻红标，点击抽屉可进入队列页。
    await db.queueFieldMutation(
      scopeA,
      mutationId: 'top-m1',
      kind: 'farm_note',
      targetId: 'note-1',
      clientUuid: 'top-uuid-1',
      payload: const {'title': 'Water check'},
    );
    await mountShell(online: true);
    expect(
      find.byKey(const ValueKey('global-sync-queue-pill')),
      findsOneWidget,
    );
    expect(find.text('待同步 · 剩余 1 项'), findsOneWidget);

    await db.finishFieldMutation(
      scopeA,
      'top-m1',
      status: 'failed',
      errorCode: 'INSUFFICIENT_STOCK',
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.sync_problem_rounded), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('global-sync-queue-pill')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看完整队列'));
    await tester.pumpAndSettle();
    expect(find.byType(RanchCloudQueuePage), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
