import 'package:flutter/material.dart';

import 'moxton_components.dart';
import 'moxton_haptics.dart';
import 'moxton_theme.dart';

/// 月度预算执行卡单行科目指标（借鉴 OpenUI Shots 1066 Five Cents Expense Swipe）。
class MoxtonMonthlyBudgetMetric {
  const MoxtonMonthlyBudgetMetric({
    required this.label,
    required this.actual,
    required this.budget,
    required this.actualText,
    required this.budgetText,
    this.isIncome = false,
    this.statusLabel,
  });

  final String label;
  final double actual;
  final double budget;
  final String actualText;
  final String budgetText;
  final bool isIncome;
  final String? statusLabel;

  double get progress => budget <= 0 ? 0.0 : (actual / budget).clamp(0.0, 1.0);
  bool get isOverBudget => !isIncome && budget > 0 && actual > budget;
  bool get isFavorable => isIncome ? actual >= budget && budget > 0 : false;
}

/// 单个月份的预算执行页模型。
class MoxtonMonthlyBudgetPage {
  const MoxtonMonthlyBudgetPage({
    required this.monthKey,
    required this.monthLabel,
    required this.summaryLabel,
    required this.summaryValue,
    required this.metrics,
    this.summarySecondary,
    this.footer,
  });

  final String monthKey;
  final String monthLabel;
  final String summaryLabel;
  final String summaryValue;
  final String? summarySecondary;
  final List<MoxtonMonthlyBudgetMetric> metrics;
  final Widget? footer;
}

/// 月度横滑判定数学，供卡片与单元测试共用。
abstract final class MoxtonMonthlySwipeMath {
  static int resolveStep({
    required double dragOffsetX,
    required double velocityX,
    double thresholdPx = 48.0,
    double flickVelocity = 260.0,
  }) {
    if (velocityX <= -flickVelocity || dragOffsetX <= -thresholdPx) return 1;
    if (velocityX >= flickVelocity || dragOffsetX >= thresholdPx) return -1;
    return 0;
  }
}

/// 可横滑切换月份的预算执行卡（Shots 1066 骨架 + Moxton 炭黑仪器风皮肤）：
/// - 去掉大圆环多色装饰，采用简洁的顶部等宽汇总数值 + 科目执行进度行；
/// - 横向短拖取消并回弹归位，超阈值或快滑切换月份，同时提供上一月 / 下一月 >= 48dp 按钮；
/// - 切换月份时顶部汇总数值淡入淡出微移、下方科目明细轻量错峰入场，全数字强制 `tabularFigures()`；
/// - `MediaQuery.disableAnimationsOf(context)` 下零位移动画直接切换。
class MoxtonMonthlySwipeCard extends StatefulWidget {
  const MoxtonMonthlySwipeCard({
    required this.title,
    required this.pages,
    required this.selectedIndex,
    required this.onSelectedIndexChanged,
    required this.prevTooltip,
    required this.nextTooltip,
    this.swipeHint,
    this.emptyText,
    super.key,
  });

  final String title;
  final List<MoxtonMonthlyBudgetPage> pages;
  final int selectedIndex;
  final ValueChanged<int> onSelectedIndexChanged;
  final String prevTooltip;
  final String nextTooltip;
  final String? swipeHint;
  final String? emptyText;

  @override
  State<MoxtonMonthlySwipeCard> createState() => _MoxtonMonthlySwipeCardState();
}

