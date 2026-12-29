import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

void main() {
  const scope = RanchScope(userId: 'owner', ranchId: 'ranch');
  final pill = find.byKey(const ValueKey('finance-cash-basis-pill'));
  final loading = find.byKey(const ValueKey('finance-basis-loading'));
  final requests = <Uri>[];
  final reports = <Completer<http.Response>>[];

  http.Response report(int amount) => http.Response(
    jsonEncode({
      'months': [
        for (final month in ['2001-01-01', '2001-02-01'])
          {
            'month_date': month,
            'operating_net': amount,
            'budget': {},
            'actual': {},
          },
      ],
    }),
    200,
  );

  Future<void> mount(WidgetTester tester, {bool noAccounts = false}) async {
    requests.clear();
    reports.clear();
    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('access'),
      transport: MockClient((request) async {
        final url = request.url;
        requests.add(url);
        if (url.path.endsWith('/finance/plans')) {
          return http.Response('[{"id":"p","name":"Annual"}]', 200);
        }
        if (url.path.endsWith('/finance/accounts') && !noAccounts) {
          return http.Response(
            '[{"id":"fuel","name":"Fuel","section":"DIRECT_COST"}]',
            200,
          );
        }
        if (url.path.endsWith('/operating-bva')) {
          if (reports.isEmpty) return report(100);
          return reports.removeAt(0).future;
        }
        return http.Response('[]', 200);
      }),
    );
    addTearDown(client.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          cloudHttpClientProvider.overrideWithValue(client),
          activeRanchMembershipProvider.overrideWithValue(
            const RanchMembership(
              ranch: {'id': 'ranch'},
              role: RanchRole.owner,
              effectivePerms: {
                'finance': {'level': 'admin', 'sensitive': true},
              },
            ),
          ),
        ],
        child: MaterialApp(
          theme: moxtonTheme(),
          locale: const Locale('zh', 'CN'),
          supportedLocales: ranchSupportedLocales,
          localizationsDelegates: ranchLocalizationsDelegates,
          home: const FinancePage(scope: scope),
        ),
      ),
    );
    await tester.pumpAndSettle();
    requests.clear();
  }

  testWidgets('口径切换只请求报表，等待时保留原报表，双向切换保留月份并提示', (tester) async {
    await mount(tester);
    await tester.tap(find.byTooltip('上一个月'));
    await tester.pumpAndSettle();
    expect(find.text('2001-01'), findsOneWidget);
    for (final cash in [true, false]) {
      final response = Completer<http.Response>();
      reports.add(response);
      await tester.tap(pill);
      await tester.pump();
      expect(
        requests.single.path,
        '/api/v1/ranches/ranch/finance/reports/operating-bva',
      );
      expect(requests.single.queryParameters, {
        'plan_id': 'p',
        'cash_only': '$cash',
      });
      expect(loading, findsOneWidget);
      expect(find.text('2001-01'), findsOneWidget);
      response.complete(report(cash ? 45 : 100));
      await tester.pumpAndSettle();
      expect(loading, findsNothing);
      expect(find.text('2001-01'), findsOneWidget);
      expect(find.text(cash ? '45.00' : '100.00'), findsOneWidget);
      expect(find.text(cash ? '已切换为仅现金口径' : '已切换为全部口径'), findsOneWidget);
      requests.clear();
    }
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    expect(find.text('Fuel'), findsOneWidget);
  });

  testWidgets('快速连续切换时过期响应不能覆盖最后的口径与数值', (tester) async {
    await mount(tester);
    final first = Completer<http.Response>();
    final last = Completer<http.Response>();
    reports.addAll([first, last]);
    await tester.tap(pill);
    await tester.pump();
    await tester.tap(pill);
    await tester.pump();
    expect(requests.map((url) => url.queryParameters['cash_only']), [
      'true',
      'false',
    ]);
    last.complete(report(222));
    await tester.pumpAndSettle();
    expect(loading, findsNothing);
    first.complete(report(111));
    await tester.pumpAndSettle();
    expect(find.text('222.00'), findsOneWidget);
    expect(find.text('111.00'), findsNothing);
    expect(find.text('全部口径'), findsOneWidget);
    expect(find.text('已切换为仅现金口径'), findsNothing);
  });

  testWidgets('切换失败保持原口径和数据，允许再次尝试', (tester) async {
    await mount(tester);
    reports.add(
      Completer<http.Response>()
        ..complete(http.Response('{"code":"loadError"}', 500)),
    );
    await tester.tap(pill);
    await tester.pumpAndSettle();
    expect(find.text('全部口径'), findsOneWidget);
    expect(find.text('100.00'), findsOneWidget);
    expect(loading, findsNothing);
    expect(find.text('口径切换失败，请重试'), findsOneWidget);
    await tester.tap(pill);
    await tester.pumpAndSettle();
    expect(find.text('现金口径'), findsOneWidget);
  });

  testWidgets('缺少科目时记账按钮提示配置，不进入空表单', (tester) async {
    await mount(tester, noAccounts: true);
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    expect(find.text('请先在管理端配置财务科目'), findsOneWidget);
    expect(find.byIcon(MoxtonToastType.warning.icon), findsOneWidget);
    expect(find.byType(FinanceQuickEntryPage), findsNothing);
    expect(requests, isEmpty);
  });
}
