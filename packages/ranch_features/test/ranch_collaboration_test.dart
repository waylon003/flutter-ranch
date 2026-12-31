import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_features/src/member_permissions.dart';
import 'package:ranch_ui/ranch_ui.dart';

const scope = RanchScope(userId: 'user', ranchId: 'ranch');
const custom = {
  'id': 'template',
  'ranch_id': 'ranch',
  'name': 'Winter',
  'title': 'Feed hay',
  'task_category': 'LIVESTOCK',
  'activity_code': null,
  'default_target_type': 'FLOCK',
  'default_qty_unit': 'kg',
  'weather_sensitive': true,
  'notes': 'Check stock',
};
const summary = {'zones': [], 'devices': [], 'recent_transfers': []};
const zone = {
  'id': 'north',
  'name': 'North',
  'version': 1,
  'boundary_geojson': null,
  'land_use': 'CROP',
  'enterprise_id': null,
  'ranch_id': 'ranch',
  'updated_at': '2026-12-31T05:00:00.123456+00:00',
};
http.Response ok(Object value, [int code = 200]) => http.Response(
  jsonEncode(value),
  code,
  headers: {'content-type': 'application/json'},
);

Map<String, dynamic> member(String id, RanchRole role, {int? days}) => {
  'id': id,
  'role': role.name,
  'user_id': days == null ? id : null,
  'display_name': days == null ? id : '',
  'identifier_hint': 'ab***@example.org',
  'status': days == null ? 'active' : 'invited',
  'invitation_expires_at': days == null
      ? null
      : DateTime.now().add(Duration(days: days)).toUtc().toIso8601String(),
  'invitation_code': days == null ? null : '0123ABCD',
  'effective_perms': defaultRanchPermissions(role),
};

