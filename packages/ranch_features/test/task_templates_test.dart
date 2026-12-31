import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

const _scope = RanchScope(userId: 'user-a', ranchId: 'ranch-a');

class _StaticZonesRepository extends RanchZoneRepository {
  _StaticZonesRepository(RanchDatabase db, CloudHttpClient client)
    : super(database: db, client: client, canManage: (_) => true);

  @override
  Future<void> refresh(RanchScope scope) async {}

  @override
  Future<ZoneMapSummary> refreshMapSummary(RanchScope scope) async =>
      const ZoneMapSummary(zones: [], devices: [], recentTransfers: []);

  @override
  Future<ZoneMapSummary> loadMapSummary(RanchScope scope) async =>
      const ZoneMapSummary(zones: [], devices: [], recentTransfers: []);

  @override
  Future<ZoneMapContext> loadMapContext(RanchScope scope) async =>
      const ZoneMapContext();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('9 个内置任务模板在中英文下完整匹配分类、活动编码、默认目标、天气敏感与要点', () async {
    final zh = await RanchStrings.loadLocale('zh');
    final en = await RanchStrings.loadLocale('en');

    expect(builtInFarmTaskTemplates, hasLength(9));

    const expected = [
      (
        id: 'drenching',
        category: 'LIVESTOCK',
        code: 'DRENCHING',
        target: 'FLOCK',
        weather: false,
        zhTitle: '驱虫 / 药浴',
        enTitle: 'Drenching / Dipping',
        zhNotes: '核对药品批号、用量与休药期（WHP/ESI）',
        enNotes: 'Verify batch number, dosage, and WHP/ESI',
      ),
      (
        id: 'shearing',
        category: 'LIVESTOCK',
        code: 'SHEARING',
        target: 'FLOCK',
        weather: true,
        zhTitle: '剪毛入棚准备',
        enTitle: 'Shearing & Shedding Up',
        zhNotes: '确认无雨窗口，提前入棚防潮并清点入棚头数',
        enNotes: 'Confirm dry window, shed up early, and count head',
      ),
      (
        id: 'vaccination',
        category: 'LIVESTOCK',
        code: 'VACCINATION',
        target: 'FLOCK',
        weather: false,
        zhTitle: '疫苗 / 羔羊标记',
        enTitle: 'Vaccination & Marking',
        zhNotes: '记录接种头数、疫苗批次与异常个体',
        enNotes: 'Record head treated, vaccine batch, and any anomalies',
      ),
      (
        id: 'rotational_move',
        category: 'LIVESTOCK',
        code: 'ROTATIONAL_MOVE',
        target: 'FLOCK',
        weather: false,
        zhTitle: '轮牧转场',
        enTitle: 'Rotational Move',
        zhNotes: '核对转出/转入草场、饮水设施及实际头数',
        enNotes: 'Verify source/destination paddocks, water, and headcount',
      ),
      (
        id: 'feeding',
        category: 'LIVESTOCK',
        code: 'FEEDING',
        target: 'FLOCK',
        weather: false,
        zhTitle: '补饲 / 投料',
        enTitle: 'Supplementary Feeding',
        zhNotes: '核对草料和精料投喂量，检查补饲槽，登记饲料领用量。',
        enNotes:
            'Check forage and concentrate quantities, inspect feed troughs and record feed issued from stock.',
      ),
      (
        id: 'spray_fertilise',
        category: 'PADDOCK',
        code: 'SPRAY_FERTILISE',
        target: 'ZONE',
        weather: true,
        zhTitle: '草场施肥 / 喷药',
        enTitle: 'Fertilising / Spraying',
        zhNotes: '确认风速与无雨窗口，登记农资施用量',
        enNotes: 'Check wind and dry window, and log application rate',
      ),
      (
        id: 'fence_water_repair',
        category: 'MAINTENANCE',
        code: 'FENCE_WATER_REPAIR',
        target: 'FIXED_ASSET',
        weather: false,
        zhTitle: '围栏与饮水维修',
        enTitle: 'Fence & Water Repair',
        zhNotes: '拍照记录损坏与修复状态，登记耗材费用',
        enNotes: 'Photograph damage and repair, and record parts cost',
      ),
      (
        id: 'device_check',
        category: 'MAINTENANCE',
        code: 'DEVICE_CHECK',
        target: 'DEVICE',
        weather: false,
        zhTitle: '智能设备巡检校准',
        enTitle: 'Device Check & Calibration',
        zhNotes: '检查电量、在线状态、传感器清洁与校准',
        enNotes:
            'Check battery, connectivity, sensor cleanliness, and calibration',
      ),
      (
        id: 'routine_check',
        category: 'GENERAL',
        code: 'ROUTINE_CHECK',
        target: 'ZONE',
        weather: false,
        zhTitle: '日常巡场检查',
        enTitle: 'Routine Paddock Check',
        zhNotes: '巡查草情、围栏、饮水及羊群健康异常',
        enNotes: 'Inspect pasture, fences, water troughs, and stock health',
      ),
    ];

    for (var i = 0; i < expected.length; i++) {
      final item = builtInFarmTaskTemplates[i];
      final want = expected[i];
      expect(item.id, want.id);
      expect(item.taskCategory, want.category);
      expect(item.activityCode, want.code);
      expect(item.defaultTargetType, want.target);
      expect(item.weatherSensitive, want.weather);
      expect(zh.text(item.titleKey), want.zhTitle);
      expect(en.text(item.titleKey), want.enTitle);
      expect(zh.text(item.notesKey), want.zhNotes);
      expect(en.text(item.notesKey), want.enNotes);
    }
  });

