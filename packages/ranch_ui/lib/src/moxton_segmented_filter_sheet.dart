import 'package:flutter/material.dart';

import 'moxton_components.dart';
import 'moxton_haptics.dart';
import 'moxton_theme.dart';

/// 分段筛选弹窗的单个维度页签定义（借鉴 OpenUI Shots 1466 Fold Calendar Filter Tab Swipe）。
class MoxtonSegmentedDimension {
  const MoxtonSegmentedDimension({
    required this.id,
    required this.label,
    required this.body,
    this.hasActiveFilter = false,
  });

  final String id;
  final String label;
  final Widget body;
  final bool hasActiveFilter;
}

/// 可点选也可横滑联动的炭黑分段控制器（Shots 1466 骨架 + Moxton 深炭黑/品牌橙皮肤）：
/// - 跟随 `pageProgress` 平滑滑动高亮胶囊，短拖取消、快滑提交
/// - reduced motion 下直接切换高亮位置，无横向位移动画与过冲
/// - 最小触控高度 >= 48dp，长英文标签（en_AU 1.3x）单行省略防溢出
class MoxtonSwipeSegmentedControl extends StatelessWidget {
  const MoxtonSwipeSegmentedControl({
    required this.labels,
    required this.selectedIndex,
    required this.pageProgress,
    required this.onSelected,
    this.activeDots = const [],
    super.key,
  }) : assert(labels.length >= 2);

