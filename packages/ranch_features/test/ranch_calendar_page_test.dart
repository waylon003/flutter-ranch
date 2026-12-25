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
        expect(find.byType(MoxtonCalendarDayBlock), findsOneWidget);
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
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('牧场日程新建记录在日期按钮与标题/降雨量输入框、标题与内容输入框之间保持 MoxtonSpacing.tight 间距', (
    tester,
  ) async {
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
      transport: MockClient((_) async => http.Response('[]', 200)),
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
          locale: const Locale('zh', 'CN'),
          supportedLocales: ranchSupportedLocales,
          localizationsDelegates: ranchLocalizationsDelegates,
          home: const RanchCalendarPage(scope: scope),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();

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
    await tester.tap(find.byType(MoxtonSelectField<RanchCalendarType>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('降雨').last);
    await tester.pumpAndSettle();

    final rainField = find.widgetWithText(TextField, '降雨量（毫米）');
    final rainDateBottom = tester.getBottomLeft(dateButtonWidget).dy;
    final rainTop = tester.getTopLeft(rainField).dy;
    expect(rainTop - rainDateBottom, closeTo(MoxtonSpacing.tight, 0.5));
    expect(tester.takeException(), isNull);
  });
}
