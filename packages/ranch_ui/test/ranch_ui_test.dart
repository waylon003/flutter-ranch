import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_ui/ranch_ui.dart';

void main() {
  testWidgets('offline retains cached content and offers a 48 px retry', (
    tester,
  ) async {
    var retries = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: moxtonTheme(),
        home: Scaffold(
          body: RanchStateView(
            state: RanchViewState.offline,
            title: '离线',
            content: const Text('本机报告'),
            actionLabel: '重试',
            onAction: () => retries++,
          ),
        ),
      ),
    );
    expect(find.text('离线'), findsOneWidget);
    expect(find.text('本机报告'), findsOneWidget);
    final action = find.widgetWithText(TextButton, '重试');
    expect(tester.getSize(action).height, greaterThanOrEqualTo(48));
    await tester.tap(action);
    expect(retries, 1);
  });

  testWidgets('empty states support page and section levels', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              RanchEmptyState(title: '没有检测', level: RanchEmptyLevel.page),
              RanchEmptyState(title: '没有匹配结果', level: RanchEmptyLevel.section),
            ],
          ),
        ),
      ),
    );
    expect(find.text('没有检测'), findsOneWidget);
    expect(find.text('没有匹配结果'), findsOneWidget);
  });
}
