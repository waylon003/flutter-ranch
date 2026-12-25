import 'dart:async';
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

  testWidgets('按钮加载保持尺寸且不可重复提交，刷新条不移动内容', (tester) async {
    var clicks = 0;
    Widget app(bool loading) => MaterialApp(
      theme: moxtonTheme(),
      home: Scaffold(
        body: MoxtonTopProgressBar(
          visible: loading,
          child: Center(
            child: MoxtonButton(
              label: 'Sign in',
              loadingLabel: 'Signing in…',
              loading: loading,
              onPressed: () => clicks++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(app(false));
    final button = find.byType(FilledButton);
    final rect = tester.getRect(button);
    await tester.tap(button);
    await tester.pumpWidget(app(true));
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.getRect(button), rect);
    expect(tester.getSize(find.byType(LinearProgressIndicator)).height, 2);
    await tester.tap(button);
    expect(clicks, 1);
  });

  testWidgets('五种语义与连续轻提示', (tester) async {
    for (final type in MoxtonAlertType.values) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MoxtonInlineAlert(type: type, message: type.name),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(type.icon), findsOneWidget);
    }
    final context = tester.element(find.byType(MoxtonInlineAlert));
    for (var i = 0; i < 5; i++) {
      showMoxtonToast(context, 'toast-$i');
    }
    await tester.pumpAndSettle();
    expect(find.text('toast-4'), findsOneWidget);
    expect(find.byType(SnackBar), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('减弱动画下骨架静止，错误态保留说明', (tester) async {
    Widget app(RanchViewState state) => MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: RanchStateView(
            title: '状态',
            description: '说明',
            state: state,
            loadingBuilder: (_) => const MoxtonSkeletonList(),
          ),
        ),
      ),
    );
    await tester.pumpWidget(app(RanchViewState.loading));
    await tester.pumpAndSettle();
    expect(find.byType(MoxtonSkeletonCard), findsNWidgets(3));
    await tester.pumpWidget(app(RanchViewState.error));
    await tester.pumpAndSettle();
    expect(find.text('说明'), findsOneWidget);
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
    await tester.pumpAndSettle();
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
    await tester.pumpAndSettle();
    expect(find.text('没有检测'), findsOneWidget);
    expect(find.text('没有匹配结果'), findsOneWidget);
  });

  testWidgets('异步危险确认只提交一次，拦截返回并正确返回结果', (tester) async {
    final completion = Completer<void>();
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: moxtonTheme(),
        localizationsDelegates: ranchLocalizationsDelegates,
        supportedLocales: ranchSupportedLocales,
        home: const Scaffold(body: Text('home')),
      ),
    );
    await tester.pumpAndSettle();
    final context = tester.element(find.text('home'));
    final confirmed = showMoxtonConfirmDialog(
      context,
      title: 'Delete?',
      confirmLabel: 'Delete zone',
      destructive: true,
      onConfirm: () async {
        calls++;
        await completion.future;
      },
    );
    await tester.pumpAndSettle();
    final action = find.byType(FilledButton);
    expect(
      tester.widget<FilledButton>(action).style?.backgroundColor?.resolve({}),
      MoxtonColors.error,
    );
    expect(
      tester.getSize(action).width,
      tester.getSize(find.byType(OutlinedButton)).width,
    );
    await tester.tap(action);
    await tester.pump();
    await tester.tap(action);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(calls, 1);
    expect(find.byType(Dialog), findsOneWidget);
    completion.complete();
    await tester.pumpAndSettle();
    expect(await confirmed, isTrue);
    expect(find.byType(Dialog), findsNothing);
  });
  testWidgets('阻塞浮层在任务抛错后清理，不误退原页面', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: moxtonTheme(),
        home: const Scaffold(body: Text('home')),
      ),
    );
    final task = Completer<void>();
    final result = runWithMoxtonLoading(
      tester.element(find.text('home')),
      'Working',
      () => task.future,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('Working'), findsOneWidget);
    final assertion = expectLater(result, throwsStateError);
    task.completeError(StateError('test'));
    await assertion;
    await tester.pumpAndSettle();
    expect(find.text('Working'), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('MoxtonSelectField 收起焦点、选项超 6 项自动启用搜索、支持清空与空态及禁用态', (
    tester,
  ) async {
    String? selected = 'opt-1';
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    final items = [for (var i = 1; i <= 7; i++) 'opt-$i'];

    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) => MaterialApp(
          theme: moxtonTheme(),
          locale: const Locale('zh', 'CN'),
          supportedLocales: ranchSupportedLocales,
          localizationsDelegates: ranchLocalizationsDelegates,
          home: Scaffold(
            body: Padding(
              padding: MoxtonSpacing.cardPadding,
              child: Column(
                children: [
                  TextField(focusNode: focusNode),
                  const SizedBox(height: MoxtonSpacing.tight),
                  MoxtonSelectField<String>(
                    key: const ValueKey('select-many'),
                    label: '选择分区',
                    hint: '未分配',
                    value: selected,
                    items: items,
                    itemLabel: (v) => '牧区 $v',
                    allowClear: true,
                    clearLabel: '未分配',
                    onChanged: (v) => setState(() => selected = v),
                  ),
                  const SizedBox(height: MoxtonSpacing.tight),
                  MoxtonSelectField<String>(
                    key: const ValueKey('select-empty'),
                    label: '空选项',
                    value: null,
                    items: const [],
                    itemLabel: (v) => v,
                    emptyLabel: '暂无数据项',
                    onChanged: (_) {},
                  ),
                  const SizedBox(height: MoxtonSpacing.tight),
                  MoxtonSelectField<String>(
                    key: const ValueKey('select-disabled'),
                    label: '禁用项',
                    value: 'opt-1',
                    items: items,
                    itemLabel: (v) => '牧区 $v',
                    enabled: false,
                    onChanged: (_) => fail('disabled select must not open'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 先聚焦文本框，点击选择框时必须先收起软键盘焦点。
    focusNode.requestFocus();
    await tester.pump();
    expect(focusNode.hasFocus, isTrue);

    await tester.tap(find.byKey(const ValueKey('select-many')));
    await tester.pumpAndSettle();
    expect(focusNode.hasFocus, isFalse);

    // 超过 6 项自动启用搜索框，可过滤并选中。
    final searchField = find.descendant(
      of: find.byType(MoxtonSheetStackSurface),
      matching: find.byType(TextField),
    );
    expect(searchField, findsOneWidget);
    await tester.enterText(searchField, 'opt-7');
    await tester.pumpAndSettle();
    await tester.tap(find.text('牧区 opt-7'));
    await tester.pumpAndSettle();
    expect(selected, 'opt-7');

    // 支持清空回到 null。
    await tester.tap(find.byKey(const ValueKey('select-many')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('未分配').last);
    await tester.pumpAndSettle();
    expect(selected, isNull);

    // 空态弹窗展示空态文案。
    await tester.tap(find.byKey(const ValueKey('select-empty')));
    await tester.pumpAndSettle();
    expect(find.text('暂无数据项'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    // 禁用态点击不弹出选择器。
    await tester.tap(find.byKey(const ValueKey('select-disabled')));
    await tester.pumpAndSettle();
    expect(find.byType(MoxtonSheetStackSurface), findsNothing);
  });

  testWidgets('showMoxtonDatePicker 渲染深色日期弹窗并返回所选日期', (tester) async {
    DateTime? picked;
    await tester.pumpWidget(
      MaterialApp(
        theme: moxtonTheme(),
        locale: const Locale('zh', 'CN'),
        supportedLocales: ranchSupportedLocales,
        localizationsDelegates: ranchLocalizationsDelegates,
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () async {
                  picked = await showMoxtonDatePicker(
                    context,
                    initialDate: DateTime(2026, 6, 15),
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2030),
                  );
                },
                child: const Text('OPEN_DATE'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('OPEN_DATE'));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await tester.tap(find.text('16'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(picked, DateTime(2026, 6, 16));
  });
}