  test('applyFarmTaskTemplate 保护地图预选分区并在跨类型切换时清空旧 target_id', () async {
    final zh = await RanchStrings.loadLocale('zh');
    const baseDraft = FarmTaskDraft(
      title: '',
      taskCategory: 'GENERAL',
      activityCode: '',
      targetType: 'FLOCK',
      targetId: 'flock-1',
      weatherSensitive: false,
      notes: '',
    );

    // 1) 地图预选分区保护：套用任何目标类型的模板都必须保留初始 ZONE 目标。
    for (final template in builtInFarmTaskTemplates) {
      final applied = applyFarmTaskTemplate(
        current: baseDraft,
        template: template,
        strings: zh,
        initialTargetType: 'ZONE',
        initialTargetId: 'zone-north',
      );
      expect(applied.targetType, 'ZONE');
      expect(applied.targetId, 'zone-north');
      expect(applied.taskCategory, template.taskCategory);
      expect(applied.activityCode, template.activityCode);
      expect(applied.weatherSensitive, template.weatherSensitive);
      expect(applied.title, zh.text(template.titleKey));
      expect(applied.notes, zh.text(template.notesKey));
    }

    // 2) 普通新建模式：同类型保留 target_id，跨类型必须清空 target_id。
    final sameType = applyFarmTaskTemplate(
      current: baseDraft,
      template: builtInFarmTaskTemplates[1], // shearing -> FLOCK
      strings: zh,
    );
    expect(sameType.targetType, 'FLOCK');
    expect(sameType.targetId, 'flock-1');
    expect(sameType.weatherSensitive, isTrue);

    final changedType = applyFarmTaskTemplate(
      current: sameType,
      template:
          builtInFarmTaskTemplates[6], // fence_water_repair -> FIXED_ASSET
      strings: zh,
    );
    expect(changedType.targetType, 'FIXED_ASSET');
    expect(changedType.targetId, isNull);
  });