  final List<String> labels;
  final int selectedIndex;
  final double pageProgress;
  final ValueChanged<int> onSelected;
  final List<bool> activeDots;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final count = labels.length;
    final progress = (reduced ? selectedIndex.toDouble() : pageProgress).clamp(
      0.0,
      (count - 1).toDouble(),
    );
    return Container(
      constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: MoxtonColors.surface,
        borderRadius: BorderRadius.circular(MoxtonRadius.pill),
        border: Border.all(color: MoxtonColors.border),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final segmentWidth = constraints.maxWidth / count;
          return GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragEnd: (details) {
              final velocity = details.primaryVelocity ?? 0;
              if (velocity.abs() < 180) return;
              final next = velocity < 0
                  ? (selectedIndex + 1).clamp(0, count - 1)
                  : (selectedIndex - 1).clamp(0, count - 1);
              if (next != selectedIndex) {
                MoxtonHaptics.selection();
                onSelected(next);
              }
            },
            child: Stack(
              children: [
                Positioned.fill(
                  child: Align(
                    alignment: Alignment(
                      count == 1 ? 0 : -1.0 + 2.0 * (progress / (count - 1)),
                      0,
                    ),
                    child: SizedBox(
                      width: segmentWidth,
                      height: double.infinity,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: MoxtonColors.surfaceSelected,
                          borderRadius: BorderRadius.circular(
                            MoxtonRadius.pill,
                          ),
                          border: Border.all(
                            color: MoxtonColors.accent.withValues(alpha: 0.7),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Row(
                  children: [
                    for (var i = 0; i < count; i++)
                      Expanded(
                        child: Semantics(
                          button: true,
                          selected: selectedIndex == i,
                          label: labels[i],
                          child: InkWell(
                            borderRadius: BorderRadius.circular(
                              MoxtonRadius.pill,
                            ),
                            onTap: () {
                              if (selectedIndex != i) {
                                MoxtonHaptics.selection();
                                onSelected(i);
                              }
                            },
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                minHeight: kMinInteractiveDimension - 8,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: MoxtonSpacing.iconGap,
                                  vertical: MoxtonSpacing.iconGap,
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        labels[i],
                                        maxLines: 1,
                                        softWrap: false,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelMedium
                                            ?.copyWith(
                                              color: selectedIndex == i
                                                  ? MoxtonColors.accentBright
                                                  : MoxtonColors.textSecondary,
                                              fontWeight: selectedIndex == i
                                                  ? FontWeight.w600
                                                  : FontWeight.w500,
                                            ),
                                      ),
                                    ),
                                    if (i < activeDots.length &&
                                        activeDots[i]) ...[
                                      const SizedBox(width: 5),
                                      Container(
                                        width: 6,
                                        height: 6,
                                        decoration: const BoxDecoration(
                                          color: MoxtonColors.accentBright,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 报表时间/批次多维筛选底部弹窗骨架（Shots 1466）：
/// - 内嵌可点选与横滑切换的分段控制器 + `PageView` 滑页体
/// - 品牌橙主按钮确认（替代原案例绿色对勾）+ 次级重置按钮，防重复提交
/// - 英文长文案 & 1.3x 字体缩放防溢出，减弱动画下关闭横向滑移直接切页
class MoxtonSegmentedFilterSheet extends StatefulWidget {
  const MoxtonSegmentedFilterSheet({
    required this.title,
    required this.dimensions,
    required this.confirmLabel,
    required this.onConfirm,
    this.subtitle,
    this.summaryText,
    this.resetLabel,
    this.onReset,
    this.initialIndex = 0,
    super.key,
  }) : assert(dimensions.length >= 2);

  final String title;
  final String? subtitle;
  final String? summaryText;
  final List<MoxtonSegmentedDimension> dimensions;
  final String confirmLabel;
  final VoidCallback onConfirm;
  final String? resetLabel;
  final VoidCallback? onReset;
  final int initialIndex;

  @override
  State<MoxtonSegmentedFilterSheet> createState() =>
      _MoxtonSegmentedFilterSheetState();
}

class _MoxtonSegmentedFilterSheetState
    extends State<MoxtonSegmentedFilterSheet> {
  late int _selectedIndex = widget.initialIndex.clamp(
    0,
    widget.dimensions.length - 1,
  );
  late final PageController _pageController = PageController(
    initialPage: _selectedIndex,
  );
  late double _pageProgress = _selectedIndex.toDouble();
  bool _submitted = false;

  @override
  void initState() {
    super.initState();
    _pageController.addListener(_onPageScroll);
  }

  @override
  void dispose() {
    _pageController
      ..removeListener(_onPageScroll)
      ..dispose();
    super.dispose();
  }

  void _onPageScroll() {
    if (!_pageController.hasClients) return;
    final page = _pageController.page;
    if (page == null) return;
    if ((page - _pageProgress).abs() >= 0.002) {
      setState(() => _pageProgress = page);
    }
  }

  void _goTo(int index) {
    final target = index.clamp(0, widget.dimensions.length - 1);
    setState(() => _selectedIndex = target);
    if (!_pageController.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _pageController.jumpToPage(target);
      setState(() => _pageProgress = target.toDouble());
    } else {
      _pageController.animateToPage(
        target,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _submitOnce() {
    if (_submitted) return;
    _submitted = true;
    MoxtonHaptics.light();
    widget.onConfirm();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final reduced = media.disableAnimations;
    final availableBodyHeight =
        ((media.size.height - media.viewInsets.bottom) * 0.42).clamp(
          220.0,
          360.0,
        );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MoxtonSheetTitle(widget.title, subtitle: widget.subtitle),
        if (widget.summaryText != null && widget.summaryText!.isNotEmpty) ...[
          const SizedBox(height: MoxtonSpacing.iconGap),
          Text(
            widget.summaryText!,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: MoxtonColors.accentBright,
              fontFeatures: MoxtonType.figures,
            ),
          ),
        ],
        const SizedBox(height: MoxtonSpacing.tight),
        MoxtonSwipeSegmentedControl(
          labels: [for (final d in widget.dimensions) d.label],
          activeDots: [for (final d in widget.dimensions) d.hasActiveFilter],
          selectedIndex: _selectedIndex,
          pageProgress: _pageProgress,
          onSelected: _goTo,
        ),
        const SizedBox(height: MoxtonSpacing.tight),
        SizedBox(
          height: availableBodyHeight,
          child: PageView.builder(
            controller: _pageController,
            physics: reduced
                ? const NeverScrollableScrollPhysics()
                : const PageScrollPhysics(),
            itemCount: widget.dimensions.length,
            onPageChanged: (index) {
              if (_selectedIndex != index) {
                MoxtonHaptics.selection();
                setState(() => _selectedIndex = index);
              }
            },
            itemBuilder: (context, index) => SingleChildScrollView(
              key: PageStorageKey(widget.dimensions[index].id),
              padding: const EdgeInsets.only(bottom: MoxtonSpacing.iconGap),
              child: widget.dimensions[index].body,
            ),
          ),
        ),
        const SizedBox(height: MoxtonSpacing.tight),
        const Divider(),
        const SizedBox(height: MoxtonSpacing.tight),
        LayoutBuilder(
          builder: (context, constraints) {
            final narrow =
                constraints.maxWidth < 300 ||
                MediaQuery.textScalerOf(context).scale(15) > 22;
            final confirmBtn = FilledButton(
              onPressed: _submitOnce,
              child: Text(
                widget.confirmLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            );
            if (widget.resetLabel == null || widget.onReset == null) {
              return confirmBtn;
            }
            final resetBtn = OutlinedButton(
              onPressed: () {
                MoxtonHaptics.selection();
                widget.onReset!();
              },
              child: Text(
                widget.resetLabel!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            );
            if (narrow) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  confirmBtn,
                  const SizedBox(height: MoxtonSpacing.iconGap),
                  resetBtn,
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: resetBtn),
                const SizedBox(width: MoxtonSpacing.tight),
                Expanded(flex: 2, child: confirmBtn),
              ],
            );
          },
        ),
      ],
    );
  }
}
