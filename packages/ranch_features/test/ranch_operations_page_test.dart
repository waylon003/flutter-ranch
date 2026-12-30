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
  const scope = RanchScope(userId: 'user-1', ranchId: 'ranch-1');

  late RanchDatabase db;
  late CloudHttpClient client;

  setUp(() {
    db = RanchDatabase.memory();
    client = CloudHttpClient(
      Uri.parse('https://api.moxton.invalid'),
      credentials: const CloudCredential('token'),
      transport: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/weather') ||
            path.endsWith('/livestock-indicators')) {
          return http.Response('{"available":false}', 200);
        }
        return http.Response('[]', 200);
      }),
    );
  });

  tearDown(() async {
    client.close();
    await db.close();
  });

  Widget buildApp({
    required RanchMembership membership,
    required Widget home,
    Locale locale = const Locale('zh', 'CN'),
    double textScale = 1.0,
  }) => ProviderScope(
    overrides: [
      ranchDatabaseProvider.overrideWithValue(db),
      cloudHttpClientProvider.overrideWithValue(client),
      ranchAuthSessionProvider.overrideWith(
        (_) => RanchAuthSession(
          userId: scope.userId,
          accessToken: 'token',
          expiresAt: DateTime.utc(2100),
        ),
      ),
      activeRanchIdProvider.overrideWith((_) => scope.ranchId),
      ranchMembershipsProvider.overrideWith((_) => [membership]),
    ],
    child: MaterialApp(
      theme: moxtonTheme(),
      locale: locale,
      localizationsDelegates: ranchLocalizationsDelegates,
      supportedLocales: ranchSupportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: home,
    ),
  );

  testWidgets('有 task:read 时作业页展示顶部任务中心/牧场日程分段切换', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      buildApp(
        membership: RanchMembership(
          ranch: const {'id': 'ranch-1', 'name': 'Moxton'},
          role: RanchRole.operator,
          effectivePerms: defaultRanchPermissions(RanchRole.operator),
        ),
        home: const RanchOperationsPage(scope: scope),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('operations-segment-control')),
      findsOneWidget,
    );
    expect(find.text('任务中心'), findsOneWidget);
    expect(find.text('牧场日程'), findsOneWidget);
    expect(find.byType(FarmTasksPage), findsOneWidget);
    expect(find.byType(RanchCalendarPage), findsNothing);

    await tester.tap(find.text('牧场日程'));
    await tester.pumpAndSettle();
    expect(find.byType(RanchCalendarPage), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('无 task:read 时作业页直接展示只读牧场日程，不暴露空任务页', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      buildApp(
        membership: const RanchMembership(
          ranch: {'id': 'ranch-1', 'name': 'Moxton'},
          role: RanchRole.viewer,
          effectivePerms: {
            'iot': {'level': 'none'},
            'asset': {'level': 'none'},
            'task': {'level': 'none', 'scope': 'assigned_only'},
            'finance': {'level': 'admin', 'sensitive': true},
          },
        ),
        home: const RanchOperationsPage(scope: scope),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(RanchCalendarPage), findsOneWidget);
    expect(find.byType(FarmTasksPage), findsNothing);
    expect(
      find.byKey(const ValueKey('operations-segment-control')),
      findsNothing,
    );
    expect(find.byType(FloatingActionButton), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('资产 → 畜群页顶栏展示测毛与硬件报告快捷入口，点击直达回调且在 390dp 1.3x 零溢出', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var opened = 0;
    await tester.pumpWidget(
      buildApp(
        locale: const Locale('en', 'AU'),
        textScale: 1.3,
        membership: RanchMembership(
          ranch: const {'id': 'ranch-1', 'name': 'Moxton'},
          role: RanchRole.owner,
          effectivePerms: defaultRanchPermissions(RanchRole.owner),
        ),
        home: FixedAssetsPage(scope: scope, onOpenReports: () => opened++),
      ),
    );
    await tester.pumpAndSettle();

    // 默认固定资产标签不展示畜群专属报告入口。
    expect(
      find.byKey(const ValueKey('livestock-reports-entry-btn')),
      findsNothing,
    );

    // 切至畜群标签后顶栏立即出现测毛与硬件报告入口。
    await tester.tap(
      find.descendant(
        of: find.byType(SegmentedButton<String>),
        matching: find.text('Livestock'),
      ),
    );
    await tester.pumpAndSettle();

    final btn = find.byKey(const ValueKey('livestock-reports-entry-btn'));
    expect(btn, findsOneWidget);
    expect(find.text('Reports'), findsOneWidget);
    expect(find.byTooltip('Wool & hardware reports'), findsOneWidget);
    expect(tester.getSize(btn).height, greaterThanOrEqualTo(48));
    await tester.tap(btn);
    await tester.pumpAndSettle();
    expect(opened, 1);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