  for (final locale in const [Locale('zh', 'CN'), Locale('en', 'AU')]) {
    testWidgets(
      '任务中心新建页支持全部 9 模板预填、切换 target_type 清空旧 target_id、1.3x 零溢出 (${locale.languageCode})',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final db = RanchDatabase.memory();
        addTearDown(db.close);
        await db
            .into(db.localZones)
            .insert(
              LocalZone(
                accountId: _scope.userId,
                ranchId: _scope.ranchId,
                zoneId: 'zone-1',
                name: 'North paddock',
                version: 1,
                updatedAt: DateTime.utc(2026),
              ),
            );
        await db
            .into(db.localFlocks)
            .insert(
              const LocalFlock(
                accountId: 'user-a',
                ranchId: 'ranch-a',
                flockId: 'flock-1',
                number: '01',
                name: 'Merino Ewes',
                status: 'active',
                version: 1,
              ),
            );

        final posts = <Map<String, dynamic>>[];
        final client = CloudHttpClient(
          Uri.parse('https://cloud.invalid'),
          credentials: const CloudCredential('token'),
          transport: MockClient((req) async {
            if (req.method == 'POST' && req.url.path.endsWith('/tasks')) {
              final body = jsonDecode(req.body) as Map<String, dynamic>;
              posts.add(body);
              return http.Response(
                jsonEncode({
                  ...body,
                  'id': 'task-created',
                  'ranch_id': _scope.ranchId,
                  'status': 'TODO',
                  'version': 1,
                }),
                201,
              );
            }
            return http.Response('[]', 200);
          }),
        );
        addTearDown(client.close);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ranchDatabaseProvider.overrideWithValue(db),
              cloudHttpClientProvider.overrideWithValue(client),
              activeRanchScopeProvider.overrideWithValue(_scope),
              activeRanchMembershipProvider.overrideWithValue(
                RanchMembership(
                  ranch: const {'id': 'ranch-a', 'name': 'Moxton'},
                  role: RanchRole.owner,
                  effectivePerms: defaultRanchPermissions(RanchRole.owner),
                ),
              ),
            ],
            child: MaterialApp(
              theme: moxtonTheme(),
              locale: locale,
              supportedLocales: ranchSupportedLocales,
              localizationsDelegates: ranchLocalizationsDelegates,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(1.3)),
                child: child!,
              ),
              home: const FarmTasksPage(scope: _scope),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final createBtn = find.byKey(const ValueKey('task-create-btn'));
        expect(createBtn, findsOneWidget);
        expect(
          tester.getSize(createBtn).shortestSide,
          greaterThanOrEqualTo(48),
        );
        await tester.tap(createBtn);
        await tester.pumpAndSettle();

        final strings = RanchStrings.of(
          tester.element(find.byType(FarmTaskFormSheet)),
        );
        expect(find.byKey(const ValueKey('task-template-bar')), findsOneWidget);

