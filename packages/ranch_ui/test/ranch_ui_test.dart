import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_ui/ranch_ui.dart';

void main() {
  test('brand text colors meet AA contrast on dark cards', () {
    double contrast(Color a, Color b) {
      final values = [a.computeLuminance(), b.computeLuminance()]..sort();
      return (values.last + .05) / (values.first + .05);
    }

    for (final foreground in [
      MoxtonColors.textPrimary,
      MoxtonColors.textSecondary,
      MoxtonColors.textMuted,
      MoxtonColors.accentBright,
    ]) {
      expect(
        contrast(foreground, MoxtonColors.surfaceRaised),
        greaterThanOrEqualTo(4.5),
      );
    }
    expect(
      contrast(MoxtonColors.accentOn, MoxtonColors.accentBright),
      greaterThanOrEqualTo(4.5),
    );
  });
  test('Moxton theme uses the charcoal palette and 48 dp actions', () {
    final theme = moxtonTheme();
    expect(theme.brightness, Brightness.dark);
    expect(theme.scaffoldBackgroundColor, MoxtonColors.canvas);
    expect(theme.colorScheme.surface, MoxtonColors.surface);
    expect(theme.navigationBarTheme.indicatorColor, Colors.transparent);
    expect(
      theme.navigationBarTheme.overlayColor!.resolve({WidgetState.pressed}),
      Colors.transparent,
    );
    expect(
      theme.navigationBarTheme.iconTheme!.resolve({WidgetState.selected})!.size,
      28,
    );
    expect(
      theme.filledButtonTheme.style!.minimumSize!.resolve({})!.height,
      greaterThanOrEqualTo(48),
    );
  });

  testWidgets('sign-in brand card sends the primary action to its host', (
    tester,
  ) async {
    var submitted = false;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: ranchLocalizationsDelegates,
        supportedLocales: ranchSupportedLocales,
        theme: moxtonTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: MoxtonSignInCard(
              onSubmit: () => submitted = true,
              onRequestCode: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MoxtonBrandMark), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in / Register'));
    expect(submitted, isTrue);
  });

  testWidgets('offline retains cached content and offers a 48 px retry', (
    tester,
  ) async {
    var retries = 0;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: ranchLocalizationsDelegates,
        supportedLocales: ranchSupportedLocales,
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
        localizationsDelegates: ranchLocalizationsDelegates,
        supportedLocales: ranchSupportedLocales,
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
