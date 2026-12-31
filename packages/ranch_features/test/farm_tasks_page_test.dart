import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

const scope = RanchScope(userId: 'a', ranchId: 'r');
const mine = {
  'id': 't',
  'ranch_id': 'r',
  'assignee_user_id': 'a',
  'status': 'TODO',
  'version': 1,
  'title': 'Inspect the north paddock water trough and repair the inlet valve',
  'planned_date': '2026-12-23',
  'planned_qty': 2,
  'qty_unit': 'm',
};
final another = {
  ...mine,
  'id': 't2',
  'assignee_user_id': 'b',
  'title': 'Hidden task',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final font = FontLoader('TaskFont')
      ..addFont(
        File(
          '../plugin_wool_analyzer/assets/fonts/NotoSansSC-Regular.ttf',
        ).readAsBytes().then((b) => ByteData.sublistView(b)),
      );
    await font.load();
    final sdk = Platform.environment['FLUTTER_ROOT'];
    final icons = File(
      '$sdk/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
    );
    if (await icons.exists()) {
      await (FontLoader('MaterialIcons')
            ..addFont(icons.readAsBytes().then((b) => ByteData.sublistView(b))))
          .load();
    }
  });

  late RanchDatabase db;
  late GlobalKey capture;
  Future<void> mount(
    WidgetTester tester, {
    String level = 'operate',
    bool offline = false,
    bool empty = false,
    MockClient? transport,
    List<Map<String, dynamic>>? tasks,
    Future<void> Function(RanchDatabase)? seed,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    capture = GlobalKey();
    db = RanchDatabase.memory();
    final records =
        tasks ?? (empty ? <Map<String, dynamic>>[] : [mine, another]);
    if (offline) await db.saveTasks(scope, records);
    await seed?.call(db);
    final client = CloudHttpClient(
      Uri.parse('https://cloud.invalid'),
      credentials: const CloudCredential('token'),
      transport:
          transport ??
          MockClient((request) async {
            if (offline) throw http.ClientException('offline');
            return http.Response(jsonEncode(records), 200);
          }),
    );
    final container = ProviderContainer(
      overrides: [
        ranchDatabaseProvider.overrideWithValue(db),
        ranchInternetProvider.overrideWith((ref) => Stream.value(false)),
        ranchMapsConfiguredProvider.overrideWith((ref) async => false),
        ranchZoneMapRefreshProvider.overrideWith(
          (ref, scope) => const Stream<int>.empty(),
        ),
        cloudHttpClientProvider.overrideWithValue(client),
        activeRanchScopeProvider.overrideWithValue(scope),
        activeRanchMembershipProvider.overrideWithValue(
          RanchMembership(
            ranch: const {'id': 'r'},
            role: RanchRole.admin,
            effectivePerms: {
              'task': {'level': level, 'scope': 'assigned_only'},
            },
          ),
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      client.close();
      await db.close();
    });
    final theme = moxtonTheme();
    ButtonStyle labelled(ButtonStyle style) => style.copyWith(
      textStyle: WidgetStatePropertyAll(
        style.textStyle!.resolve({})!.copyWith(fontFamily: 'TaskFont'),
      ),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: RepaintBoundary(
          key: capture,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme.copyWith(
              textTheme: theme.textTheme.apply(fontFamily: 'TaskFont'),
              appBarTheme: theme.appBarTheme.copyWith(
                titleTextStyle: theme.textTheme.titleLarge!.copyWith(
                  fontFamily: 'TaskFont',
                ),
              ),
              inputDecorationTheme: theme.inputDecorationTheme.copyWith(
                labelStyle: theme.textTheme.bodyMedium!.copyWith(
                  fontFamily: 'TaskFont',
                ),
              ),
              filledButtonTheme: FilledButtonThemeData(
                style: labelled(theme.filledButtonTheme.style!),
              ),
              outlinedButtonTheme: OutlinedButtonThemeData(
                style: labelled(theme.outlinedButtonTheme.style!),
              ),
              textButtonTheme: TextButtonThemeData(
                style: labelled(theme.textButtonTheme.style!),
              ),
            ),
            supportedLocales: ranchSupportedLocales,
            localizationsDelegates: ranchLocalizationsDelegates,
            locale: const Locale('en', 'AU'),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(1.3)),
              child: child!,
            ),
            home: const FarmTasksPage(scope: scope),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> checkView(WidgetTester tester, String name) async {
    expect(tester.takeException(), isNull);
    if (!const bool.fromEnvironment('TASK_WIDGET_SHOTS')) return;
    await tester.runAsync(() async {
      final image =
          await (capture.currentContext!.findRenderObject()
                  as RenderRepaintBoundary)
              .toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final dir = Directory('../../.local/m2-task-shots')
        ..createSync(recursive: true);
      await File(
        '${dir.path}/$name.png',
      ).writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets('清单过滤他人任务，长英文与 1.3 倍字体可操作', (tester) async {
    await mount(tester);
    expect(find.text('Hidden task'), findsNothing);
    expect(find.text('Start task'), findsOneWidget);
    expect((await db.cachedTasks(scope)).single['id'], 't');
    await checkView(tester, 'list');
  });

  testWidgets('转场任务手动预填，实测差异须填写原因，切换空 AI 列表仍能手动离线完工', (tester) async {
    await mount(
      tester,
      offline: true,
      tasks: [
        {
          ...mine,
          'status': 'IN_PROGRESS',
          'target_type': 'FLOCK',
          'target_id': 'mob',
          'to_zone_id': 'south',
        },
      ],
      seed: (db) => db.putCloudCache(scope, 'zone-map-summary:r', {
        'zones': [
          for (final id in ['north', 'south'])
            {
              'id': id,
              'name': id,
              'total_head': 500,
              'total_dse': 0,
              'flocks': [
                if (id == 'north')
                  {
                    'id': 'mob',
                    'name': 'Merino',
                    'quantity': 500,
                    'in_withholding': false,
                  },
              ],
            },
        ],
        'pins': [],
        'pending_transfer_tasks': [],
        'devices': [],
        'recent_transfers': [],
      }),
    );
    expect(find.text('north → south'), findsOneWidget);
    await tester.ensureVisible(find.text('Complete task'));
    await tester.tap(find.text('Complete task'));
    await tester.pumpAndSettle();
    Finder key(String id) => find.byKey(ValueKey(id));
    bool enabled() =>
        tester.widget<FilledButton>(key('transfer-submit')).onPressed != null;
    expect(find.text('500'), findsOneWidget);
    expect(enabled(), isTrue);
    await tester.tap(key('count-ai'));
    await tester.pumpAndSettle();
    expect(enabled(), isFalse);
    await tester.tap(key('count-manual'));
    await tester.pumpAndSettle();
    await tester.enterText(key('transfer-qty'), '492');
    await tester.pumpAndSettle();
    expect(find.textContaining('-8 head'), findsOneWidget);
    expect(enabled(), isFalse);
    await tester.enterText(key('transfer-reason'), '  ');
    await tester.pump();
    expect(enabled(), isFalse);
    await tester.enterText(key('transfer-reason'), ' Recount ');
    await tester.pumpAndSettle();
    expect(enabled(), isTrue);
    await tester.ensureVisible(key('transfer-submit'));
    await tester.tap(key('transfer-submit'));
    await tester.pumpAndSettle();
    final payload =
        jsonDecode((await db.pendingFieldMutations(scope)).single.payloadJson)
            as Map;
    expect(payload['actual_qty'], 492);
    expect(payload['notes'], 'Recount');
    expect(payload.containsKey('source_ref_id'), isFalse);
  });

  testWidgets('空清单', (tester) async {
    await mount(tester, empty: true);
    expect(find.text('No open tasks'), findsOneWidget);
    await checkView(tester, 'empty');
    await tester.tap(find.text('Closed'));
    await tester.pumpAndSettle();
    expect(find.text('No closed tasks'), findsOneWidget);
  });

  testWidgets('按账号和牧场解析分区色点、天气标记与畜群名称', (tester) async {
    await mount(
      tester,
      offline: true,
      tasks: [
        {
          ...mine,
          'title': 'Seed',
          'target_type': 'ZONE',
          'target_id': 'z',
          'weather_sensitive': true,
        },
        {
          ...mine,
          'id': 't2',
          'title': 'Count',
          'target_type': 'FLOCK',
          'target_id': 'f',
        },
      ],
      seed: (db) async {
        await db
            .into(db.localZones)
            .insert(
              LocalZone(
                accountId: 'a',
                ranchId: 'r',
                zoneId: 'z',
                name: 'West hill',
                version: 1,
                updatedAt: DateTime.utc(2026),
              ),
            );
        for (final user in ['a', 'other']) {
          await db
              .into(db.localFlocks)
              .insert(
                LocalFlock(
                  accountId: user,
                  ranchId: 'r',
                  flockId: 'f',
                  number: '17',
                  name: user == 'a' ? 'Merino' : 'Other flock',
                  status: 'active',
                  version: 1,
                ),
              );
        }
      },
    );
    expect(find.text('West hill'), findsOneWidget);
    expect(
      tester.widget<MoxtonZoneBadge>(find.byType(MoxtonZoneBadge)).color,
      MoxtonColors.zonePalette.first,
    );
    expect(find.text('Weather sensitive'), findsOneWidget);
    expect(find.text('Merino'), findsOneWidget);
    expect(find.text('Other flock'), findsNothing);
    await checkView(tester, 'targets');
  });

  testWidgets('云端设备 ID 映射本机序列号，资产缓存更新后替换类型标签', (tester) async {
    await mount(
      tester,
      tasks: [
        {
          ...mine,
          'title': 'Clean',
          'target_type': 'DEVICE',
          'target_id': 'device-id',
        },
        {
          ...mine,
          'id': 't2',
          'title': 'Repair',
          'target_type': 'FIXED_ASSET',
          'target_id': 'asset-id',
        },
      ],
      seed: (db) async {
        await db.cacheDevices(scope, [
          {
            'id': 'device-id',
            'device_sn': 'SN-7',
            'product_type': 'wool_analyzer',
            'name': 'Shed scale',
            'status': 'active',
          },
        ]);
        await db.putCloudCache(
          const RanchScope(userId: 'a', ranchId: 'other'),
          'cloud:fixed-assets',
          [
            {'id': 'asset-id', 'name': 'Other pump'},
          ],
        );
      },
    );
    expect(find.text('Shed scale'), findsOneWidget);
    expect(find.text('Fixed asset'), findsOneWidget);
    expect(find.textContaining('asset-id'), findsNothing);
    expect(find.text('Other pump'), findsNothing);
    await db.putCloudCache(scope, 'cloud:fixed-assets', [
      {'id': 'asset-id', 'name': 'Wind pump'},
    ]);
    await tester.pumpAndSettle();
    expect(find.text('Wind pump'), findsOneWidget);
  });

  for (final type in ['ZONE', 'FLOCK', 'FIXED_ASSET', 'DEVICE']) {
    testWidgets('$type 任务卡片和详情离线定位同一牧场的分区', (tester) async {
      await mount(
        tester,
        level: 'read',
        offline: true,
        tasks: [
          {
            ...mine,
            'title': 'Inspect',
            'target_type': type,
            'target_id': type == 'ZONE' ? 'z' : 'target',
          },
        ],
        seed: (db) async {
          await db
              .into(db.localZones)
              .insert(
                LocalZone(
                  accountId: 'a',
                  ranchId: 'r',
                  zoneId: 'z',
                  name: 'Hill',
                  version: 1,
                  updatedAt: DateTime.utc(2026),
                ),
              );
          await db
              .into(db.localFlocks)
              .insert(
                const LocalFlock(
                  accountId: 'a',
                  ranchId: 'r',
                  flockId: 'target',
                  zoneId: 'z',
                  number: '2',
                  name: 'Ewes',
                  status: 'active',
                  version: 1,
                ),
              );
          await db.saveAssets(
            scope,
            const AssetSnapshot(
              [
                {'id': 'target', 'zone_id': 'z', 'name': 'Wind pump'},
              ],
              [],
              [],
              [],
            ),
          );
          await db.cacheDevices(scope, [
            {
              'id': 'target',
              'device_sn': 'SN',
              'zone_id': 'z',
              'name': 'Scale',
              'product_type': 'wool_analyzer',
              'status': 'active',
            },
          ]);
        },
      );
      for (final detail in [false, true]) {
        if (detail) {
          await tester.tap(find.text('Inspect'));
          await tester.pumpAndSettle();
          expect(find.text('Task details'), findsOneWidget);
        }
        final badge = find.byKey(
          ValueKey(detail ? 'task-detail-zone-t' : 'task-zone-t'),
        );
        expect(tester.getSize(badge).shortestSide, greaterThanOrEqualTo(48));
        await tester.tap(badge);
        await tester.pumpAndSettle();
        final page = tester.widget<RanchMapWorkspacePage>(
          find.byType(RanchMapWorkspacePage),
        );
        expect(page.scope, scope);
        expect(page.selectedZoneId, 'z');
        expect(find.byType(RanchOfflineOutline), findsOneWidget);
        expect(
          find.byKey(const ValueKey('map-zone-create-task')),
          findsNothing,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets('未命中缓存及无目标时不暴露目标 ID', (tester) async {
    const missing = '4c5c104a-ce97-490b-8f16-e8778de31de2';
    await mount(
      tester,
      level: 'read',
      tasks: [
        for (final type in ['ZONE', 'DEVICE', 'FLOCK', 'NONE'])
          {
            ...mine,
            'id': type,
            'title': type,
            'target_type': type,
            'target_id': missing,
          },
      ],
    );
    expect(find.text('NONE'), findsOneWidget);
    expect(find.textContaining(missing), findsNothing);
    expect(find.byType(MoxtonZoneBadge), findsNothing);
    expect(find.text('Weather sensitive'), findsNothing);
  });

  testWidgets('已结束按完成时间或计划日倒序，只展示有权限的历史与实际量费用', (tester) async {
    await mount(
      tester,
      tasks: [
        mine,
        {
          ...mine,
          'id': 'a',
          'title': 'Fence',
          'status': 'DONE',
          'planned_date': '2026-12-30',
          'completed_at': '2026-12-03T08:00:00Z',
          'actual_qty': 2.5,
          'cost_items': [
            {'id': '1'},
            {'id': '2'},
          ],
        },
        {
          ...mine,
          'id': 'b',
          'title': 'Shear',
          'status': 'CANCELLED',
          'planned_date': '2026-12-12',
        },
        {...another, 'status': 'DONE'},
      ],
    );
    expect(find.text('Start task'), findsOneWidget);
    expect(find.text('Fence'), findsNothing);
    await tester.tap(find.text('Closed'));
    await tester.pumpAndSettle();
    expect(find.text('Hidden task'), findsNothing);
    expect(find.text('Start task'), findsNothing);
    expect(find.text('Complete task'), findsNothing);
    expect(find.text('Cancelled'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Shear')).dy,
      lessThan(tester.getTopLeft(find.text('Fence')).dy),
    );
    expect(find.textContaining('Actual 2.5 m'), findsOneWidget);
    expect(find.textContaining('Cost items: 2'), findsOneWidget);
    await tester.drag(find.text('Fence'), const Offset(190, 0));
    await tester.pumpAndSettle();
    expect(find.byType(MoxtonSheetStackSurface), findsNothing);
    expect(await db.pendingFieldMutations(scope), isEmpty);
    await checkView(tester, 'closed');
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Start task'), findsOneWidget);
  });

  for (final level in ['read', 'none']) {
    testWidgets('$level 权限不能操作离线缓存', (tester) async {
      await mount(tester, level: level, offline: true);
      expect(find.text('Start task'), findsNothing);
      expect(find.text('Hidden task'), findsNothing);
      expect(
        find.text(mine['title'] as String),
        level == 'read' ? findsOneWidget : findsNothing,
      );
    });
  }

  testWidgets('离线打卡、填写实际量和外包明细，完工后显示待同步', (tester) async {
    await mount(tester, offline: true);
    expect(find.text('Hidden task'), findsNothing);
    await tester.tap(find.text('Start task'));
    await tester.pumpAndSettle();
    expect(find.text('Pending sync'), findsOneWidget);
    await checkView(tester, 'offline');
    await tester.tap(find.text('Complete task'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '2.5');
    await tester.tap(find.text('Add supply or service'));
    await tester.pumpAndSettle();
    final inputs = ['Fence repair', '2', 'h', '20.005'];
    for (var i = 0; i < inputs.length; i++) {
      final field = find.byType(TextFormField).at(i + 1);
      await tester.ensureVisible(field);
      await tester.enterText(field, inputs[i]);
    }
    await tester.pumpAndSettle();
    expect(find.text('Total 40.01'), findsOneWidget);
    final submit = find.widgetWithText(FilledButton, 'Complete task');
    await tester.ensureVisible(submit);
    await tester.pumpAndSettle();
    await checkView(tester, 'form');
    await tester.tap(submit);
    await tester.pumpAndSettle();
    final rows = await db.pendingFieldMutations(scope);
    expect(rows, hasLength(2));
    final done = rows
        .map((r) => jsonDecode(r.payloadJson))
        .singleWhere((r) => r['status'] == 'DONE');
    expect(done['actual_qty'], 2.5);
    expect(done['cost_items'].single, {
      'item_name': 'Fence repair',
      'unit': 'h',
      'quantity': 2,
      'unit_cost': 20.005,
      'total_cost': 40.01,
    });
    expect(find.text('Completed'), findsOneWidget);
    expect(find.text('Pending sync'), findsOneWidget);
    await tester.tap(find.text('Closed'));
    await tester.pumpAndSettle();
    expect(find.text('Pending sync'), findsNothing);
    expect(find.text('No closed tasks'), findsOneWidget);
    expect(find.textContaining('unsynced entries'), findsNothing);
  });

  testWidgets('Shots 1288: 任务完工弹窗内拉起单位二级选择器时底层缩退，保留输入值与校验报错可见', (tester) async {
    await mount(tester, offline: true);
    await tester.tap(find.text('Start task'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Complete task'));
    await tester.pumpAndSettle();

    // 输入非法实际量触发校验报错，确保错误提示清晰可见。
    await tester.enterText(find.byType(TextFormField).first, 'bad-qty');
    await tester.tap(find.text('Add supply or service'));
    await tester.pumpAndSettle();
    final submit = find.widgetWithText(FilledButton, 'Complete task');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(
      find.text('Check quantities, unit costs and item names.'),
      findsWidgets,
    );

    // 修正实际量并拉起二级单位选择器，验证两层 MoxtonSheetStackSurface 同时存在且底层缩退。
    await tester.ensureVisible(find.byType(TextFormField).first);
    await tester.enterText(find.byType(TextFormField).first, '3.5');
    final pickUnitBtn = find.byTooltip('Choose unit');
    expect(tester.getSize(pickUnitBtn).shortestSide, greaterThanOrEqualTo(48));
    await tester.ensureVisible(pickUnitBtn);
    await tester.tap(pickUnitBtn);
    await tester.pumpAndSettle();

    expect(find.byType(MoxtonSheetStackSurface), findsNWidgets(2));
    expect(find.text('Hours (h)'), findsOneWidget);
    await tester.tap(find.text('Hours (h)'));
    await tester.pumpAndSettle();

    // 选完单位后二级弹窗收起，底层弹窗输入值全部保留且单位填入 'h'。
    expect(find.byType(MoxtonSheetStackSurface), findsOneWidget);
    expect(find.text('3.5'), findsOneWidget);
    expect(find.text('h'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('列表请求未返回时打卡，仍立即提交新入队任务', (tester) async {
    final pendingList = Completer<http.Response>();
    final requests = <String>[];
    await mount(
      tester,
      seed: (db) => db.saveTasks(scope, [mine]),
      transport: MockClient((req) async {
        requests.add(req.method);
        if (req.method == 'GET') return pendingList.future;
        return http.Response(
          jsonEncode({
            'results': [
              {
                'index': 0,
                'id': 't',
                'task': {...mine, 'version': 2, 'status': 'IN_PROGRESS'},
              },
            ],
          }),
          200,
        );
      }),
    );
    await tester.tap(find.text('Start task'));
    await tester.pumpAndSettle();
    expect(requests, ['GET', 'POST']);
    expect((await db.fieldMutationHistory(scope)).single.status, 'synced');
    pendingList.complete(http.Response(jsonEncode([mine]), 200));
    await tester.pumpAndSettle();
    expect((await db.cachedTasks(scope)).single['status'], 'IN_PROGRESS');
  });

  testWidgets('短拖取消，右滑开始，再滑只打开填报抽屉，取消后可重新填报', (tester) async {
    await mount(tester, offline: true);
    final cardTitle = find.text(mine['title'] as String);

    // 短右拖松手取消，不产生离线队列记录。
    final shortDrag = await tester.startGesture(tester.getCenter(cardTitle));
    await shortDrag.moveBy(const Offset(36, 0));
    await tester.pump();
    await shortDrag.up();
    await tester.pumpAndSettle();
    expect(await db.pendingFieldMutations(scope), isEmpty);

    // 右滑过阈值快速开始任务，弹出顶部 Toast，且常规按钮仍保留（切换为 Complete task）。
    await tester.drag(cardTitle, const Offset(190, 0));
    await tester.pumpAndSettle();
    expect(find.text('Task started · queued for sync'), findsOneWidget);
    final completeBtn = find.widgetWithText(OutlinedButton, 'Complete task');
    expect(completeBtn, findsOneWidget);
    expect(tester.getSize(completeBtn).height, greaterThanOrEqualTo(48));

    await tester.drag(cardTitle, const Offset(190, 0));
    await tester.pumpAndSettle();
    expect(find.byType(MoxtonSheetStackSurface), findsOneWidget);
    expect(await db.pendingFieldMutations(scope), hasLength(1));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(await db.pendingFieldMutations(scope), hasLength(1));
    await tester.drag(cardTitle, const Offset(190, 0));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '4');
    await tester.tap(find.widgetWithText(FilledButton, 'Complete task'));
    await tester.pumpAndSettle();
    expect(find.text('Task completed · queued for sync'), findsOneWidget);

    final queued = await db.pendingFieldMutations(scope);
    expect(queued, hasLength(2));
    final statuses = queued
        .map((r) => jsonDecode(r.payloadJson)['status'])
        .toSet();
    expect(statuses, {'IN_PROGRESS', 'DONE'});
    expect(
      queued
          .map((r) => jsonDecode(r.payloadJson))
          .singleWhere((p) => p['status'] == 'DONE')['actual_qty'],
      4,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Shots 0381: 只读权限下禁用右滑打卡完工', (tester) async {
    await mount(tester, level: 'read', offline: true);
    final cardTitle = find.text(mine['title'] as String);
    await tester.drag(cardTitle, const Offset(200, 0));
    await tester.pumpAndSettle();
    expect(await db.pendingFieldMutations(scope), isEmpty);
    expect(tester.takeException(), isNull);
  });
}