        // 1) 套用驱虫模板（FLOCK），并选中畜群 Merino Ewes。
        final drenchChip = find.byKey(
          const ValueKey('task-template-drenching'),
        );
        expect(tester.getSize(drenchChip).height, greaterThanOrEqualTo(48));
        await tester.tap(drenchChip);
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<TextFormField>(
                find.byKey(const ValueKey('farm-task-title-field')),
              )
              .controller
              ?.text,
          strings.text('taskTemplate_drenching_title'),
        );
        expect(
          tester
              .widget<TextFormField>(
                find.byKey(const ValueKey('farm-task-notes-field')),
              )
              .controller
              ?.text,
          strings.text('taskTemplate_drenching_notes'),
        );

        final targetField = find.byKey(
          const ValueKey('farm-task-target-id-field'),
        );
        await tester.ensureVisible(targetField);
        await tester.tap(targetField);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Merino Ewes').last);
        await tester.pumpAndSettle();
        expect(find.text('Merino Ewes'), findsOneWidget);

        final feeding = find.byKey(const ValueKey('task-template-feeding'));
        await tester.ensureVisible(feeding);
        await tester.tap(feeding);
        await tester.pumpAndSettle();
        expect(find.text('Merino Ewes'), findsOneWidget);
        expect(
          find.text(strings.text('taskTemplate_feeding_notes')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        // 2) 切换到施肥/喷药模板（ZONE, weather_sensitive: true），旧 flock-1 必须被清空。
        final sprayChip = find.byKey(
          const ValueKey('task-template-spray_fertilise'),
        );
        await tester.ensureVisible(sprayChip);
        await tester.tap(sprayChip);
        await tester.pumpAndSettle();

        expect(find.text('Merino Ewes'), findsNothing);
        expect(
          tester
              .widget<SwitchListTile>(
                find.byKey(const ValueKey('farm-task-weather-switch')),
              )
              .value,
          isTrue,
        );

        // 未选新分区时直接提交应拦截，防止跨类型脏 ID 或空目标提交。
        final submitBtn = find.byKey(const ValueKey('farm-task-submit-btn'));
        await tester.tap(submitBtn);
        await tester.pumpAndSettle();
        expect(posts, isEmpty);
        expect(find.text(strings.text('taskTargetRequired')), findsOneWidget);

        // 选中 North paddock 后成功提交，校验服务端契约字段完整。
        await tester.ensureVisible(targetField);
        await tester.tap(targetField);
        await tester.pumpAndSettle();
        await tester.tap(find.text('North paddock').last);
        await tester.pumpAndSettle();

        await tester.tap(submitBtn);
        await tester.pumpAndSettle();

        expect(posts, hasLength(1));
        expect(
          posts.single['title'],
          strings.text('taskTemplate_spray_fertilise_title'),
        );
        expect(posts.single['task_category'], 'PADDOCK');
        expect(posts.single['activity_code'], 'SPRAY_FERTILISE');
        expect(posts.single['target_type'], 'ZONE');
        expect(posts.single['target_id'], 'zone-1');
        expect(posts.single['weather_sensitive'], isTrue);
        expect(
          posts.single['notes'],
          strings.text('taskTemplate_spray_fertilise_notes'),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('编辑模式不显示任务模板栏，并提交 PATCH 更新', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final db = RanchDatabase.memory();
    addTearDown(db.close);
    const existing = {
      'id': 'task-1',
      'ranch_id': 'ranch-a',
      'status': 'TODO',
      'version': 3,
      'title': 'Check south gate',
      'task_category': 'MAINTENANCE',
      'activity_code': 'FENCE_WATER_REPAIR',
      'target_type': 'NONE',
      'weather_sensitive': false,
      'notes': 'Bring wire tensioner',
    };
    await db.saveTasks(_scope, [existing]);

    final patches = <Map<String, dynamic>>[];
    final client = CloudHttpClient(
      Uri.parse('https://cloud.invalid'),
      credentials: const CloudCredential('token'),
      transport: MockClient((req) async {
        if (req.method == 'PATCH' && req.url.path.endsWith('/tasks/task-1')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          patches.add(body);
          return http.Response(
            jsonEncode({...existing, ...body, 'version': 4}),
            200,
          );
        }
        return http.Response(jsonEncode([existing]), 200);
      }),
    );
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ranchDatabaseProvider.overrideWithValue(db),
          cloudHttpClientProvider.overrideWithValue(client),
          activeRanchScopeProvider.overrideWithValue(_scope),
          activeRanchMembershipProvider.overrideWithValue(
            RanchMembership(
              ranch: const {'id': 'ranch-a', 'name': 'Moxton'},
              role: RanchRole.admin,
              effectivePerms: defaultRanchPermissions(RanchRole.admin),
            ),
          ),
        ],
        child: MaterialApp(
          theme: moxtonTheme(),
          locale: const Locale('zh', 'CN'),
          supportedLocales: ranchSupportedLocales,
          localizationsDelegates: ranchLocalizationsDelegates,
          home: const FarmTasksPage(scope: _scope),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 点击任务卡片进入详情 -> 点击编辑任务。
    await tester.tap(find.text('Check south gate'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('task-edit-btn')));
    await tester.pumpAndSettle();

    // 编辑模式禁止显示模板胶囊栏。
    expect(find.byKey(const ValueKey('task-template-bar')), findsNothing);
    expect(find.byKey(const ValueKey('task-template-drenching')), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey('farm-task-title-field')),
      'Repair south gate latch',
    );
    await tester.tap(find.byKey(const ValueKey('farm-task-submit-btn')));
    await tester.pumpAndSettle();

    expect(patches, hasLength(1));
    expect(patches.single['version'], 3);
    expect(patches.single['title'], 'Repair south gate latch');
    expect(tester.takeException(), isNull);
  });

  testWidgets('地图选中分区新建任务套用非 ZONE 模板时保留初始分区不被覆盖', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final db = RanchDatabase.memory();
    addTearDown(db.close);
    await db
        .into(db.localZones)
        .insert(
          LocalZone(
            accountId: _scope.userId,
            ranchId: _scope.ranchId,
            zoneId: 'zone-a',
            name: 'North paddock',
            boundaryGeoJson: jsonEncode(
              ZoneGeometry.polygon([
                const ZoneVertex(150, -30),
                const ZoneVertex(150.02, -30),
                const ZoneVertex(150.02, -30.02),
                const ZoneVertex(150, -30.02),
              ]),
            ),
            version: 1,
            updatedAt: DateTime.utc(2026),
          ),
        );

    final posts = <Map<String, dynamic>>[];
    final client = CloudHttpClient(
      Uri.parse('https://cloud.invalid'),
      credentials: const CloudCredential('token'),
      transport: MockClient((req) async {
        if (req.method == 'POST' && req.url.path.endsWith('/tasks')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          posts.add(body);
          return http.Response(
            jsonEncode({
              ...body,
              'id': 'map-task-1',
              'ranch_id': _scope.ranchId,
              'status': 'TODO',
              'version': 1,
            }),
            201,
          );
        }
        return http.Response('[]', 200);
      }),
    );
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ranchDatabaseProvider.overrideWithValue(db),
          cloudHttpClientProvider.overrideWithValue(client),
          ranchZoneRepositoryProvider.overrideWithValue(
            _StaticZonesRepository(db, client),
          ),
          ranchInternetProvider.overrideWith((_) => Stream.value(true)),
          ranchMapsConfiguredProvider.overrideWith((_) async => false),
          ranchZoneMapRefreshProvider.overrideWith(
            (_, _) => const Stream<int>.empty(),
          ),
          ranchAuthSessionProvider.overrideWith(
            (_) => RanchAuthSession(
              userId: _scope.userId,
              accessToken: 'token',
              expiresAt: DateTime.utc(2100),
            ),
          ),
          activeRanchIdProvider.overrideWith((_) => _scope.ranchId),
          ranchMembershipsProvider.overrideWith(
            (_) => [
              RanchMembership(
                ranch: const {'id': 'ranch-a', 'name': 'Moxton'},
                role: RanchRole.owner,
                effectivePerms: defaultRanchPermissions(RanchRole.owner),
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
            ).copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: const RanchMapWorkspacePage(
            scope: _scope,
            selectedZoneId: 'zone-a',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('map-zone-create-task')));
    await tester.pumpAndSettle();

    // 套用默认目标为 FLOCK 的「剪毛入棚准备」模板，验证标题/分类/天气敏感生效且目标仍为 ZONE:zone-a。
    final shearingChip = find.byKey(const ValueKey('task-template-shearing'));
    await tester.ensureVisible(shearingChip);
    await tester.tap(shearingChip);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('map-zone-task-submit')));
    await tester.pumpAndSettle();

    expect(posts, hasLength(1));
    expect(posts.single['title'], '剪毛入棚准备');
    expect(posts.single['task_category'], 'LIVESTOCK');
    expect(posts.single['activity_code'], 'SHEARING');
    expect(posts.single['weather_sensitive'], isTrue);
    expect(posts.single['notes'], '确认无雨窗口，提前入棚防潮并清点入棚头数');
    expect(posts.single['target_type'], 'ZONE');
    expect(posts.single['target_id'], 'zone-a');
    expect(tester.takeException(), isNull);
  });

  testWidgets('无任务管理权限的角色隐藏任务中心与作业页新建按钮', (tester) async {
    final db = RanchDatabase.memory();
    addTearDown(db.close);
    final client = CloudHttpClient(
      Uri.parse('https://cloud.invalid'),
      credentials: const CloudCredential('token'),
      transport: MockClient((_) async => http.Response('[]', 200)),
    );
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ranchDatabaseProvider.overrideWithValue(db),
          cloudHttpClientProvider.overrideWithValue(client),
          activeRanchScopeProvider.overrideWithValue(_scope),
          activeRanchMembershipProvider.overrideWithValue(
            RanchMembership(
              ranch: const {'id': 'ranch-a', 'name': 'Moxton'},
              role: RanchRole.operator,
              effectivePerms: defaultRanchPermissions(RanchRole.operator),
            ),
          ),
        ],
        child: MaterialApp(
          theme: moxtonTheme(),
          locale: const Locale('zh', 'CN'),
          supportedLocales: ranchSupportedLocales,
          localizationsDelegates: ranchLocalizationsDelegates,
          home: const RanchOperationsPage(scope: _scope),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('task-create-btn')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
