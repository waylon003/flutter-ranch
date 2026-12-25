import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_ui/ranch_ui.dart';

void main() {
  group('MoxtonChartScrubMath', () {
    test(
      'clamps edges and applies hysteresis on high-density 256-bin charts',
      () {
        expect(
          MoxtonChartScrubMath.indexForDx(
            localX: -10,
            plotLeft: 20,
            plotWidth: 256,
            itemCount: 256,
          ),
          0,
        );
        expect(
          MoxtonChartScrubMath.indexForDx(
            localX: 999,
            plotLeft: 20,
            plotWidth: 256,
            itemCount: 256,
          ),
          255,
        );
        // 256 档下轻微越界 0.10 柱宽应保持原分箱，防手抖跳变。
        expect(
          MoxtonChartScrubMath.indexForDx(
            localX: 20 + 10.10,
            plotLeft: 20,
            plotWidth: 256,
            itemCount: 256,
            previousIndex: 9,
            hysteresis: 0.16,
          ),
          9,
        );
        // 明确拖过迟滞带后切换到新分箱。
        expect(
          MoxtonChartScrubMath.indexForDx(
            localX: 20 + 10.40,
            plotLeft: 20,
            plotWidth: 256,
            itemCount: 256,
            previousIndex: 9,
            hysteresis: 0.16,
          ),
          10,
        );
      },
    );

    test('detects mid-drag reversal rollback to origin band', () {
      expect(
        MoxtonChartScrubMath.shouldRollbackOnRelease(
          startX: 100,
          currentX: 108,
          peakExcursion: 64,
          cancelRadius: 14,
        ),
        isTrue,
      );
      expect(
        MoxtonChartScrubMath.shouldRollbackOnRelease(
          startX: 100,
          currentX: 164,
          peakExcursion: 64,
          cancelRadius: 14,
        ),
        isFalse,
      );
    });
  });

  group('MoxtonDeviceConnectionSurface (Shots 0910)', () {
    for (final locale in const [Locale('zh', 'CN'), Locale('en', 'AU')]) {
      testWidgets(
        'scanning -> discovered -> connecting -> failed rollback -> connected in ${locale.languageCode} with 1.3x scale and reduced motion',
        (tester) async {
          final device = const MoxtonConnectionDevice(
            id: 'sc-018',
            name: 'Sheep Counter 018',
            subtitle: 'SC-018',
            icon: Icons.filter_center_focus_outlined,
            rssi: -54,
            transportLabel: 'BLE · Wi-Fi',
          );
          final notifier = ValueNotifier<MoxtonConnectionSheetState>(
            const MoxtonConnectionSheetState(
              phase: MoxtonConnectionPhase.scanning,
              title: 'Connect device',
              statusText: 'Searching…',
              helperText: 'Hold phone close to device',
            ),
          );
          addTearDown(notifier.dispose);
          var primaryTaps = 0;
          var secondaryTaps = 0;

          await tester.pumpWidget(
            MaterialApp(
              theme: moxtonTheme(),
              locale: locale,
              supportedLocales: ranchSupportedLocales,
              localizationsDelegates: ranchLocalizationsDelegates,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  disableAnimations: true,
                  textScaler: const TextScaler.linear(1.3),
                ),
                child: child!,
              ),
              home: Scaffold(
                body: Center(
                  child: SingleChildScrollView(
                    padding: MoxtonSpacing.pageSides,
                    child: ValueListenableBuilder<MoxtonConnectionSheetState>(
                      valueListenable: notifier,
                      builder: (context, state, _) =>
                          MoxtonDeviceConnectionSurface(
                            state: state,
                            elevatedContainer: true,
                            onPrimaryAction: () => primaryTaps++,
                            onSecondaryAction: () => secondaryTaps++,
                          ),
                    ),
                  ),
                ),
              ),
            ),
          );
          // 减弱动画下扫描态雷达与进度条静止，pumpAndSettle 立即收敛不超时。
          await tester.pumpAndSettle();
          expect(find.byType(MoxtonPulseRadar), findsOneWidget);

          // 发现设备：从雷达平滑切换为设备卡。
          notifier.value = MoxtonConnectionSheetState(
            phase: MoxtonConnectionPhase.discovered,
            title: 'Connect device',
            devices: [device],
            selectedDeviceId: device.id,
            primaryActionLabel: 'Connect now',
            secondaryActionLabel: 'Scan again',
          );
          await tester.pumpAndSettle();
          expect(find.byType(MoxtonPulseRadar), findsNothing);
          expect(find.text('Sheep Counter 018'), findsOneWidget);
          expect(find.text('-54 dBm'), findsOneWidget);

          // 连接中：保留设备卡并展示底部橙色脉冲进度条与等宽百分比。
          notifier.value = notifier.value.copyWith(
            phase: MoxtonConnectionPhase.connecting,
            statusText: 'Joining hotspot…',
            progress: 0.72,
          );
          await tester.pumpAndSettle();
          expect(find.text('72%'), findsOneWidget);
          expect(find.byType(MoxtonPulseProgressRail), findsOneWidget);

          // 失败回退态：保留设备锚点并提供 >= 48dp 重试与备选入口。
          notifier.value = notifier.value.copyWith(
            phase: MoxtonConnectionPhase.failed,
            clearProgress: true,
            errorMessage: 'Connection timed out',
            primaryActionLabel: 'Retry connection',
            secondaryActionLabel: 'Manual setup',
          );
          await tester.pumpAndSettle();
          expect(find.text('Connection timed out'), findsOneWidget);
          final retryFinder = find.widgetWithText(
            FilledButton,
            'Retry connection',
          );
          final manualFinder = find.widgetWithText(
            OutlinedButton,
            'Manual setup',
          );
          expect(tester.getSize(retryFinder).height, greaterThanOrEqualTo(48));
          expect(tester.getSize(manualFinder).height, greaterThanOrEqualTo(48));
          await tester.tap(retryFinder);
          await tester.tap(manualFinder);
          expect(primaryTaps, 1);
          expect(secondaryTaps, 1);

          // 连接成功态。
          notifier.value = notifier.value.copyWith(
            phase: MoxtonConnectionPhase.connected,
            progress: 1.0,
            statusText: 'Ready',
            clearErrorMessage: true,
          );
          await tester.pumpAndSettle();
          expect(find.text('Ready'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('MoxtonChartScrubFrame (Shots 0888 + 1614)', () {
    Widget buildScrubApp({
      required int itemCount,
      required ValueChanged<int?> onChanged,
      bool disableAnimations = false,
      Locale locale = const Locale('zh', 'CN'),
    }) => MaterialApp(
      theme: moxtonTheme(),
      locale: locale,
      supportedLocales: ranchSupportedLocales,
      localizationsDelegates: ranchLocalizationsDelegates,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: disableAnimations,
          textScaler: const TextScaler.linear(1.3),
        ),
        child: child!,
      ),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: 340,
            child: MoxtonChartScrubFrame(
              itemCount: itemCount,
              plotLeftInset: 24,
              plotRightInset: 8,
              plotHeight: 160,
              onSelectionChanged: onChanged,
              restingSummary: const MoxtonChartBinMeta(
                rangeLabel: '1 μm',
                primaryValue: '310',
                primaryUnit: 'fibers',
                details: [
                  MoxtonChartMetricDetail(
                    label: 'Peak',
                    value: '18–19 μm',
                    highlight: true,
                  ),
                  MoxtonChartMetricDetail(label: 'Fibers', value: '42'),
                  MoxtonChartMetricDetail(label: 'Step', value: '1 μm'),
                ],
              ),
              binBuilder: (index) => MoxtonChartBinMeta(
                rangeLabel: '$index–${index + 1} μm',
                primaryValue: '${(index + 1) * 3}',
                primaryUnit: 'fibers',
                details: [
                  MoxtonChartMetricDetail(
                    label: 'Interval',
                    value: '$index–${index + 1} μm',
                    highlight: true,
                  ),
                  MoxtonChartMetricDetail(label: 'Share', value: '12.5%'),
                  MoxtonChartMetricDetail(label: 'Cum.', value: '60.0%'),
                ],
              ),
              chartBuilder: (context, activeIndex, isScrubbing) => ColoredBox(
                color: MoxtonColors.surface,
                child: Center(
                  child: Text('plot:${activeIndex ?? "rest"}:$isScrubbing'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    testWidgets(
      'supports scrub snap, mid-drag reversal rollback, stepper >= 48dp, and keyboard',
      (tester) async {
        final selections = <int?>[];
        await tester.pumpWidget(
          buildScrubApp(itemCount: 31, onChanged: selections.add),
        );
        await tester.pumpAndSettle();
        expect(find.text('plot:rest:false'), findsOneWidget);

        // 1. 步进按钮满足 >= 48dp 触控区并联动更新顶部数值与底部明细。
        final nextBtn = find.byTooltip('下一分箱');
        expect(tester.getSize(nextBtn).shortestSide, greaterThanOrEqualTo(48));
        await tester.tap(nextBtn);
        await tester.pumpAndSettle();
        expect(selections.last, 0);
        expect(find.text('plot:0:false'), findsOneWidget);
        expect(find.text('0–1 μm'), findsWidgets);

        // 2. 键盘方向键与 Escape 清除选择。
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(selections.last, 1);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(selections.last, isNull);

        // 3. 防误触：纵向滚动手势（轻微横向偏移）不误触发柱图选中。
        final plotCenter = tester.getCenter(find.text('plot:rest:false'));
        final verticalScroll = await tester.startGesture(plotCenter);
        await verticalScroll.moveBy(const Offset(4, 42));
        await tester.pump();
        await verticalScroll.up();
        await tester.pumpAndSettle();
        expect(selections.last, isNull);

        // 4. 正常横向拖动并松手提交。
        final drag = await tester.startGesture(plotCenter);
        await drag.moveBy(const Offset(90, 0));
        await tester.pump();
        expect(find.textContaining('true'), findsOneWidget);
        await drag.up();
        await tester.pumpAndSettle();
        expect(selections.last, isNotNull);
        final committed = selections.last;

        // 5. 中途反向拖动回到起点附近松手，回退至原提交位置。
        final reverseDrag = await tester.startGesture(plotCenter);
        await reverseDrag.moveBy(const Offset(-95, 0));
        await tester.pump();
        await reverseDrag.moveBy(const Offset(90, 0));
        await tester.pump();
        await reverseDrag.up();
        await tester.pumpAndSettle();
        expect(selections.last, committed);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('reduced motion snaps directly without overshoot in en_AU', (
      tester,
    ) async {
      int? selected;
      await tester.pumpWidget(
        buildScrubApp(
          itemCount: 256,
          onChanged: (v) => selected = v,
          disableAnimations: true,
          locale: const Locale('en', 'AU'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Next bin'));
      await tester.pump();
      expect(selected, 0);
      await tester.tap(find.byTooltip('Clear selection'));
      await tester.pump();
      expect(selected, isNull);
      expect(tester.takeException(), isNull);
    });
  });

  group('MoxtonTimelineRuler (Shots 1827)', () {
    for (final reduced in const [false, true]) {
      testWidgets(
        'scrubs, steps (>= 48dp), and respects reducedMotion=$reduced at 1.3x scale',
        (tester) async {
          var selected = 0;
          final stops = List.generate(
            6,
            (i) => MoxtonTimelineStop(
              id: 'stop-$i',
              tickLabel: '12/${20 + i}',
              headerLabel: '2026-12-${20 + i} 09:30',
              primaryValue: '${18 + i}.4',
              primaryUnit: 'μm',
              detailText: 'AU-00$i',
              activityLevel: (i + 1) / 6,
            ),
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: moxtonTheme(),
              locale: const Locale('en', 'AU'),
              supportedLocales: ranchSupportedLocales,
              localizationsDelegates: ranchLocalizationsDelegates,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  disableAnimations: reduced,
                  textScaler: const TextScaler.linear(1.3),
                ),
                child: child!,
              ),
              home: StatefulBuilder(
                builder: (context, setState) => Scaffold(
                  body: Padding(
                    padding: const EdgeInsets.all(16),
                    child: MoxtonTimelineRuler(
                      title: 'Measurement timeline',
                      stops: stops,
                      selectedIndex: selected,
                      onSelected: (index) => setState(() => selected = index),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('2026-12-20 09:30'), findsOneWidget);

          final nextBtn = find.byTooltip('Next record');
          final prevBtn = find.byTooltip('Previous record');
          expect(
            tester.getSize(nextBtn).shortestSide,
            greaterThanOrEqualTo(48),
          );
          expect(
            tester.getSize(prevBtn).shortestSide,
            greaterThanOrEqualTo(48),
          );

          // 步进到下一条刻度。
          await tester.tap(nextBtn);
          await tester.pumpAndSettle();
          expect(selected, 1);
          expect(find.text('2026-12-21 09:30'), findsOneWidget);

          // 横向拖动画尺并自动磁吸至后续刻度。
          await tester.drag(find.byType(ListView), const Offset(-140, 0));
          await tester.pumpAndSettle();
          expect(selected, greaterThan(1));

          // 减弱动画下刻度标签不放大（保持 scale == 1.0）。
          if (reduced) {
            for (final transform in tester.widgetList<Transform>(
              find.descendant(
                of: find.byType(MoxtonTimelineRuler),
                matching: find.byType(Transform),
              ),
            )) {
              expect(
                transform.transform.getMaxScaleOnAxis(),
                closeTo(1.0, 1e-6),
              );
            }
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  });
}
