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
  const scope = RanchScope(userId: 'user-assets', ranchId: 'ranch-assets');

  late RanchDatabase db;

  setUp(() => db = RanchDatabase.memory());
  tearDown(() async => db.close());

  Widget buildPage({
    required CloudHttpClient client,
    Locale locale = const Locale('zh', 'CN'),
    Widget? home,
  }) => ProviderScope(
    overrides: [
      ranchDatabaseProvider.overrideWithValue(db),
      cloudHttpClientProvider.overrideWithValue(client),
      activeRanchScopeProvider.overrideWithValue(scope),
      activeRanchMembershipProvider.overrideWithValue(
        const RanchMembership(
          ranch: {'id': 'ranch-assets', 'name': 'Glenwood'},
          role: RanchRole.owner,
          effectivePerms: {
            'asset': {'level': 'admin'},
            'finance': {'level': 'admin', 'sensitive': true},
            'task': {'level': 'admin', 'scope': 'all'},
          },
        ),
      ),
    ],
    child: MaterialApp(
      theme: moxtonTheme(),
      locale: locale,
      supportedLocales: ranchSupportedLocales,
      localizationsDelegates: ranchLocalizationsDelegates,
      home: home ?? const FixedAssetsPage(scope: scope),
    ),
  );

  testWidgets('固定资产页修复资产数、子类型与计量方式文案，删除走深色底抽屉，施用入口位于畜群次级按钮', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var deleteCalls = 0;
    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('token'),
      transport: MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'DELETE' && path.contains('/fixed-assets/a1')) {
          deleteCalls++;
          return http.Response('{}', 200);
        }
        if (path.endsWith('/fixed-assets')) {
          return http.Response(
            jsonEncode([
              {
                'id': 'a1',
                'name': 'North Shed',
                'asset_group': 'BUILDING',
                'identifier': 'SHED-01',
                'status': 'ACTIVE',
                'meter_type': 'NONE',
                'version': 1,
              },
            ]),
            200,
          );
        }
        if (path.endsWith('/flocks')) {
          return http.Response(
            jsonEncode([
              {
                'id': 'f1',
                'name': 'Merino Ewes',
                'number': 'FLK-1',
                'species': 'SHEEP',
                'quantity': 120,
              },
            ]),
            200,
          );
        }
        if (path.endsWith('/zones')) {
          return http.Response(
            jsonEncode([
              {'id': 'z1', 'name': 'North Paddock'},
            ]),
            200,
          );
        }
        return http.Response('[]', 200);
      }),
    );
    addTearDown(client.close);

    await tester.pumpWidget(buildPage(client: client));
    await tester.pumpAndSettle();

    // 1. 副标题展示准确的资产数量文案，而非误用的现场照片文案。
    expect(find.text('共 1 项资产'), findsOneWidget);
    expect(find.textContaining('现场照片'), findsNothing);

    // 2. 固定资产分段内仅 1 个高亮 FilledButton（新增固定资产），施用按钮不在资产页打架。
    expect(find.byType(FilledButton), findsOneWidget);
    expect(find.text('记录施用'), findsNothing);

    // 3. 打开新建资产抽屉：子类型标签为「子类型 / 型号」，计量方式无裸英文枚举。
    await tester.tap(find.text('新增固定资产'));
    await tester.pumpAndSettle();
    expect(find.text('子类型 / 型号'), findsOneWidget);
    expect(find.text('计量方式'), findsOneWidget);
    expect(find.text('NONE'), findsNothing);
    expect(find.text('无'), findsOneWidget);

    await tester.ensureVisible(find.text('计量方式'));
    await tester.tap(find.text('计量方式'));
    await tester.pumpAndSettle();
    expect(find.text('公里 (km)'), findsOneWidget);
    expect(find.text('小时 (h)'), findsOneWidget);
    expect(find.text('KM'), findsNothing);
    expect(find.text('HOURS'), findsNothing);
    await tester.tap(find.text('公里 (km)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    // 4. 删除资产走深色底部抽屉（MoxtonSheetStackSurface），不用原生 AlertDialog。
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(MoxtonSheetStackSurface), findsOneWidget);
    expect(find.text('确定删除该固定资产吗？'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(deleteCalls, 1);

    // 5. 切到畜群分段后展示次级 OutlinedButton「记录施用」。
    await tester.tap(
      find.descendant(
        of: find.byType(SegmentedButton<String>),
        matching: find.text('畜群'),
      ),
    );
    await tester.pumpAndSettle();
    final applyBtn = find.byKey(const ValueKey('inventory-apply-entry-btn'));
    expect(applyBtn, findsOneWidget);
    expect(find.text('记录施用'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('固定资产页错误态使用 RanchStateView 并支持点击重试，财务页展示口径胶囊按钮', (tester) async {
    var shouldFail = true;
    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('token'),
      transport: MockClient((request) async {
        if (shouldFail) return http.Response('{"code":"loadError"}', 500);
        if (request.url.path.endsWith('/finance/plans')) {
          return http.Response(
            jsonEncode([
              {'id': 'p1', 'name': 'FY26'},
            ]),
            200,
          );
        }
        if (request.url.path.endsWith('/operating-bva')) {
          return http.Response(
            jsonEncode({
              'budget': {'INCOME': 100},
              'actual': {'INCOME': 80},
              'months': [],
            }),
            200,
          );
        }
        return http.Response('[]', 200);
      }),
    );
    addTearDown(client.close);

    await tester.pumpWidget(buildPage(client: client));
    await tester.pumpAndSettle();
    expect(find.byType(RanchStateView), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    shouldFail = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('共 0 项资产'), findsOneWidget);

    // 财务页顶栏口径胶囊按钮：默认「全口径」，点击切为「仅现金」。
    await tester.pumpWidget(
      buildPage(
        client: client,
        home: const FinancePage(scope: scope),
      ),
    );
    await tester.pumpAndSettle();
    final pill = find.byKey(const ValueKey('finance-cash-basis-pill'));
    expect(pill, findsOneWidget);
    expect(find.text('全口径'), findsOneWidget);
    await tester.tap(pill);
    await tester.pumpAndSettle();
    expect(find.text('仅现金'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('牧场日程页去除重复 FAB、天气条与常驻滑动提示，仅保留唯一新建入口', (tester) async {
    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('token'),
      transport: MockClient((_) async => http.Response('[]', 200)),
    );
    addTearDown(client.close);

    await tester.pumpWidget(
      buildPage(
        client: client,
        home: const RanchCalendarPage(scope: scope),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.byIcon(Icons.add), findsOneWidget);
    expect(find.byType(MoxtonWeatherPillBar), findsNothing);
    expect(find.text('左右滑动切换月视图与按日卡片'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
