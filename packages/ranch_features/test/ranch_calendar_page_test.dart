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

void main() {
  test('formats ranch calendar dates by locale while API dates stay ISO', () {
    final date = DateTime(2026, 3, 4);
    expect(ranchCalendarDate(date, 'en'), '04/03/2026');
    expect(ranchCalendarDate(date, 'zh'), '2026-03-04');
    expect(
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
      '2026-03-04',
    );
  });

  test('filters calendar event types and retains all when unset', () {
    final events = [
      {'type': 'TASK', 'date': '2026-03-04'},
      {'type': 'RAINFALL', 'date': '2026-03-03'},
      {'type': 'NOTE', 'date': '2026-03-02'},
    ];
    expect(filterCalendarEvents(events, null), hasLength(3));
    expect(filterCalendarEvents(events, RanchCalendarType.rainfall), [
      events[1],
    ]);
  });

  test('parses calendar event envelopes and rejects malformed responses', () {
    expect(
      parseRanchCalendarResponse([
        {
          'type': 'TASK',
          'date': '2026-03-04',
          'item': {'id': 'task-1'},
        },
      ]).single['type'],
      'TASK',
    );
    expect(
      () => parseRanchCalendarResponse({'type': 'TASK'}),
      throwsFormatException,
    );
  });

  test('shows quick entry only with task or asset operate permission', () {
    RanchMembership member(Map<String, dynamic> perms) => RanchMembership(
      ranch: const {'id': 'ranch-a', 'name': 'Ranch'},
      role: RanchRole.viewer,
      effectivePerms: perms,
    );
    expect(canCreateRanchCalendarEntry(null), isFalse);
    expect(
      canCreateRanchCalendarEntry(
        member({
          'task': {'level': 'read'},
        }),
      ),
      isFalse,
    );
    expect(
      canCreateRanchCalendarEntry(
        member({
          'task': {'level': 'operate'},
        }),
      ),
      isTrue,
    );
    expect(
      canCreateRanchCalendarEntry(
        member({
          'asset': {'level': 'admin'},
        }),
      ),
      isTrue,
    );
  });

  for (final locale in const [Locale('zh', 'CN'), Locale('en', 'AU')]) {
    testWidgets(
      'Shots 0090: 聚合日程按日卡片块分组头对齐双语日期格式，支持横滑/按钮切月视图并吸附回跳 (${locale.languageCode})',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const scope = RanchScope(userId: 'user-cal', ranchId: 'ranch-cal');
        final db = RanchDatabase.memory();
        addTearDown(db.close);
        final today = DateTime.now();
        final isoDay =
            '${today.year.toString().padLeft(4, '0')}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';

        final client = CloudHttpClient(
          Uri.parse('https://api.example.test'),
          credentials: const CloudCredential('token'),
          transport: MockClient((request) async {
            return http.Response(
              jsonEncode([
                {
                  'type': 'TASK',
                  'date': isoDay,
                  'item': {'title': 'Mend north fence'},
                },
                {
                  'type': 'RAINFALL',
                  'date': isoDay,
                  'item': {'rainfall_mm': 14.5},
                },
                {
                  'type': 'LEAVE',
                  'date': isoDay,
                  'item': {'title': 'Jack annual leave'},
                },
              ]),
              200,
            );
          }),
        );
        addTearDown(client.close);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ranchDatabaseProvider.overrideWithValue(db),
              cloudHttpClientProvider.overrideWithValue(client),
              activeRanchMembershipProvider.overrideWithValue(
                const RanchMembership(
                  ranch: {'id': 'ranch-cal', 'name': 'Cal Ranch'},
                  role: RanchRole.owner,
                  effectivePerms: {
                    'task': {'level': 'operate', 'scope': 'all'},
                  },
                ),
              ),
            ],
            child: MaterialApp(
              theme: moxtonTheme(),
              locale: locale,
              supportedLocales: ranchSupportedLocales,
              localizationsDelegates: ranchLocalizationsDelegates,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  disableAnimations: locale.languageCode == 'en',
                  textScaler: const TextScaler.linear(1.3),
                ),
                child: child!,
              ),
              home: const RanchCalendarPage(scope: scope),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final strings = RanchStrings.of(
          tester.element(find.byType(RanchCalendarPage)),
        );
        final expectedDateHeader = ranchCalendarDate(
          DateTime(today.year, today.month, today.day),
          locale.languageCode,
        );
        expect(find.text(expectedDateHeader), findsOneWidget);
        final block = find.byType(MoxtonCalendarDayBlock);
        final card = find.descendant(
          of: block,
          matching: find.byType(MoxtonFlatSection),
        );
        expect(tester.getSize(card).width, tester.getSize(block).width);
        expect(
          tester.getTopLeft(find.text(expectedDateHeader)).dx,
          tester.getTopLeft(card).dx,
        );
        expect(
          tester.widget<MoxtonCalendarDayBlock>(block).accentDots,
          hasLength(3),
        );
        expect(
          find.descendant(of: block, matching: find.byType(IntrinsicHeight)),
          findsNothing,
        );
        expect(find.text('Mend north fence'), findsOneWidget);
        expect(find.text('14.5 mm'), findsOneWidget);
        expect(find.text('Jack annual leave'), findsOneWidget);

        // 切换到月视图（按钮 >= 48dp）并点击当天日期回跳时间轴。
        expect(
          tester.getSize(find.byType(MoxtonCalendarViewToggle)).height,
          greaterThanOrEqualTo(48),
        );
        await tester.tap(find.text(strings.text('calendarViewMonth')));
        await tester.pumpAndSettle();
        expect(find.byType(MoxtonMonthGridCard), findsOneWidget);

        await tester.tap(find.text('${today.day}').first);
        await tester.pumpAndSettle();
        expect(find.byType(MoxtonCalendarDayBlock), findsOneWidget);
        expect(find.text(expectedDateHeader), findsOneWidget);
        expect(
          tester.getTopLeft(find.text(expectedDateHeader)).dx,
          tester.getTopLeft(card).dx,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('牧场日程新建记录在日期按钮与标题/降雨量输入框、标题与内容输入框之间保持 MoxtonSpacing.tight 间距', (
    tester,
  ) async {
    await pumpCalendar(tester, (_) async => http.Response('[]', 200));
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();

    expect(find.text('新增牧场日志'), findsOneWidget);
    final dateBtn = find.byIcon(Icons.calendar_today);
    final dateButtonWidget = find.ancestor(
      of: dateBtn,
      matching: find.byWidgetPredicate((w) => w is OutlinedButton),
    );
    final titleField = find.widgetWithText(TextField, '标题');
    final contentField = find.widgetWithText(TextField, '详情');

    final dateBottom = tester.getBottomLeft(dateButtonWidget).dy;
    final titleTop = tester.getTopLeft(titleField).dy;
    final titleBottom = tester.getBottomLeft(titleField).dy;
    final contentTop = tester.getTopLeft(contentField).dy;

    expect(titleTop - dateBottom, closeTo(MoxtonSpacing.tight, 0.5));
    expect(contentTop - titleBottom, closeTo(MoxtonSpacing.tight, 0.5));

    // 切换到降雨类型，验证日期按钮与降雨量输入框间距同样为 MoxtonSpacing.tight。
    await tester.tap(
      find.descendant(
        of: find.byType(SegmentedButton<RanchCalendarType>),
        matching: find.text('降雨'),
      ),
    );
    await tester.pumpAndSettle();

    final rainField = find.widgetWithText(TextField, '降雨量（毫米）');
    final rainDateBottom = tester.getBottomLeft(dateButtonWidget).dy;
    final rainTop = tester.getTopLeft(rainField).dy;
    expect(rainTop - rainDateBottom, closeTo(MoxtonSpacing.tight, 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('七类异动显示中文，转场详情区分转场头数与净变化', (tester) async {
    const names = {
      'TRANSFER': '转场',
      'BIRTH': '出生',
      'PURCHASE': '购入',
      'SALE': '出售',
      'DEATH': '死亡',
      'COUNT_ADJUST': '盘点调整',
      'RECLASS': '分类调整',
    };
    await pumpCalendar(
      tester,
      (_) async => calendarResponse([
        for (final kind in names.keys)
          event('MOVEMENT', {
            'event_type': kind,
            'flock_name': '示范美利奴母羊群',
            'headcount_delta': switch (kind) {
              'TRANSFER' => 0,
              'BIRTH' => 15,
              'DEATH' => -3,
              _ => 1,
            },
            if (kind == 'TRANSFER') ...{
              'from_zone_name': '北坡草场',
              'to_zone_name': '溪谷饮水区',
              'transfer_headcount': 120,
              'notes': '关好围栏',
            },
          }),
      ]),
    );
    for (final name in names.values) {
      expect(find.text('$name · 示范美利奴母羊群'), findsOneWidget);
    }
    expect(find.textContaining('TRANSFER'), findsNothing);
    expect(find.text('+15 只'), findsOneWidget);
    expect(find.text('-3 只'), findsOneWidget);
    expect(find.text('北坡草场 → 溪谷饮水区 · 120 只'), findsOneWidget);
    await tester.tap(find.text('转场 · 示范美利奴母羊群'));
    await tester.pumpAndSettle();
    expect(find.byType(MoxtonSheetTitle), findsOneWidget);
    for (final value in ['转场', '示范美利奴母羊群', '北坡草场 → 溪谷饮水区', '120 只', '0 只']) {
      expect(find.text(value), findsOneWidget);
    }
    expect(find.text('关好围栏'), findsNWidgets(2));
    expect(find.text('编辑'), findsNothing);
  });

  testWidgets('任务显示状态和负责人，点开详情可前往任务中心', (tester) async {
    var opened = false;
    await pumpCalendar(
      tester,
      (_) async => calendarResponse([
        event('TASK', {
          'title': '修围栏',
          'status': 'IN_PROGRESS',
          'target_name': '北坡',
          'assignee_name': 'Sam',
          'weather_sensitive': true,
          'notes': '留意雷雨',
        }),
      ]),
      onOpenTasks: () => opened = true,
    );
    expect(find.widgetWithText(MoxtonStatusBadge, '进行中'), findsOneWidget);
    expect(find.text('北坡 · Sam'), findsOneWidget);
    await tester.tap(find.text('修围栏'));
    await tester.pumpAndSettle();
    for (final value in ['计划日期', '北坡', 'Sam', '天气敏感', '是', '留意雷雨']) {
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text(value),
        ),
        findsOneWidget,
      );
    }
    await tester.tap(find.text('前往任务中心'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
  });

  testWidgets('只读成员可打开降雨详情，不能修改或删除', (tester) async {
    await pumpCalendar(
      tester,
      (_) async => calendarResponse([
        event('RAINFALL', {
          'id': 'rain',
          'rainfall_mm': 0,
          'content': '未降雨',
          'created_by_name': 'Sam',
        }),
      ]),
      writable: false,
    );
    await tester.tap(find.text('0 mm'));
    await tester.pumpAndSettle();
    expect(find.text('未降雨'), findsNWidgets(2));
    expect(find.text('Sam'), findsOneWidget);
    expect(find.text('编辑'), findsNothing);
    expect(find.text('删除'), findsNothing);
    expect(find.byIcon(Icons.add), findsNothing);
  });

  for (final (status, message) in const [
    (201, '已提交并同步'),
    (403, '当前角色没有此操作权限'),
    (400, '请检查输入内容'),
  ]) {
    testWidgets('新增牧场日志按本条同步回执提示 $status', (tester) async {
      var posts = 0;
      await pumpCalendar(tester, (request) async {
        if (request.method != 'POST') return calendarResponse([]);
        posts++;
        return http.Response('{}', status);
      });
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '检查水槽');
      await tester.tap(find.widgetWithText(FilledButton, '保存'));
      await tester.pumpAndSettle();
      expect(posts, 1);
      expect(find.text(message), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.byIcon(
            status == 201
                ? MoxtonToastType.success.icon
                : MoxtonToastType.error.icon,
          ),
        ),
        findsOneWidget,
      );
    });
  }

  testWidgets('休假编辑保留关联成员，删除需二次确认，两次操作均刷新日历', (tester) async {
    final note = <String, dynamic>{
      'id': 'leave',
      'title': '轮休',
      'content': '由 Sam 代班',
      'created_by_name': 'Alex',
      'related_user_name': 'Lee',
      'related_user_id': 'lee',
    };
    final requests = <http.Request>[];
    var deleted = false;
    await pumpCalendar(tester, (req) async {
      requests.add(req);
      if (req.method == 'PATCH') {
        note.addAll(
          jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>,
        );
        return calendarResponse(note);
      }
      if (req.method == 'DELETE') {
        deleted = true;
        return http.Response('', 204);
      }
      return calendarResponse([if (!deleted) event('LEAVE', note)]);
    });
    Future<void> tap(String label) async {
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    await tap('轮休');
    expect(find.text('Alex'), findsOneWidget);
    expect(find.text('Lee'), findsNWidgets(2));
    await tap('编辑');
    expect(find.widgetWithText(TextField, '由 Sam 代班'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, '轮休'), '年假');
    await tap('保存');
    expect(requests.map((r) => r.method), ['GET', 'PATCH', 'GET']);
    expect(requests[1].url.path, '/api/v1/ranches/ranch-cal/notes/leave');
    expect(note['related_user_id'], 'lee');
    expect(note['note_type'], 'LEAVE');
    expect(note['note_date'], '2026-03-04');
    await tap('年假');
    await tap('删除');
    expect(deleted, isFalse);
    await tap('取消');
    expect(requests, hasLength(3));
    await tap('年假');
    await tap('删除');
    await tap('删除');
    expect(requests.map((r) => r.method), [
      'GET',
      'PATCH',
      'GET',
      'DELETE',
      'GET',
    ]);
    expect(requests[3].url.path, requests[1].url.path);
    expect(find.text('年假'), findsNothing);
    expect(find.text('暂无日程记录'), findsOneWidget);
  });
}

Map<String, dynamic> event(String type, Map<String, dynamic> item) => {
  'type': type,
  'date': '2026-03-04',
  'item': item,
};

http.Response calendarResponse(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Future<void> pumpCalendar(
  WidgetTester tester,
  Future<http.Response> Function(http.Request) handler, {
  bool writable = true,
  VoidCallback? onOpenTasks,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  const scope = RanchScope(userId: 'user-cal', ranchId: 'ranch-cal');
  final db = RanchDatabase.memory();
  addTearDown(db.close);
  final client = CloudHttpClient(
    Uri.parse('https://api.example.test'),
    credentials: const CloudCredential('token'),
    transport: MockClient(handler),
  );
  addTearDown(client.close);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ranchDatabaseProvider.overrideWithValue(db),
        cloudHttpClientProvider.overrideWithValue(client),
        activeRanchMembershipProvider.overrideWithValue(
          RanchMembership(
            ranch: {'id': 'ranch-cal', 'name': 'Cal Ranch'},
            role: RanchRole.owner,
            effectivePerms: {
              'task': {'level': writable ? 'operate' : 'read', 'scope': 'all'},
            },
          ),
        ),
      ],
      child: MaterialApp(
        theme: moxtonTheme(),
        locale: const Locale('zh', 'CN'),
        supportedLocales: ranchSupportedLocales,
        localizationsDelegates: ranchLocalizationsDelegates,
        home: RanchCalendarPage(scope: scope, onOpenTasks: onOpenTasks),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