void main() {
  late RanchDatabase db;
  late StreamController<bool> internet;
  late List<http.Request> calls;
  late http.Response Function(http.Request) respond;
  late CloudHttpClient client;
  setUp(() {
    db = RanchDatabase.memory(closeStreamsSynchronously: true);
    internet = StreamController<bool>.broadcast(sync: true);
    calls = [];
    respond = (r) => ok([]);
    client = CloudHttpClient(
      Uri.parse('https://example.invalid'),
      credentials: const CloudCredential('qa'),
      transport: MockClient((r) async {
        calls.add(r);
        return respond(r);
      }),
    );
  });
  tearDown(() async {
    client.close();
    unawaited(internet.close());
    await db.close();
  });
  Future<ProviderContainer> mount(
    WidgetTester t,
    Widget child, {
    bool online = true,
    RanchRole role = RanchRole.owner,
    Future<void>? startup,
    Stream<int>? ticks,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 820);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    final container = ProviderContainer(
      overrides: [
        ranchDatabaseProvider.overrideWithValue(db),
        cloudHttpClientProvider.overrideWithValue(client),
        ranchInternetProvider.overrideWith((_) => internet.stream),
        ranchZoneMapRefreshProvider.overrideWith(
          (_, s) => ticks ?? const Stream.empty(),
        ),
        ranchMapsConfiguredProvider.overrideWith((_) async => false),
        if (startup != null)
          ranchIdentityStartupProvider.overrideWith((_) => startup),
        ranchAuthSessionProvider.overrideWith(
          (_) => RanchAuthSession(
            userId: scope.userId,
            accessToken: 'qa',
            expiresAt: DateTime.now().add(const Duration(hours: 1)),
          ),
        ),
        activeRanchIdProvider.overrideWith((_) => scope.ranchId),
        ranchMembershipsProvider.overrideWith(
          (_) => [
            RanchMembership(
              ranch: const {'id': 'ranch', 'name': 'Farm'},
              role: role,
              effectivePerms: defaultRanchPermissions(role),
            ),
          ],
        ),
      ],
    );
    addTearDown(container.dispose);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: moxtonTheme(),
          locale: const Locale('en'),
          localizationsDelegates: ranchLocalizationsDelegates,
          supportedLocales: ranchSupportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(1.3)),
            child: child!,
          ),
          home: child,
        ),
      ),
    );
    await t.pump();
    internet.add(online);
    await t.pumpAndSettle();
    return container;
  }

  Finder key(String value) => find.byKey(ValueKey(value));
  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  testWidgets('恢复前不抢发，首页与地图合并，后台恢复清除两处错误，断网保留分区和待同步记录', (t) async {
    final startup = Completer<void>();
    final ticks = StreamController<int>();
    addTearDown(() {
      unawaited(ticks.close());
    });
    var status = 503;
    respond = (r) {
      if (r.url.path.endsWith('/zones')) return ok([zone]);
      if (r.url.path.endsWith('/map-summary')) return ok(summary, status);
      return ok([]);
    };
    await db.queueFieldMutation(
      scope,
      mutationId: 'm',
      kind: 'livestock_movement',
      targetId: 'mob',
      clientUuid: 'uuid',
      payload: {'event_type': 'TRANSFER'},
    );
    final c = await mount(
      t,
      const Scaffold(
        body: Stack(
          children: [
            RanchMapWorkspacePage(scope: scope),
            RanchMapCard(scope: scope, zones: []),
          ],
        ),
      ),
      startup: startup.future,
      ticks: ticks.stream,
    );
    expect(calls.where((r) => r.url.path.contains('/zones')), isEmpty);
    startup.complete();
    await t.pump();
    await t.pumpAndSettle();
    expect(calls.where((r) => r.url.path.endsWith('/zones')), hasLength(1));
    expect(
      calls.where((r) => r.url.path.endsWith('/map-summary')),
      hasLength(1),
    );
    expect(find.text('Map service error. Retry later'), findsNWidgets(2));
    status = 200;
    ticks.add(1);
    await t.pumpAndSettle();
    expect(find.text('Map service error. Retry later'), findsNothing);
    expect(c.read(ranchHomeZoneRefreshProvider(scope)).hasError, isFalse);
    internet.add(false);
    await t.pumpAndSettle();
    expect((await db.select(db.localZones).get()).single.name, 'North');
    expect(
      (await db.select(db.offlineFieldQueue).get()).single.status,
      'pending',
    );
    internet.add(true);
    await t.pumpAndSettle();
    expect(
      calls.where((r) => r.url.path.endsWith('/map-summary')),
      hasLength(3),
    );
    status = 401;
    await c.read(ranchZoneListRefreshProvider(scope))();
    await t.pumpAndSettle();
    expect(find.text('Session expired'), findsNWidgets(2));
    expect(key('map-login'), findsNWidgets(2));
    expect((await db.pendingFieldMutations(scope)).single.mutationId, 'm');
    expect((await db.select(db.localZones).get()).single.name, 'North');
    status = 200;
    await c.read(ranchZoneListRefreshProvider(scope))();
    await t.pumpAndSettle();
    expect(find.text('Session expired'), findsNothing);
    expect(key('map-login'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
  test('并发只请求一次，解析、存储与 HTTP 失败分别报告', () async {
    final repo = RanchZoneRepository(
      database: db,
      client: client,
      canManage: (_) => true,
    );
    respond = (r) => r.url.path.endsWith('/zones') ? ok([zone]) : ok(summary);
    await Future.wait([repo.refreshAll(scope), repo.refreshAll(scope)]);
    expect(calls, hasLength(2));
    for (final item in {
      401: ZoneRefreshIssue.unauthorized,
      403: ZoneRefreshIssue.forbidden,
      502: ZoneRefreshIssue.server,
      200: ZoneRefreshIssue.parse,
    }.entries) {
      respond = (_) => ok({}, item.key);
      await expectLater(repo.refreshAll(scope), throwsA(item.value));
    }
    respond = (_) => throw http.ClientException('offline');
    await expectLater(
      repo.refreshAll(scope),
      throwsA(ZoneRefreshIssue.network),
    );
    expect((await db.select(db.localZones).get()).single.zoneId, 'north');
    await db.customStatement('DROP TABLE local_zones');
    await expectLater(
      repo.refreshAll(scope),
      throwsA(ZoneRefreshIssue.storage),
    );
  });
  test('模块授权上限、相对预设差量和敏感项联动', () {
    final viewer = defaultRanchPermissions(RanchRole.viewer);
    final owner = defaultRanchPermissions(RanchRole.owner);
    expect(
      permissionOverrides(RanchRole.viewer, boundedPermissions(viewer, owner)),
      isNull,
    );
    final limit = defaultRanchPermissions(RanchRole.operator);
    expect(
      permissionOverrides(RanchRole.viewer, boundedPermissions(viewer, limit)),
      {
        'task': {'level': 'read', 'scope': 'assigned_only'},
      },
    );
    expect(boundedPermissions(owner, limit), limit);
    expect(
      boundedPermissions({
        ...viewer,
        'finance': {'level': 'none', 'sensitive': true},
      }, owner)['finance']['sensitive'],
      isFalse,
    );
    expect(availableMemberLevels(limit, 'finance'), ['none']);
  });
  testWidgets('管理员显示权限上限，复制仅限未过期邀请，重邀先删再发，离线禁写', (t) async {
    final actor = member('user', RanchRole.admin);
    final rows = [
      actor,
      member('pending', RanchRole.viewer, days: 1),
      member('expired', RanchRole.viewer, days: -1),
    ];
    respond = (r) => switch (r.method) {
      'GET' => ok(rows),
      'DELETE' => http.Response('', 204),
      'POST' => ok(member('new', RanchRole.viewer, days: 7), 201),
      _ => ok({}),
    };
    String? copied;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await mount(t, const RanchMembersPage(scope: scope), role: RanchRole.admin);
    expect(find.text('0123ABCD'), findsOneWidget);
    expect(key('member-edit-user'), findsNothing);
    await tap(t, find.byIcon(Icons.copy_outlined));
    expect(copied, '0123ABCD');
    expect(find.text('Invitation code copied'), findsOneWidget);
    await t.pump(const Duration(seconds: 4));
    await tap(t, key('member-edit-expired'));
    expect(t.widget<MoxtonSelectField<RanchRole>>(key('member-role')).items, [
      RanchRole.operator,
      RanchRole.viewer,
    ]);
    await t.enterText(key('member-email'), 'new@example.org');
    await t.pumpAndSettle();
    await tap(t, key('member-submit'));
    expect(calls.map((r) => r.method), ['GET', 'DELETE', 'POST']);
    expect(calls[1].url.path, endsWith('/members/expired'));
    expect(jsonDecode(calls.last.body), {
      'identifier': {'kind': 'email', 'value': 'new@example.org'},
      'role': 'viewer',
      'module_perms': null,
    });
    expect(find.text('Invitation sent'), findsOneWidget);
    await tap(t, find.byIcon(Icons.copy_outlined).last);
    Navigator.of(t.element(find.text('Invitation sent'))).pop();
    await t.pumpAndSettle();
    internet.add(false);
    await t.pumpAndSettle();
    expect(t.widget<FilledButton>(key('member-invite')).onPressed, isNull);
    expect(t.widget<TextButton>(key('member-edit-pending')).onPressed, isNull);
    expect(
      t.widget<TextButton>(key('member-remove-pending')).onPressed,
      isNull,
    );
    await t.pumpWidget(const SizedBox());
  });
  for (final role in [RanchRole.viewer, RanchRole.operator]) {
    testWidgets('$role 无成员写入口', (t) async {
      await mount(t, const RanchMembersPage(scope: scope), role: role);
      expect(key('member-invite'), findsNothing);
      expect(calls, isEmpty);
    });
  }

  testWidgets('自定义模板优先、保留分区并带出单位，保存不带目标 ID，断网仍可套用', (t) async {
    respond = (r) {
      if (r.method == 'POST') {
        return ok({
          ...custom,
          ...jsonDecode(r.body) as Map,
          'id': 'second',
        }, 201);
      }
      return ok([custom]);
    };
    const form = Scaffold(
      body: SingleChildScrollView(
        child: FarmTaskFormSheet(
          scope: scope,
          initialTargetType: 'ZONE',
          initialTargetId: 'north',
          initialTargetLabel: 'North',
        ),
      ),
    );
    await mount(t, form);
    final chip = key('task-template-custom-template');
    expect(
      t.getTopLeft(chip).dy,
      lessThan(t.getTopLeft(key('task-template-drenching')).dy),
    );
    await tap(t, chip);
    expect(find.text('North'), findsOneWidget);
    expect(find.text('kg'), findsOneWidget);
    await tap(t, key('task-template-save'));
    await t.enterText(find.byType(TextFormField).last, 'Bales');
    await tap(t, find.widgetWithText(FilledButton, 'Save').last);
    final saved = jsonDecode(calls.last.body);
    expect(saved['default_target_type'], 'ZONE');
    expect(saved['default_qty_unit'], 'kg');
    expect(saved.containsKey('target_id'), isFalse);
    expect(
      (await db.readCloudCache(scope, 'task-templates') as List).first['name'],
      'Bales',
    );
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await mount(t, form, online: false);
    await tap(t, chip);
    expect(find.text('Feed hay'), findsOneWidget);
    expect(t.widget<TextButton>(key('task-template-save')).onPressed, isNull);
    expect(t.widget<TextButton>(key('task-template-manage')).onPressed, isNull);
    expect(calls.where((r) => r.method == 'GET'), hasLength(1));
  });

  test('切换类型清理目标，模板无单位时保留原单位，拒绝跨牧场缓存', () {
    const current = FarmTaskDraft(
      title: '',
      taskCategory: 'GENERAL',
      activityCode: '',
      targetType: 'ZONE',
      targetId: 'north',
      weatherSensitive: false,
      notes: '',
      qtyUnit: 'm',
    );
    final task = RanchTaskTemplate.fromJson(scope, custom);
    final applied = applyTaskDraft(current: current, template: task.draft);
    expect(applied.targetId, isNull);
    expect(applied.qtyUnit, 'kg');
    expect(
      applyTaskDraft(
        current: current,
        template: RanchTaskTemplate.fromJson(scope, {
          ...custom,
          'default_qty_unit': null,
        }).draft,
      ).qtyUnit,
      'm',
    );
    expect(
      () => RanchTaskTemplate.fromJson(scope, {...custom, 'ranch_id': 'other'}),
      throwsFormatException,
    );
  });

  testWidgets('模板编辑及时写缓存，删除须先确认，读者无管理按钮', (t) async {
    respond = (r) => switch (r.method) {
      'PATCH' => ok({...custom, ...jsonDecode(r.body) as Map}),
      'DELETE' => http.Response('', 204),
      _ => ok([custom]),
    };
    const page = Scaffold(
      body: SingleChildScrollView(
        child: RanchTemplateList(scope: scope, manage: true),
      ),
    );
    await mount(t, page);
    await tap(t, find.text('Edit'));
    await t.enterText(find.byType(TextFormField).first, 'Spring');
    await t.pumpAndSettle();
    await tap(t, find.widgetWithText(FilledButton, 'Save'));
    expect(calls.last.method, 'PATCH');
    expect(calls.last.url.path, endsWith('/task-templates/template'));
    expect(jsonDecode(calls.last.body)['name'], 'Spring');
    expect(find.text('Spring'), findsOneWidget);
    await tap(t, find.text('Delete'));
    expect(calls.last.method, 'PATCH');
    await tap(t, find.widgetWithText(MoxtonButton, 'Delete'));
    expect(calls.last.method, 'DELETE');
    expect(await db.readCloudCache(scope, 'task-templates'), isEmpty);
    await t.pumpWidget(const SizedBox());
    await mount(t, page, role: RanchRole.viewer);
    expect(find.text('Winter'), findsOneWidget);
    expect(find.text('Edit'), findsNothing);
    expect(find.text('Delete'), findsNothing);
  });

  testWidgets('牧场主修改单模块只提交差量，移除成员须确认', (t) async {
    final target = member('guest', RanchRole.viewer);
    respond = (r) => switch (r.method) {
      'GET' => ok([member('user', RanchRole.owner), target]),
      'PATCH' => ok({
        ...target,
        'effective_perms': {
          ...defaultRanchPermissions(RanchRole.viewer),
          'iot': {'level': 'operate'},
        },
      }),
      'DELETE' => http.Response('', 204),
      _ => ok({}),
    };
    await mount(t, const RanchMembersPage(scope: scope));
    await tap(t, key('member-edit-guest'));
    expect(t.widget<MoxtonSelectField<RanchRole>>(key('member-role')).items, [
      RanchRole.admin,
      RanchRole.operator,
      RanchRole.viewer,
    ]);
    expect(t.widget<FilledButton>(key('member-submit')).onPressed, isNull);
    t.widget<MoxtonSelectField<String>>(key('member-iot')).onChanged!(
      'operate',
    );
    await t.pumpAndSettle();
    await tap(t, key('member-submit'));
    expect(calls.last.method, 'PATCH');
    expect(jsonDecode(calls.last.body), {
      'role': 'viewer',
      'module_perms': {
        'iot': {'level': 'operate'},
      },
    });
    await tap(t, key('member-remove-guest'));
    expect(calls.last.method, 'PATCH');
    await tap(t, find.widgetWithText(MoxtonButton, 'Remove member'));
    expect(calls.last.method, 'DELETE');
    expect(key('member-edit-guest'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  test('损坏的土地用途缓存可以从服务端完整分区重建', () async {
    await db.putCloudCache(scope, 'zone-land-use', {'north': null});
    final repo = RanchZoneRepository(
      database: db,
      client: client,
      canManage: (_) => true,
    );
    respond = (r) => r.url.path.endsWith('/zones') ? ok([zone]) : ok(summary);
    await repo.refreshAll(scope);
    expect((await repo.readCachedMapContext(scope)).zoneLandUses, {
      'north': 'CROP',
    });
  });
}
