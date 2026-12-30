import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_ui/ranch_ui.dart';

Widget _wrapApp({
  required Widget home,
  Locale locale = const Locale('en', 'AU'),
  bool reducedMotion = false,
  double textScale = 1.3,
}) => MaterialApp(
  theme: moxtonTheme(),
  locale: locale,
  supportedLocales: ranchSupportedLocales,
  localizationsDelegates: ranchLocalizationsDelegates,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      disableAnimations: reducedMotion,
      textScaler: TextScaler.linear(textScale),
    ),
    child: child!,
  ),
  home: home,
);

void main() {
  group('Shots 1402 · MoxtonValueConfirmMorph', () {
    for (final reduced in const [false, true]) {
      testWidgets(
        'morphs entry -> confirm -> back without losing value and highlights WHP error (reduced=$reduced)',
        (tester) async {
          tester.view.physicalSize = const Size(360, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final controller = TextEditingController();
          addTearDown(controller.dispose);
          var stage = MoxtonMorphStage.entry;
          String? error;
          var confirmed = 0;

          await tester.pumpWidget(
            _wrapApp(
              reducedMotion: reduced,
              home: StatefulBuilder(
                builder: (context, setState) => Scaffold(
                  body: SingleChildScrollView(
                    padding: MoxtonSpacing.pageSides,
                    child: MoxtonValueConfirmMorph(
                      stage: stage,
                      anchorLabel: 'Dosage',
                      anchorValue: controller.text.isEmpty
                          ? '0'
                          : controller.text,
                      anchorUnit: 'L',
                      anchorSubtitle: 'Drench · Merino Ewes',
                      anchorHighlightColor: MoxtonColors.error,
                      anchorBadge: const MoxtonStatusBadge(
                        label: 'W · Withholding until 15/01/2027',
                        color: MoxtonColors.error,
                        icon: Icons.warning_amber_rounded,
                      ),
                      validationError: error,
                      destructiveConfirm: true,
                      continueLabel: 'Review dosage',
                      confirmLabel: 'Confirm application',
                      onContinue: () {
                        if ((double.tryParse(controller.text) ?? 0) <= 0) {
                          setState(() => error = 'Enter a valid dosage');
                          return;
                        }
                        setState(() {
                          error = null;
                          stage = MoxtonMorphStage.confirm;
                        });
                      },
                      onBack: () =>
                          setState(() => stage = MoxtonMorphStage.entry),
                      onConfirm: () => setState(() => confirmed++),
                      entryChild: TextField(
                        controller: controller,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        onChanged: (_) => setState(() => error = null),
                        decoration: const InputDecoration(
                          labelText: 'Amount used',
                        ),
                      ),
                      confirmRows: [
                        MoxtonConfirmSummaryRow(
                          label: 'Dosage',
                          value: '${controller.text} L',
                          valueColor: MoxtonColors.error,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // 空值触发校验提示保持可见。
          final reviewBtn = find.widgetWithText(FilledButton, 'Review dosage');
          expect(tester.getSize(reviewBtn).height, greaterThanOrEqualTo(48));
          await tester.tap(reviewBtn);
          await tester.pumpAndSettle();
          expect(find.text('Enter a valid dosage'), findsOneWidget);

          // 填入剂量后进入二次确认态，共享锚点与红标 W 保持可见。
          await tester.enterText(find.byType(TextField), '2.5');
          await tester.pumpAndSettle();
          await tester.tap(reviewBtn);
          await tester.pumpAndSettle();
          expect(find.text('Confirm application'), findsOneWidget);
          expect(find.text('W · Withholding until 15/01/2027'), findsOneWidget);

          // 返回修改不丢失已填数值。
          final backBtn = find.text('Edit');
          expect(tester.getSize(backBtn).height, greaterThanOrEqualTo(16));
          await tester.tap(backBtn);
          await tester.pumpAndSettle();
          expect(controller.text, '2.5');
          expect(find.byType(TextField), findsOneWidget);

          // 再次进入确认并提交。
          await tester.tap(reviewBtn);
          await tester.pumpAndSettle();
          final confirmBtn = find.widgetWithText(
            FilledButton,
            'Confirm application',
          );
          expect(tester.getSize(confirmBtn).height, greaterThanOrEqualTo(48));
          await tester.tap(confirmBtn);
          await tester.pumpAndSettle();
          expect(confirmed, 1);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('Shots 1760 · MoxtonDirectionPillToggle & CategoryStripPicker', () {
    for (final reduced in const [false, true]) {
      testWidgets(
        'flips expense/income, keeps entered amount, updates categories and supports prev/next buttons (reduced=$reduced)',
        (tester) async {
          tester.view.physicalSize = const Size(360, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final amount = TextEditingController();
          addTearDown(amount.dispose);
          var isIncome = false;
          var selected = 'fuel';
          final expenseOptions = const [
            MoxtonCategoryOption(
              id: 'fuel',
              label: 'Fuel & Oil',
              icon: Icons.local_gas_station_outlined,
            ),
            MoxtonCategoryOption(
              id: 'feed',
              label: 'Feed & Hay',
              icon: Icons.grass_outlined,
            ),
          ];
          final incomeOptions = const [
            MoxtonCategoryOption(
              id: 'wool',
              label: 'Wool Sales',
              icon: Icons.payments_outlined,
            ),
            MoxtonCategoryOption(
              id: 'sheep',
              label: 'Sheep Sales',
              icon: Icons.pets_outlined,
            ),
          ];

          await tester.pumpWidget(
            _wrapApp(
              reducedMotion: reduced,
              home: StatefulBuilder(
                builder: (context, setState) => Scaffold(
                  body: SingleChildScrollView(
                    padding: MoxtonSpacing.pageSides,
                    child: Column(
                      children: [
                        MoxtonDirectionPillToggle(
                          isIncome: isIncome,
                          expenseLabel: 'Expense',
                          incomeLabel: 'Income',
                          onChanged: (next) => setState(() {
                            isIncome = next;
                            selected = next ? 'wool' : 'fuel';
                          }),
                        ),
                        const SizedBox(height: MoxtonSpacing.tight),
                        MoxtonSemanticAmountField(
                          controller: amount,
                          isIncome: isIncome,
                          labelText: 'Amount',
                          directionHint: isIncome ? 'Inflow' : 'Outflow',
                        ),
                        const SizedBox(height: MoxtonSpacing.tight),
                        MoxtonCategoryStripPicker(
                          label: 'Account',
                          prevTooltip: 'Previous account',
                          nextTooltip: 'Next account',
                          options: isIncome ? incomeOptions : expenseOptions,
                          selectedId: selected,
                          onSelected: (id) => setState(() => selected = id),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            tester.getSize(find.byType(MoxtonDirectionPillToggle)).height,
            greaterThanOrEqualTo(48),
          );
          await tester.enterText(find.byType(TextField), '128.50');
          await tester.pumpAndSettle();

          // 使用下一项按钮切换支出科目。
          final nextBtn = find.byTooltip('Next account');
          expect(
            tester.getSize(nextBtn).shortestSide,
            greaterThanOrEqualTo(48),
          );
          await tester.tap(nextBtn);
          await tester.pumpAndSettle();
          expect(selected, 'feed');

          // 切换为收入，已输入金额不丢失，科目列表联动切换。
          await tester.tap(find.text('Income'));
          await tester.pumpAndSettle();
          expect(amount.text, '128.50');
          expect(selected, 'wool');
          expect(find.text('Wool Sales'), findsOneWidget);
          expect(find.text('Fuel & Oil'), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('Shots 1066 · MoxtonMonthlySwipeCard', () {
    test(
      'MoxtonMonthlySwipeMath cancels short drag and commits flick/threshold',
      () {
        expect(
          MoxtonMonthlySwipeMath.resolveStep(dragOffsetX: -20, velocityX: 0),
          0,
        );
        expect(
          MoxtonMonthlySwipeMath.resolveStep(dragOffsetX: 20, velocityX: 0),
          0,
        );
        expect(
          MoxtonMonthlySwipeMath.resolveStep(dragOffsetX: -56, velocityX: 0),
          1,
        );
        expect(
          MoxtonMonthlySwipeMath.resolveStep(dragOffsetX: 56, velocityX: 0),
          -1,
        );
        expect(
          MoxtonMonthlySwipeMath.resolveStep(dragOffsetX: -12, velocityX: -320),
          1,
        );
        expect(
          MoxtonMonthlySwipeMath.resolveStep(dragOffsetX: 12, velocityX: 320),
          -1,
        );
      },
    );

    for (final reduced in const [false, true]) {
      testWidgets(
        'switches months on swipe and prev/next buttons, resists short drag (reduced=$reduced)',
        (tester) async {
          tester.view.physicalSize = const Size(360, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          var selectedIndex = 0;
          final pages = const [
            MoxtonMonthlyBudgetPage(
              monthKey: '2026-11-01',
              monthLabel: '11/2026',
              summaryLabel: 'This month',
              summaryValue: '1200.00',
              summarySecondary: 'Budget 1500.00',
              metrics: [
                MoxtonMonthlyBudgetMetric(
                  label: 'Direct costs',
                  actual: 1200,
                  budget: 1500,
                  actualText: '1200.00',
                  budgetText: '1500.00',
                ),
              ],
            ),
            MoxtonMonthlyBudgetPage(
              monthKey: '2026-12-01',
              monthLabel: '12/2026',
              summaryLabel: 'This month',
              summaryValue: '2450.00',
              summarySecondary: 'Budget 2000.00',
              metrics: [
                MoxtonMonthlyBudgetMetric(
                  label: 'Direct costs',
                  actual: 2450,
                  budget: 2000,
                  actualText: '2450.00',
                  budgetText: '2000.00',
                  statusLabel: 'Over 450.00',
                ),
              ],
            ),
          ];

          await tester.pumpWidget(
            _wrapApp(
              reducedMotion: reduced,
              home: StatefulBuilder(
                builder: (context, setState) => Scaffold(
                  body: SingleChildScrollView(
                    padding: MoxtonSpacing.pageSides,
                    child: MoxtonMonthlySwipeCard(
                      title: 'This month',
                      pages: pages,
                      selectedIndex: selectedIndex,
                      onSelectedIndexChanged: (next) =>
                          setState(() => selectedIndex = next),
                      prevTooltip: 'Previous month',
                      nextTooltip: 'Next month',
                      swipeHint: 'Swipe to switch month',
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('11/2026'), findsOneWidget);
          expect(find.text('1200.00'), findsOneWidget);

          // 短拖取消，停留在 11/2026。
          final card = find.byType(MoxtonMonthlySwipeCard);
          final shortDrag = await tester.startGesture(tester.getCenter(card));
          await shortDrag.moveBy(const Offset(-20, 0));
          await tester.pump();
          await shortDrag.up();
          await tester.pumpAndSettle();
          expect(selectedIndex, 0);

          // 向左滑过阈值切换到 12/2026。
          await tester.drag(card, const Offset(-120, 0));
          await tester.pumpAndSettle();
          expect(selectedIndex, 1);
          expect(find.text('12/2026'), findsOneWidget);
          expect(find.text('2450.00'), findsOneWidget);

          // 点击上一月按钮切回 11/2026，触控区 >= 48dp。
          final prevBtn = find.byTooltip('Previous month');
          expect(
            tester.getSize(prevBtn).shortestSide,
            greaterThanOrEqualTo(48),
          );
          await tester.tap(prevBtn);
          await tester.pumpAndSettle();
          expect(selectedIndex, 0);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('Shots 0381 · MoxtonSwipeCheckCard & MoxtonTopToastHost', () {
    test(
      'MoxtonSwipeCheckMath handles short drag cancel vs fast flick commit',
      () {
        expect(
          MoxtonSwipeCheckMath.shouldCommit(
            dragDx: 30,
            width: 320,
            velocityX: 0,
          ),
          isFalse,
        );
        expect(
          MoxtonSwipeCheckMath.shouldCommit(
            dragDx: -120,
            width: 320,
            velocityX: -800,
          ),
          isFalse,
        );
        expect(
          MoxtonSwipeCheckMath.shouldCommit(
            dragDx: 120,
            width: 320,
            velocityX: 0,
          ),
          isTrue,
        );
        expect(
          MoxtonSwipeCheckMath.shouldCommit(
            dragDx: 40,
            width: 320,
            velocityX: 600,
          ),
          isTrue,
        );
      },
    );

    for (final reduced in const [false, true]) {
      testWidgets(
        'short drag cancels, right swipe commits with top toast, and regular button stays available (reduced=$reduced)',
        (tester) async {
          final toastController = MoxtonTopToastController();
          addTearDown(toastController.dispose);
          var committed = 0;

          await tester.pumpWidget(
            _wrapApp(
              reducedMotion: reduced,
              home: Scaffold(
                body: MoxtonTopToastHost(
                  controller: toastController,
                  child: Padding(
                    padding: const EdgeInsets.only(
                      top: 64,
                      left: 20,
                      right: 20,
                    ),
                    child: MoxtonSwipeCheckCard(
                      enabled: true,
                      idleLabel: 'Swipe right to complete',
                      releaseLabel: 'Release to complete',
                      onCommit: () {
                        committed++;
                        toastController.show('Task completed');
                      },
                      child: MoxtonCard(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Text('Check trough valve'),
                            const SizedBox(height: MoxtonSpacing.tight),
                            OutlinedButton(
                              onPressed: () => committed++,
                              child: const Text('Complete task'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // 短拖松手取消，不触发提交。
          final target = find.text('Check trough valve');
          final shortDrag = await tester.startGesture(tester.getCenter(target));
          await shortDrag.moveBy(const Offset(36, 0));
          await tester.pump();
          await shortDrag.up();
          await tester.pumpAndSettle();
          expect(committed, 0);
          expect(find.text('Task completed'), findsNothing);

          // 明确右滑提交并弹出顶部 Toast。
          await tester.drag(target, const Offset(180, 0));
          await tester.pumpAndSettle();
          expect(committed, 1);
          expect(find.text('Task completed'), findsOneWidget);

          // 常规按钮仍保留 >= 48dp 触控区。
          final btn = find.widgetWithText(OutlinedButton, 'Complete task');
          expect(tester.getSize(btn).height, greaterThanOrEqualTo(48));
          await tester.tap(btn);
          await tester.pumpAndSettle();
          expect(committed, 2);

          // 清理自动消失定时器，确保无异常。
          toastController.dismiss();
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('Shots 0090 · MoxtonCalendarSlideView', () {
    test(
      'MoxtonCalendarSlideMath settles short drag back and commits flick',
      () {
        expect(
          MoxtonCalendarSlideMath.settleMode(
            progress: 0.1,
            startProgress: 0.0,
            velocityX: 0,
          ),
          MoxtonCalendarViewMode.timeline,
        );
        expect(
          MoxtonCalendarSlideMath.settleMode(
            progress: 0.2,
            startProgress: 0.0,
            velocityX: 400,
          ),
          MoxtonCalendarViewMode.month,
        );
        expect(
          MoxtonCalendarSlideMath.settleMode(
            progress: 0.8,
            startProgress: 1.0,
            velocityX: -400,
          ),
          MoxtonCalendarViewMode.timeline,
        );
      },
    );

    for (final reduced in const [false, true]) {
      testWidgets(
        'slides between day blocks and month grid with aligned hit-testing (reduced=$reduced)',
        (tester) async {
          tester.view.physicalSize = const Size(360, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          var mode = MoxtonCalendarViewMode.timeline;
          DateTime? pickedDate;

          await tester.pumpWidget(
            _wrapApp(
              reducedMotion: reduced,
              home: StatefulBuilder(
                builder: (context, setState) => Scaffold(
                  body: Column(
                    children: [
                      MoxtonCalendarViewToggle(
                        mode: mode,
                        timelineLabel: 'Timeline',
                        monthLabel: 'Month',
                        onChanged: (next) => setState(() => mode = next),
                      ),
                      Expanded(
                        child: MoxtonCalendarSlideView(
                          mode: mode,
                          onModeChanged: (next) => setState(() => mode = next),
                          timelineChild: ListView(
                            padding: MoxtonSpacing.pageSides,
                            children: const [
                              MoxtonCalendarDayBlock(
                                dateLabel: '25/12/2026',
                                countLabel: '1 items',
                                children: [Text('Fence inspection')],
                              ),
                            ],
                          ),
                          monthChild: SingleChildScrollView(
                            padding: MoxtonSpacing.pageSides,
                            child: MoxtonMonthGridCard(
                              month: DateTime(2026, 12, 1),
                              monthLabel: 'Dec 2026',
                              weekdayLabels: const [
                                'M',
                                'T',
                                'W',
                                'T',
                                'F',
                                'S',
                                'S',
                              ],
                              dayMarkers: const {
                                '2026-12-25': [MoxtonColors.accentBright],
                              },
                              selectedDate: pickedDate,
                              prevTooltip: 'Previous month',
                              nextTooltip: 'Next month',
                              onPrevMonth: () {},
                              onNextMonth: () {},
                              onSelectDate: (d) => setState(() {
                                pickedDate = d;
                                mode = MoxtonCalendarViewMode.timeline;
                              }),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('25/12/2026'), findsOneWidget);
          expect(find.text('Dec 2026'), findsNothing);

          void expectSelectedTab(String label, IconData icon) {
            final toggle = find.byType(MoxtonCalendarViewToggle);
            final fills = tester
                .widgetList<Container>(
                  find.descendant(of: toggle, matching: find.byType(Container)),
                )
                .map((widget) => widget.decoration)
                .whereType<BoxDecoration>();
            expect(
              fills
                  .singleWhere((d) => d.color == MoxtonColors.surfaceSelected)
                  .border,
              isNull,
            );
            expect(
              tester.widget<Text>(find.text(label)).style?.color,
              MoxtonColors.accentBright,
            );
            expect(
              tester
                  .widget<Icon>(
                    find.descendant(of: toggle, matching: find.byIcon(icon)),
                  )
                  .color,
              MoxtonColors.accentBright,
            );
          }

          expectSelectedTab('Timeline', Icons.view_agenda_outlined);
          // 切换到月视图，确认时间轴不可见且月网格可点选。
          await tester.tap(find.text('Month'));
          await tester.pumpAndSettle();
          expect(mode, MoxtonCalendarViewMode.month);
          expectSelectedTab('Month', Icons.calendar_month_outlined);
          expect(find.text('Dec 2026'), findsOneWidget);
          expect(find.text('25/12/2026'), findsNothing);

          // 点击 25 日回跳时间轴。
          await tester.tap(find.text('25'));
          await tester.pumpAndSettle();
          expect(pickedDate, DateTime(2026, 12, 25));
          expect(mode, MoxtonCalendarViewMode.timeline);
          expect(find.text('25/12/2026'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('Shots 1605 · MoxtonSyncQueuePill & MoxtonSyncStepList', () {
    for (final locale in const [Locale('zh', 'CN'), Locale('en', 'AU')]) {
      testWidgets(
        'renders pill, step check dim/strikethrough, 409/network reasons and retry (${locale.languageCode})',
        (tester) async {
          tester.view.physicalSize = const Size(360, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          var retriedItem = 0;
          var retriedAll = 0;

          await tester.pumpWidget(
            _wrapApp(
              locale: locale,
              reducedMotion: locale.languageCode == 'en',
              home: Scaffold(
                body: Builder(
                  builder: (context) => SingleChildScrollView(
                    padding: MoxtonSpacing.pageSides,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        MoxtonSyncQueuePill(
                          label: 'Sync attention · 2 failed',
                          doneCount: 1,
                          totalCount: 4,
                          failedCount: 2,
                          photoPendingCount: 1,
                          onTap: () => showMoxtonSyncQueueDrawer(
                            context,
                            title: 'Offline sync queue',
                            builder: (_) => const Text('Drawer body'),
                          ),
                        ),
                        const SizedBox(height: MoxtonSpacing.tight),
                        MoxtonSyncStepList(
                          onRetryAll: () => retriedAll++,
                          items: [
                            const MoxtonSyncStepItem(
                              id: 's1',
                              title: 'Wool #001',
                              categoryLabel: 'Wool record',
                              status: MoxtonSyncStepStatus.synced,
                            ),
                            const MoxtonSyncStepItem(
                              id: 's2',
                              title: 'Expense \$48.00',
                              categoryLabel: 'Finance entry',
                              status: MoxtonSyncStepStatus.pending,
                              photoUploaded: 1,
                              photoTotal: 2,
                            ),
                            const MoxtonSyncStepItem(
                              id: 's3',
                              title: 'Drench 200 L',
                              categoryLabel: 'Livestock / Input',
                              status: MoxtonSyncStepStatus.conflict,
                              httpStatusLabel: '409',
                              errorReason: 'Stock was insufficient.',
                            ),
                            MoxtonSyncStepItem(
                              id: 's4',
                              title: 'Flat tyre repair',
                              categoryLabel: 'Asset issue',
                              status: MoxtonSyncStepStatus.failed,
                              httpStatusLabel: 'NET',
                              errorReason: 'Network timed out.',
                              retryable: true,
                              onRetry: () => retriedItem++,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final pill = find.byType(MoxtonSyncQueuePill);
          expect(tester.getSize(pill).height, greaterThanOrEqualTo(48));
          expect(find.text('1/4'), findsOneWidget);
          expect(find.text('409'), findsOneWidget);
          expect(find.text('NET'), findsOneWidget);
          expect(find.byIcon(Icons.check_rounded), findsOneWidget);

          final strings = RanchStrings.of(tester.element(pill));
          final retryItemFinder = find.text(strings.text('syncQueueRetryItem'));
          await tester.ensureVisible(retryItemFinder);
          await tester.pumpAndSettle();
          await tester.tap(retryItemFinder);
          await tester.pumpAndSettle();
          expect(retriedItem, 1);

          final retryAllFinder = find.text(strings.text('syncQueueRetryAll'));
          await tester.ensureVisible(retryAllFinder);
          await tester.pumpAndSettle();
          await tester.tap(retryAllFinder);
          await tester.pumpAndSettle();
          expect(retriedAll, 1);

          // 点击胶囊展开明细抽屉。
          await tester.ensureVisible(pill);
          await tester.pumpAndSettle();
          await tester.tap(pill);
          await tester.pumpAndSettle();
          expect(find.text('Drawer body'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });
}
