import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_ui/ranch_ui.dart';

void main() {
  group('Shots 1465 · MoxtonMapCameraMath & Linked Map Sheet', () {
    test('computes unoccluded padding, heights, and drag reversal detents', () {
      final expandedMap = MoxtonMapCameraMath.homeMapHeight(
        availableHeight: 800,
        panelExpansion: 0.0,
      );
      final restingMap = MoxtonMapCameraMath.homeMapHeight(
        availableHeight: 800,
        panelExpansion: 0.5,
      );
      final compactMap = MoxtonMapCameraMath.homeMapHeight(
        availableHeight: 800,
        panelExpansion: 1.0,
      );
      expect(expandedMap, greaterThan(restingMap));
      expect(restingMap, greaterThan(compactMap));
      expect(compactMap, greaterThanOrEqualTo(136));

      final pad = MoxtonMapCameraMath.unoccludedMapPadding(
        topChrome: 116,
        bottomPanelHeight: 220,
      );
      expect(pad.top, 116);
      expect(pad.bottom, 236);

      // 中途折返靠近起点应回退原档位，避免误触跳档。
      expect(
        MoxtonMapCameraMath.settleDetent(
          currentProgress: 0.58,
          startProgress: 0.5,
          velocityY: 0,
        ),
        0.5,
      );
      // 明确向上快滑应切至展开设备面板档位 1.0。
      expect(
        MoxtonMapCameraMath.settleDetent(
          currentProgress: 0.65,
          startProgress: 0.5,
          velocityY: -480,
        ),
        1.0,
      );
      // 上滑超阈值或紧凑态继续上抛应触发折叠。
      expect(
        MoxtonMapCameraMath.shouldCollapseMap(
          currentProgress: 1.25,
          startProgress: 0.5,
          velocityY: 0,
        ),
        isTrue,
      );
      expect(
        MoxtonMapCameraMath.shouldCollapseMap(
          currentProgress: 1.05,
          startProgress: 1.0,
          velocityY: -400,
        ),
        isTrue,
      );
      expect(
        MoxtonMapCameraMath.shouldCollapseMap(
          currentProgress: 0.85,
          startProgress: 0.5,
          velocityY: 0,
        ),
        isFalse,
      );
      // 详情抽屉短拖不关闭，下拉超阈值或快滑关闭。
      expect(
        MoxtonMapCameraMath.shouldDismissSheet(
          dragOffsetY: 30,
          sheetHeight: 200,
          velocityY: 0,
        ),
        isFalse,
      );
      expect(
        MoxtonMapCameraMath.shouldDismissSheet(
          dragOffsetY: 96,
          sheetHeight: 200,
          velocityY: 0,
        ),
        isTrue,
      );
      expect(
        MoxtonMapCameraMath.outlineZoomFactor(
          panelExpansion: 1.0,
          hasSelection: true,
        ),
        greaterThan(
          MoxtonMapCameraMath.outlineZoomFactor(
            panelExpansion: 0.0,
            hasSelection: false,
          ),
        ),
      );
    });

    for (final reduced in const [false, true]) {
      testWidgets(
        'MoxtonLinkedMapSheet reports height, resists short drag, dismisses on full drag (reduced=$reduced)',
        (tester) async {
          var visible = true;
          var dismissed = 0;
          final reportedHeights = <double>[];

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
                  body: Column(
                    children: [
                      MoxtonMapStatusToast(
                        visible: !visible,
                        label: '3 zones · 5 devices',
                      ),
                      const Spacer(),
                      MoxtonLinkedPanelHandle(
                        panelExpansion: 0.5,
                        tooltip: 'Expand device panel',
                        onTap: () {},
                      ),
                      MoxtonLinkedMapSheet(
                        visible: visible,
                        onHeightChanged: reportedHeights.add,
                        onDismiss: () {
                          dismissed++;
                          setState(() => visible = false);
                        },
                        child: const SizedBox(
                          height: 160,
                          child: Center(child: Text('North paddock details')),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(reportedHeights.last, greaterThan(100));
          expect(
            tester.getSize(find.byType(MoxtonLinkedPanelHandle)).height,
            greaterThanOrEqualTo(48),
          );

          // 短下拉后折返松手不关闭。
          final sheetFinder = find.text('North paddock details');
          final shortDrag = await tester.startGesture(
            tester.getCenter(sheetFinder),
          );
          await shortDrag.moveBy(const Offset(0, 24));
          await tester.pump();
          await shortDrag.up();
          await tester.pumpAndSettle();
          expect(dismissed, 0);
          expect(find.text('North paddock details'), findsOneWidget);

          // 明确下拉关闭抽屉，顶部状态胶囊显示。
          await tester.drag(sheetFinder, const Offset(0, 140));
          await tester.pumpAndSettle();
          expect(dismissed, 1);
          expect(find.text('North paddock details'), findsNothing);
          expect(find.text('3 zones · 5 devices'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('Shots 1911 · MoxtonExpandableFilterBar & Grid Transition', () {
    for (final locale in const [Locale('zh', 'CN'), Locale('en', 'AU')]) {
      for (final reduced in const [false, true]) {
        testWidgets(
          'expands multi-selected pills with clear icons, >=48dp touch targets, and transitions grid (${locale.languageCode}, reduced=$reduced)',
          (tester) async {
            tester.view.physicalSize = const Size(360, 800);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);

            var selected = <String>{};
            await tester.pumpWidget(
              MaterialApp(
                theme: moxtonTheme(),
                locale: locale,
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
                    body: SafeArea(
                      child: Padding(
                        padding: MoxtonSpacing.pageSides,
                        child: Column(
                          children: [
                            MoxtonExpandableFilterBar(
                              allLabel: 'All zones',
                              selectedIds: selected,
                              onToggle: (id) => setState(() {
                                final next = {...selected};
                                if (!next.remove(id)) next.add(id);
                                selected = next;
                              }),
                              onClearAll: () => setState(() => selected = {}),
                              items: const [
                                MoxtonFilterChipItem(
                                  id: 'z1',
                                  label: 'North paddock',
                                  indicatorColor: Color(0xFFF39A50),
                                  count: 3,
                                ),
                                MoxtonFilterChipItem(
                                  id: 'z2',
                                  label: 'South creek',
                                  indicatorColor: Color(0xFF4DA6FF),
                                  count: 2,
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Expanded(
                              child: MoxtonFilterGridTransition(
                                filterKey: (selected.toList()..sort()).join(
                                  ',',
                                ),
                                child: Center(
                                  child: Text(
                                    selected.isEmpty
                                        ? 'grid:all'
                                        : 'grid:${(selected.toList()..sort()).join("+")}',
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            final northPill = find.widgetWithText(
              MoxtonZoneTab,
              'North paddock',
            );
            final southPill = find.widgetWithText(MoxtonZoneTab, 'South creek');
            expect(tester.getSize(northPill).height, greaterThanOrEqualTo(48));
            final restingNorthWidth = tester.getSize(northPill).width;

            // 选中第一枚胶囊后水平展开显示计数与清除图标。
            await tester.ensureVisible(northPill);
            await tester.tap(northPill);
            await tester.pumpAndSettle();
            expect(selected, {'z1'});
            expect(
              tester.getSize(northPill).width,
              greaterThan(restingNorthWidth),
            );
            expect(find.text('grid:z1'), findsOneWidget);

            // 再选中第二枚胶囊形成多选，并展开「清空 · 2」胶囊。
            await tester.ensureVisible(southPill);
            await tester.tap(southPill);
            await tester.pumpAndSettle();
            expect(selected, {'z1', 'z2'});
            expect(find.text('grid:z1+z2'), findsOneWidget);
            final strings = RanchStrings.of(
              tester.element(find.byType(MoxtonExpandableFilterBar)),
            );
            final clearAllText = '${strings.text('filterClearAll')} · 2';
            expect(find.text(clearAllText), findsOneWidget);

            // 点清空一键收缩所有已选胶囊并恢复全量网格。
            await tester.ensureVisible(find.text(clearAllText));
            await tester.tap(find.text(clearAllText));
            await tester.pumpAndSettle();
            expect(selected, isEmpty);
            expect(find.text('grid:all'), findsOneWidget);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  });

  group('Shots 1466 · MoxtonSegmentedFilterSheet', () {
    for (final locale in const [Locale('zh', 'CN'), Locale('en', 'AU')]) {
      for (final reduced in const [false, true]) {
        testWidgets(
          'taps/swipes segments, prevents double submit, fits 360dp @1.3x (${locale.languageCode}, reduced=$reduced)',
          (tester) async {
            tester.view.physicalSize = const Size(360, 800);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);

            var confirms = 0;
            var resets = 0;
            await tester.pumpWidget(
              MaterialApp(
                theme: moxtonTheme(),
                locale: locale,
                supportedLocales: ranchSupportedLocales,
                localizationsDelegates: ranchLocalizationsDelegates,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    disableAnimations: reduced,
                    textScaler: const TextScaler.linear(1.3),
                  ),
                  child: child!,
                ),
                home: Scaffold(
                  body: SingleChildScrollView(
                    padding: MoxtonSpacing.pageSides,
                    child: MoxtonSegmentedFilterSheet(
                      title: 'Time & batch filter',
                      summaryText: '2026/12/01–2026/12/31 · Spring',
                      confirmLabel: 'Apply filters',
                      resetLabel: 'Reset',
                      onReset: () => resets++,
                      onConfirm: () => confirms++,
                      dimensions: const [
                        MoxtonSegmentedDimension(
                          id: 'month',
                          label: 'Month',
                          hasActiveFilter: true,
                          body: SizedBox(
                            height: 160,
                            child: Center(child: Text('Month view body')),
                          ),
                        ),
                        MoxtonSegmentedDimension(
                          id: 'year',
                          label: 'Year',
                          body: SizedBox(
                            height: 160,
                            child: Center(child: Text('Year view body')),
                          ),
                        ),
                        MoxtonSegmentedDimension(
                          id: 'batch',
                          label: 'Batch',
                          body: SizedBox(
                            height: 160,
                            child: Center(child: Text('Batch view body')),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            expect(
              tester.getSize(find.byType(MoxtonSwipeSegmentedControl)).height,
              greaterThanOrEqualTo(48),
            );
            expect(find.text('Month view body'), findsOneWidget);

            // 点选切换到 Year。
            await tester.tap(find.text('Year'));
            await tester.pumpAndSettle();
            expect(find.text('Year view body'), findsOneWidget);

            // 正常动画下支持横滑切换维度到 Batch；减弱动画下点选直接切换。
            if (!reduced) {
              await tester.fling(
                find.byType(PageView),
                const Offset(-220, 0),
                900,
              );
              await tester.pumpAndSettle();
              expect(find.text('Batch view body'), findsOneWidget);
            } else {
              await tester.tap(find.text('Batch'));
              await tester.pump();
              expect(find.text('Batch view body'), findsOneWidget);
            }

            // 品牌橙主按钮 >= 48dp 且防重复提交。
            final applyBtn = find.widgetWithText(FilledButton, 'Apply filters');
            final resetBtn = find.widgetWithText(OutlinedButton, 'Reset');
            expect(tester.getSize(applyBtn).height, greaterThanOrEqualTo(48));
            expect(tester.getSize(resetBtn).height, greaterThanOrEqualTo(48));
            await tester.tap(resetBtn);
            await tester.tap(applyBtn);
            await tester.tap(applyBtn);
            await tester.pumpAndSettle();
            expect(resets, 1);
            expect(confirms, 1);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  });

  group('Shots 1288 · Nested Sheet Stack (showMoxtonSheet + Picker)', () {
    for (final reduced in const [false, true]) {
      testWidgets(
        'nested picker scales back underlying sheet, keeps input/validation with keyboard (reduced=$reduced)',
        (tester) async {
          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final textController = TextEditingController(text: '42.5');
          addTearDown(textController.dispose);
          String? pickedUnit;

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
                  viewInsets: const EdgeInsets.only(bottom: 240),
                ),
                child: child!,
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => Center(
                    child: FilledButton(
                      onPressed: () {
                        showMoxtonSheet<void>(
                          context,
                          (sheetCtx) => StatefulBuilder(
                            builder: (ctx, setSheet) => Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                TextFormField(
                                  controller: textController,
                                  decoration: const InputDecoration(
                                    labelText: 'Quantity',
                                    errorText: 'Validation hint stays visible',
                                  ),
                                ),
                                const SizedBox(height: 12),
                                MoxtonSheetPickerField(
                                  label: 'Unit',
                                  valueText: pickedUnit ?? 'Select unit',
                                  hasValue: pickedUnit != null,
                                  onTap: () async {
                                    final unit =
                                        await showMoxtonPickerSheet<String>(
                                          ctx,
                                          title: 'Choose unit',
                                          items: const ['h', 'kg', 'L'],
                                          label: (v) => v,
                                          selected: pickedUnit,
                                        );
                                    if (unit != null) {
                                      setSheet(() => pickedUnit = unit);
                                    }
                                  },
                                ),
                              ],
                            ),
                          ),
                          title: 'Edit entry',
                        );
                      },
                      child: const Text('Open sheet'),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.text('Open sheet'));
          await tester.pumpAndSettle();
          expect(find.text('Validation hint stays visible'), findsOneWidget);
          expect(
            tester.getSize(find.byType(MoxtonSheetPickerField)).height,
            greaterThanOrEqualTo(48),
          );

          // 拉起二级选择器：底层 sheet 保持挂载且在正常动画下轻微缩退（reduced 下保持 1.0）。
          await tester.tap(find.text('Select unit'));
          await tester.pumpAndSettle();
          expect(find.text('Choose unit'), findsOneWidget);

          final surfaces = find.byType(MoxtonSheetStackSurface);
          expect(surfaces, findsNWidgets(2));
          final firstSurfaceScales = tester
              .widgetList<Transform>(
                find.descendant(
                  of: surfaces.first,
                  matching: find.byType(Transform),
                ),
              )
              .map((t) => t.transform.storage[0])
              .toList();
          if (reduced) {
            expect(
              firstSurfaceScales.every((s) => (s - 1.0).abs() < 1e-6),
              isTrue,
            );
          } else {
            expect(firstSurfaceScales.any((s) => s < 0.98), isTrue);
          }

          // 选择二级项后返回底层弹窗：输入值与校验报错仍完整保留。
          await tester.tap(find.text('kg'));
          await tester.pumpAndSettle();
          expect(find.text('Choose unit'), findsNothing);
          expect(find.text('kg'), findsOneWidget);
          expect(textController.text, '42.5');
          expect(find.text('Validation hint stays visible'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('Shots 0423 · MoxtonQuickActionsSheet', () {
    for (final locale in const [Locale('zh', 'CN'), Locale('en', 'AU')]) {
      for (final reduced in const [false, true]) {
        testWidgets(
          'expands 4-action block grid, collapses to compact floating pill without overshoot (${locale.languageCode}, reduced=$reduced)',
          (tester) async {
            tester.view.physicalSize = const Size(360, 800);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);

            var selected = 'TRANSFER';
            var submitted = 0;
            var dismissed = 0;

            await tester.pumpWidget(
              MaterialApp(
                theme: moxtonTheme(),
                locale: locale,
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
                    body: Stack(
                      children: [
                        const Center(child: Text('Underlying counter stream')),
                        Positioned.fill(
                          child: MoxtonQuickActionsSheet<String>(
                            title: 'Apply this count',
                            metricValue: '42',
                            metricUnit: 'head',
                            selectedAction: selected,
                            onSelectAction: (v) => setState(() => selected = v),
                            primaryLabel: 'Apply this count',
                            onPrimaryPressed: () => submitted++,
                            onDismiss: () => dismissed++,
                            actions: const [
                              MoxtonQuickActionItem(
                                value: 'TRANSFER',
                                label: 'Transfer mob',
                                subtitle: 'Move to paddock B',
                                icon: Icons.swap_horiz_rounded,
                              ),
                              MoxtonQuickActionItem(
                                value: 'COUNT_ADJUST',
                                label: 'Reconcile count',
                                subtitle: 'Sync flock total',
                                icon: Icons.fact_check_outlined,
                              ),
                              MoxtonQuickActionItem(
                                value: 'TRADE',
                                label: 'Buy or sell',
                                subtitle: 'Record sale or buy',
                                icon: Icons.local_shipping_outlined,
                              ),
                              MoxtonQuickActionItem(
                                value: 'TASK',
                                label: 'Update task',
                                subtitle: 'Fill task actual',
                                icon: Icons.assignment_turned_in_outlined,
                              ),
                            ],
                            detailBuilder: (context, action) =>
                                Text('detail:$action'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            final strings = RanchStrings.of(
              tester.element(find.byType(MoxtonQuickActionsSheet<String>)),
            );

            // 展开态展示 4 个动作块和底部品牌橙主按钮。
            expect(find.text('Transfer mob'), findsOneWidget);
            expect(find.text('Reconcile count'), findsOneWidget);
            expect(find.text('Buy or sell'), findsOneWidget);
            expect(find.text('Update task'), findsOneWidget);
            expect(find.text('detail:TRANSFER'), findsOneWidget);

            // 切换动作块。
            await tester.tap(find.text('Buy or sell'));
            await tester.pumpAndSettle();
            expect(selected, 'TRADE');
            expect(find.text('detail:TRADE'), findsOneWidget);

            // 收起为紧凑悬浮胶囊条，并保留当前所选动作与计数。
            final collapseBtn = find.byTooltip(
              strings.text('quickActionsCollapse'),
            );
            expect(
              tester.getSize(collapseBtn).shortestSide,
              greaterThanOrEqualTo(48),
            );
            await tester.tap(collapseBtn);
            await tester.pumpAndSettle();
            expect(find.text('detail:TRADE'), findsNothing);
            expect(find.text('42 head'), findsOneWidget);
            expect(find.text('Buy or sell'), findsOneWidget);

            // 从悬浮胶囊条重新展开，状态与所选动作不丢失。
            final expandBtn = find.byTooltip(
              strings.text('quickActionsExpand'),
            );
            expect(
              tester.getSize(expandBtn).shortestSide,
              greaterThanOrEqualTo(48),
            );
            await tester.tap(expandBtn);
            await tester.pumpAndSettle();
            expect(find.text('detail:TRADE'), findsOneWidget);

            // 品牌橙主按钮 >= 48dp 可提交。
            final primaryBtn = find.widgetWithText(
              FilledButton,
              'Apply this count',
            );
            expect(tester.getSize(primaryBtn).height, greaterThanOrEqualTo(48));
            await tester.tap(primaryBtn);
            await tester.pumpAndSettle();
            expect(submitted, 1);

            // 关闭按钮触发 onDismiss。
            await tester.tap(
              find.byTooltip(strings.text('quickActionsDismiss')),
            );
            await tester.pumpAndSettle();
            expect(dismissed, 1);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  });
}