class _MoxtonMonthlySwipeCardState extends State<MoxtonMonthlySwipeCard>
    with SingleTickerProviderStateMixin {
  double _dragOffset = 0;
  int _lastDirection = 1;
  late final AnimationController _metricsController;

  @override
  void initState() {
    super.initState();
    _metricsController = AnimationController(
      vsync: this,
      value: 1.0,
      duration: const Duration(milliseconds: 220),
    );
  }

  @override
  void dispose() {
    _metricsController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant MoxtonMonthlySwipeCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex) {
      _lastDirection = widget.selectedIndex >= oldWidget.selectedIndex ? 1 : -1;
      if (!MediaQuery.disableAnimationsOf(context)) {
        _metricsController.forward(from: 0.0);
      } else {
        _metricsController.value = 1.0;
      }
    }
  }

  void _selectIndex(int next) {
    if (widget.pages.isEmpty) return;
    final clamped = next.clamp(0, widget.pages.length - 1);
    if (clamped == widget.selectedIndex) return;
    MoxtonHaptics.selection();
    widget.onSelectedIndexChanged(clamped);
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (widget.pages.length <= 1) return;
    final next = _dragOffset + details.delta.dx;
    final atStart = widget.selectedIndex <= 0 && next > 0;
    final atEnd = widget.selectedIndex >= widget.pages.length - 1 && next < 0;
    final factor = (atStart || atEnd) ? 0.25 : 0.72;
    setState(() {
      _dragOffset = (_dragOffset + details.delta.dx * factor).clamp(
        -64.0,
        64.0,
      );
    });
  }

  void _onDragEnd(DragEndDetails details) {
    if (widget.pages.length <= 1) {
      if (_dragOffset != 0) setState(() => _dragOffset = 0);
      return;
    }
    final step = MoxtonMonthlySwipeMath.resolveStep(
      dragOffsetX: _dragOffset,
      velocityX: details.primaryVelocity ?? 0.0,
    );
    setState(() => _dragOffset = 0);
    if (step != 0) {
      _selectIndex(widget.selectedIndex + step);
    }
  }

  void _onDragCancel() {
    if (_dragOffset != 0) setState(() => _dragOffset = 0);
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final duration = reduced
        ? Duration.zero
        : const Duration(milliseconds: 190);
    final text = Theme.of(context).textTheme;

    if (widget.pages.isEmpty) {
      return MoxtonCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MoxtonSectionTitle(title: widget.title),
            if (widget.emptyText != null) ...[
              const SizedBox(height: MoxtonSpacing.tight),
              Text(widget.emptyText!, style: text.bodyMedium),
            ],
          ],
        ),
      );
    }

    final safeIndex = widget.selectedIndex.clamp(0, widget.pages.length - 1);
    final page = widget.pages[safeIndex];
    final canPrev = safeIndex > 0;
    final canNext = safeIndex < widget.pages.length - 1;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      onHorizontalDragCancel: _onDragCancel,
      child: MoxtonCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleMedium,
                      ),
                      if (widget.pages.length > 1 && widget.swipeHint != null)
                        Text(
                          widget.swipeHint!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.labelSmall,
                        ),
                    ],
                  ),
                ),
                if (widget.pages.length > 1)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: MoxtonSpacing.iconGap,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: MoxtonColors.surfaceRaised,
                      borderRadius: BorderRadius.circular(MoxtonRadius.pill),
                      border: Border.all(color: MoxtonColors.border),
                    ),
                    child: Text(
                      '${safeIndex + 1} / ${widget.pages.length}',
                      style: text.labelSmall?.copyWith(
                        fontFeatures: MoxtonType.figures,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: MoxtonSpacing.tight),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: MoxtonSpacing.inline,
                vertical: MoxtonSpacing.inline,
              ),
              decoration: BoxDecoration(
                color: MoxtonColors.surfaceRaised,
                borderRadius: BorderRadius.circular(MoxtonRadius.pill),
                border: Border.all(color: MoxtonColors.border),
              ),
              child: Row(
                children: [
                  IconButton(
                    tooltip: widget.prevTooltip,
                    onPressed: canPrev
                        ? () => _selectIndex(safeIndex - 1)
                        : null,
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: duration,
                      transitionBuilder: (child, animation) {
                        if (reduced) return child;
                        return FadeTransition(
                          opacity: CurvedAnimation(
                            parent: animation,
                            curve: Curves.easeOutCubic,
                          ),
                          child: child,
                        );
                      },
                      child: Text(
                        page.monthLabel,
                        key: ValueKey(page.monthKey),
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleSmall?.copyWith(
                          color: MoxtonColors.textPrimary,
                          fontFeatures: MoxtonType.figures,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: widget.nextTooltip,
                    onPressed: canNext
                        ? () => _selectIndex(safeIndex + 1)
                        : null,
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                ],
              ),
            ),
            const SizedBox(height: MoxtonSpacing.tight),
            AnimatedContainer(
              duration: _dragOffset != 0 || reduced
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              transform: Matrix4.translationValues(
                reduced ? 0 : _dragOffset * 0.35,
                0,
                0,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(MoxtonSpacing.tight),
                    decoration: BoxDecoration(
                      color: MoxtonColors.surfaceRaised,
                      borderRadius: BorderRadius.circular(MoxtonRadius.control),
                      border: Border.all(color: MoxtonColors.border),
                    ),
                    child: AnimatedSwitcher(
                      duration: duration,
                      transitionBuilder: (child, animation) {
                        if (reduced) return child;
                        final curved = CurvedAnimation(
                          parent: animation,
                          curve: Curves.easeOutCubic,
                        );
                        return FadeTransition(
                          opacity: curved,
                          child: SlideTransition(
                            position: Tween<Offset>(
                              begin: Offset(
                                0,
                                _lastDirection > 0 ? 0.12 : -0.12,
                              ),
                              end: Offset.zero,
                            ).animate(curved),
                            child: child,
                          ),
                        );
                      },
                      child: Column(
                        key: ValueKey('${page.monthKey}-${page.summaryValue}'),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            page.summaryLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.labelSmall,
                          ),
                          const SizedBox(height: 4),
                          FittedBox(
                            alignment: AlignmentDirectional.centerStart,
                            fit: BoxFit.scaleDown,
                            child: Text(
                              page.summaryValue,
                              maxLines: 1,
                              style: MoxtonType.value.copyWith(
                                fontSize: 26,
                                fontFeatures: MoxtonType.figures,
                              ),
                            ),
                          ),
                          if (page.summarySecondary != null &&
                              page.summarySecondary!.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              page.summarySecondary!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: text.bodySmall?.copyWith(
                                fontFeatures: MoxtonType.figures,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: MoxtonSpacing.inline),
                  AnimatedBuilder(
                    animation: _metricsController,
                    builder: (context, _) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < page.metrics.length; i++)
                            _MetricRow(
                              metric: page.metrics[i],
                              progress: reduced
                                  ? 1.0
                                  : Interval(
                                      (i * 0.12).clamp(0.0, 0.5),
                                      ((i * 0.12) + 0.55).clamp(0.0, 1.0),
                                      curve: Curves.easeOutCubic,
                                    ).transform(_metricsController.value),
                            ),
                        ],
                      );
                    },
                  ),
                  if (page.footer != null) ...[
                    const SizedBox(height: MoxtonSpacing.tight),
                    page.footer!,
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetricRow extends StatelessWidget {
  const _MetricRow({required this.metric, required this.progress});

  final MoxtonMonthlyBudgetMetric metric;
  final double progress;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final barColor = metric.isOverBudget
        ? MoxtonColors.error
        : metric.isFavorable
        ? MoxtonColors.success
        : MoxtonColors.accentBright;
    return Opacity(
      opacity: progress.clamp(0.0, 1.0),
      child: Transform.translate(
        offset: Offset(0, (1.0 - progress) * 6),
        child: Padding(
          padding: const EdgeInsets.only(top: MoxtonSpacing.tight),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Expanded(
                    child: Text(
                      metric.label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyMedium?.copyWith(
                        color: MoxtonColors.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: MoxtonSpacing.iconGap),
                  Flexible(
                    child: Text(
                      '${metric.actualText} / ${metric.budgetText}',
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MoxtonType.tooltip.copyWith(
                        color: metric.isOverBudget
                            ? MoxtonColors.error
                            : MoxtonColors.textPrimary,
                        fontFeatures: MoxtonType.figures,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: MoxtonSpacing.inline),
              ClipRRect(
                borderRadius: BorderRadius.circular(MoxtonRadius.pill),
                child: LinearProgressIndicator(
                  minHeight: 6,
                  value: metric.progress,
                  color: barColor,
                  backgroundColor: MoxtonColors.surfaceRaised,
                ),
              ),
              if (metric.statusLabel != null &&
                  metric.statusLabel!.isNotEmpty) ...[
                const SizedBox(height: 2),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Text(
                    metric.statusLabel!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.labelSmall?.copyWith(
                      color: metric.isOverBudget
                          ? MoxtonColors.error
                          : MoxtonColors.textSecondary,
                      fontFeatures: MoxtonType.figures,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
