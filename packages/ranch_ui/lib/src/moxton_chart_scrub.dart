import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import 'moxton_components.dart';
import 'moxton_haptics.dart';
import 'moxton_theme.dart';
import 'moxton_transitions.dart';
import 'ranch_strings.dart';

/// 图表下方联动明细条的单格数据。
class MoxtonChartMetricDetail {
  const MoxtonChartMetricDetail({
    required this.label,
    required this.value,
    this.unit,
    this.highlight = false,
  });

  final String label;
  final String value;
  final String? unit;
  final bool highlight;
}

/// 图表单个分箱（或静息总览态）的联动展示数据。
class MoxtonChartBinMeta {
  const MoxtonChartBinMeta({
    required this.rangeLabel,
    required this.primaryValue,
    this.primaryUnit,
    this.details = const <MoxtonChartMetricDetail>[],
  });

  final String rangeLabel;
  final String primaryValue;
  final String? primaryUnit;
  final List<MoxtonChartMetricDetail> details;
}

/// 高密度（31 / 256 档）图表吸附与中途反向拖动回退算法（纯函数便于单测）。
abstract final class MoxtonChartScrubMath {
  /// 将指针水平坐标映射到目标柱索引；高密度图启用对称迟滞防止手指微颤跳变。
  static int indexForDx({
    required double localX,
    required double plotLeft,
    required double plotWidth,
    required int itemCount,
    int? previousIndex,
    double hysteresis = 0.16,
  }) {
    if (itemCount <= 1 || plotWidth <= 0) return 0;
    final clampedX = (localX - plotLeft).clamp(0.0, plotWidth);
    final raw = (clampedX / plotWidth) * itemCount;
    final candidate = raw.floor().clamp(0, itemCount - 1);
    if (previousIndex == null ||
        itemCount < 64 ||
        previousIndex < 0 ||
        previousIndex >= itemCount ||
        candidate == previousIndex) {
      return candidate;
    }
    final clampedHysteresis = hysteresis.clamp(0.0, 0.45);
    final lowerBound = previousIndex - clampedHysteresis;
    final upperBound = previousIndex + 1.0 + clampedHysteresis;
    if (raw > lowerBound && raw < upperBound) {
      return previousIndex;
    }
    return candidate;
  }

  /// 中途反向拖动回退判定：拖出一定距离后再折返至起点取消带内松手，回退到拖动前状态。
  static bool shouldRollbackOnRelease({
    required double startX,
    required double currentX,
    required double peakExcursion,
    double cancelRadius = 14.0,
  }) {
    final finalDistance = (currentX - startX).abs();
    return peakExcursion >= cancelRadius * 1.5 && finalDistance <= cancelRadius;
  }

  /// 某个柱中心在绘图区宽度内的归一化水平位置（0..1）。
  static double centerFractionForIndex(int index, int itemCount) {
    if (itemCount <= 0) return 0.5;
    return (index.clamp(0, itemCount - 1) + 0.5) / itemCount;
  }
}

/// 精密仪器柱状图查点交互容器（借鉴 OpenUI Shots 0888 + Shots 1614）：
/// - 顶部主数值锚点 + 键盘/步进按钮替代（>= 48dp）
/// - 绘图区竖直指示线弹簧吸附（reduced motion 下无过冲直接贴合）
/// - 横向防误触死区 + 中途反向拖动回退
/// - 底部等宽数字明细条同步刷新
class MoxtonChartScrubFrame extends StatefulWidget {
  const MoxtonChartScrubFrame({
    required this.itemCount,
    required this.binBuilder,
    required this.restingSummary,
    required this.chartBuilder,
    required this.plotLeftInset,
    this.plotRightInset = 0,
    this.plotTopInset = MoxtonSpacing.regular,
    this.plotBottomInset = 24,
    this.plotHeight,
    this.onSelectionChanged,
    super.key,
  });

  final int itemCount;
  final MoxtonChartBinMeta Function(int index) binBuilder;
  final MoxtonChartBinMeta restingSummary;
  final Widget Function(
    BuildContext context,
    int? activeIndex,
    bool isScrubbing,
  )
  chartBuilder;
  final double plotLeftInset;
  final double plotRightInset;
  final double plotTopInset;
  final double plotBottomInset;
  final double? plotHeight;
  final ValueChanged<int?>? onSelectionChanged;

  @override
  State<MoxtonChartScrubFrame> createState() => _MoxtonChartScrubFrameState();
}

class _MoxtonChartScrubFrameState extends State<MoxtonChartScrubFrame>
    with SingleTickerProviderStateMixin {
  static const _dragDeadzonePx = 6.0;
  static const _verticalCancelPx = 64.0;
  static const _rollbackRadiusPx = 14.0;
  static const _snapSpring = SpringDescription(
    mass: 1.0,
    stiffness: 460.0,
    damping: 26.0,
  );

  late final AnimationController _indicatorFraction;
  final FocusNode _focusNode = FocusNode();

  int? _committedIndex;
  int? _previewIndex;
  int? _originIndex;
  bool _isScrubbing = false;
  bool _dragEngaged = false;
  bool _verticalRollback = false;
  double _dragStartX = 0;
  double _dragStartY = 0;
  double _lastDragX = 0;
  double _peakExcursion = 0;
  DateTime _lastHapticAt = DateTime.fromMillisecondsSinceEpoch(0);

  int? get _displayIndex => _isScrubbing ? _previewIndex : _committedIndex;

  @override
  void initState() {
    super.initState();
    _indicatorFraction = AnimationController.unbounded(vsync: this, value: 0.5);
  }

  @override
  void didUpdateWidget(covariant MoxtonChartScrubFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.itemCount != oldWidget.itemCount) {
      if (_committedIndex != null && _committedIndex! >= widget.itemCount) {
        _committedIndex = widget.itemCount > 0 ? widget.itemCount - 1 : null;
      }
      if (_previewIndex != null && _previewIndex! >= widget.itemCount) {
        _previewIndex = widget.itemCount > 0 ? widget.itemCount - 1 : null;
      }
    }
  }

  @override
  void dispose() {
    _indicatorFraction.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _animateIndicatorTo(int? index, {bool snapDirect = false}) {
    if (index == null || widget.itemCount <= 0) return;
    final target = MoxtonChartScrubMath.centerFractionForIndex(
      index,
      widget.itemCount,
    );
    final reduced =
        mounted && MediaQuery.maybeDisableAnimationsOf(context) == true;
    if (reduced || snapDirect) {
      _indicatorFraction.stop();
      _indicatorFraction.value = target;
      return;
    }
    final velocity = _indicatorFraction.velocity.clamp(-4.0, 4.0);
    final simulation = SpringSimulation(
      _snapSpring,
      _indicatorFraction.value,
      target,
      velocity,
    );
    _indicatorFraction.animateWith(simulation);
  }

  void _emitHapticIfNeeded() {
    final now = DateTime.now();
    final minGap = widget.itemCount >= 64
        ? const Duration(milliseconds: 36)
        : const Duration(milliseconds: 14);
    if (now.difference(_lastHapticAt) >= minGap) {
      _lastHapticAt = now;
      MoxtonHaptics.selection();
    }
  }

  void _commitSelection(int? index, {bool fromStepper = false}) {
    final normalized = index == null || widget.itemCount <= 0
        ? null
        : index.clamp(0, widget.itemCount - 1);
    final hadActive = _displayIndex != null;
    setState(() {
      _committedIndex = normalized;
      _previewIndex = normalized;
      _isScrubbing = false;
      _dragEngaged = false;
      _verticalRollback = false;
    });
    if (normalized != null) {
      _animateIndicatorTo(normalized, snapDirect: !hadActive && !fromStepper);
      _emitHapticIfNeeded();
    }
    widget.onSelectionChanged?.call(normalized);
  }

  void _stepBy(int delta) {
    if (widget.itemCount <= 0) return;
    if (!_focusNode.hasFocus) {
      _focusNode.requestFocus();
    }
    final current = _committedIndex;
    final next = current == null
        ? (delta > 0 ? 0 : widget.itemCount - 1)
        : (current + delta).clamp(0, widget.itemCount - 1);
    _commitSelection(next, fromStepper: true);
  }

  double _plotWidthFor(double totalWidth) =>
      (totalWidth - widget.plotLeftInset - widget.plotRightInset).clamp(
        1.0,
        double.infinity,
      );

  void _handleTapUp(TapUpDetails details, double totalWidth) {
    if (widget.itemCount <= 0) return;
    final plotWidth = _plotWidthFor(totalWidth);
    final target = MoxtonChartScrubMath.indexForDx(
      localX: details.localPosition.dx,
      plotLeft: widget.plotLeftInset,
      plotWidth: plotWidth,
      itemCount: widget.itemCount,
    );
    _commitSelection(target);
  }

  void _handleHorizontalDragDown(DragDownDetails details) {
    if (widget.itemCount <= 0) return;
    _originIndex = _committedIndex;
    _previewIndex = _committedIndex;
    _dragStartX = details.localPosition.dx;
    _dragStartY = details.localPosition.dy;
    _lastDragX = _dragStartX;
    _peakExcursion = 0;
    _dragEngaged = false;
    _verticalRollback = false;
  }

  void _handleHorizontalDragStart(DragStartDetails details, double totalWidth) {
    if (widget.itemCount <= 0) return;
    _handleScrubMove(
      details.localPosition.dx,
      details.localPosition.dy,
      totalWidth,
    );
  }

  void _handleHorizontalDragUpdate(
    DragUpdateDetails details,
    double totalWidth,
  ) {
    if (widget.itemCount <= 0) return;
    _handleScrubMove(
      details.localPosition.dx,
      details.localPosition.dy,
      totalWidth,
    );
  }

  void _handleScrubMove(double x, double y, double totalWidth) {
    _lastDragX = x;
    final dx = (x - _dragStartX).abs();
    final dy = (y - _dragStartY).abs();

    if (!_dragEngaged) {
      if (dx < _dragDeadzonePx || dx < dy * 0.8) {
        return;
      }
      _dragEngaged = true;
      _isScrubbing = true;
    }

    _peakExcursion = math.max(_peakExcursion, dx);
    if (dy > _verticalCancelPx) {
      if (!_verticalRollback || _previewIndex != _originIndex) {
        setState(() {
          _verticalRollback = true;
          _previewIndex = _originIndex;
        });
        _animateIndicatorTo(_originIndex);
      }
      return;
    }

    final plotWidth = _plotWidthFor(totalWidth);
    final next = MoxtonChartScrubMath.indexForDx(
      localX: x,
      plotLeft: widget.plotLeftInset,
      plotWidth: plotWidth,
      itemCount: widget.itemCount,
      previousIndex: _previewIndex,
    );
    final firstReveal = _previewIndex == null;
    if (next != _previewIndex || _verticalRollback || !_isScrubbing) {
      setState(() {
        _isScrubbing = true;
        _verticalRollback = false;
        _previewIndex = next;
      });
      _animateIndicatorTo(next, snapDirect: firstReveal);
      _emitHapticIfNeeded();
    } else if (_dragEngaged) {
      setState(() => _isScrubbing = true);
    }
  }

  void _handleHorizontalDragEnd(DragEndDetails details) {
    if (!_dragEngaged) {
      _resetDragTracking();
      return;
    }
    final reversedToOrigin = MoxtonChartScrubMath.shouldRollbackOnRelease(
      startX: _dragStartX,
      currentX: _lastDragX,
      peakExcursion: _peakExcursion,
      cancelRadius: _rollbackRadiusPx,
    );
    if (_verticalRollback || reversedToOrigin) {
      _rollbackToOrigin();
      return;
    }
    _commitSelection(_previewIndex);
  }

  void _handleHorizontalDragCancel() {
    if (_dragEngaged) {
      _rollbackToOrigin();
    } else {
      _resetDragTracking();
    }
  }

  void _rollbackToOrigin() {
    final target = _originIndex;
    setState(() {
      _committedIndex = target;
      _previewIndex = target;
      _isScrubbing = false;
      _dragEngaged = false;
      _verticalRollback = false;
    });
    _animateIndicatorTo(target);
    widget.onSelectionChanged?.call(target);
  }

  void _resetDragTracking() {
    _isScrubbing = false;
    _dragEngaged = false;
    _verticalRollback = false;
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    final activeIndex = _displayIndex;
    final hasSelection = activeIndex != null && widget.itemCount > 0;
    final meta = hasSelection
        ? widget.binBuilder(activeIndex)
        : widget.restingSummary;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _stepBy(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _stepBy(1),
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_committedIndex != null) _commitSelection(null);
        },
      },
      child: Focus(
        focusNode: _focusNode,
        canRequestFocus: true,
        child: LayoutBuilder(
          builder: (context, outerConstraints) {
            final boundedHeight = outerConstraints.hasBoundedHeight;
            final compactVertical =
                boundedHeight && outerConstraints.maxHeight < 250;
            final showDetails =
                meta.details.isNotEmpty &&
                (!boundedHeight || outerConstraints.maxHeight >= 220);

            Widget buildPlot() => LayoutBuilder(
              builder: (context, plotConstraints) {
                final totalWidth = plotConstraints.maxWidth;
                final plotWidth = _plotWidthFor(totalWidth);
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (details) => _handleTapUp(details, totalWidth),
                  onHorizontalDragDown: _handleHorizontalDragDown,
                  onHorizontalDragStart: (details) =>
                      _handleHorizontalDragStart(details, totalWidth),
                  onHorizontalDragUpdate: (details) =>
                      _handleHorizontalDragUpdate(details, totalWidth),
                  onHorizontalDragEnd: _handleHorizontalDragEnd,
                  onHorizontalDragCancel: _handleHorizontalDragCancel,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      widget.chartBuilder(context, activeIndex, _isScrubbing),
                      if (hasSelection)
                        IgnorePointer(
                          child: AnimatedBuilder(
                            animation: _indicatorFraction,
                            builder: (context, _) {
                              final fraction = _indicatorFraction.value.clamp(
                                0.0,
                                1.0,
                              );
                              final x =
                                  widget.plotLeftInset + fraction * plotWidth;
                              return CustomPaint(
                                painter: _ScrubIndicatorPainter(
                                  x: x,
                                  top: widget.plotTopInset,
                                  bottomInset: widget.plotBottomInset,
                                  plotLeft: widget.plotLeftInset,
                                  plotRight: widget.plotLeftInset + plotWidth,
                                  label: meta.rangeLabel,
                                  textDirection: Directionality.of(context),
                                  textScaler: MediaQuery.textScalerOf(context),
                                ),
                              );
                            },
                          ),
                        ),
                    ],
                  ),
                );
              },
            );

            return Column(
              mainAxisSize: boundedHeight ? MainAxisSize.max : MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ScrubHeaderBar(
                  meta: meta,
                  hasSelection: hasSelection,
                  compact: compactVertical,
                  strings: strings,
                  canStepPrev:
                      widget.itemCount > 0 &&
                      (_committedIndex == null || _committedIndex! > 0),
                  canStepNext:
                      widget.itemCount > 0 &&
                      (_committedIndex == null ||
                          _committedIndex! < widget.itemCount - 1),
                  onStepPrev: () => _stepBy(-1),
                  onStepNext: () => _stepBy(1),
                  onClear: hasSelection ? () => _commitSelection(null) : null,
                ),
                if (boundedHeight)
                  Expanded(child: buildPlot())
                else
                  SizedBox(
                    height: widget.plotHeight ?? 184,
                    child: buildPlot(),
                  ),
                if (showDetails) ...[
                  SizedBox(
                    height: compactVertical
                        ? MoxtonSpacing.inline
                        : MoxtonSpacing.iconGap,
                  ),
                  _ScrubDetailStrip(
                    details: meta.details,
                    active: hasSelection,
                    compact: compactVertical,
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ScrubHeaderBar extends StatelessWidget {
  const _ScrubHeaderBar({
    required this.meta,
    required this.hasSelection,
    required this.compact,
    required this.strings,
    required this.canStepPrev,
    required this.canStepNext,
    required this.onStepPrev,
    required this.onStepNext,
    this.onClear,
  });

  final MoxtonChartBinMeta meta;
  final bool hasSelection;
  final bool compact;
  final RanchStrings strings;
  final bool canStepPrev;
  final bool canStepNext;
  final VoidCallback onStepPrev;
  final VoidCallback onStepNext;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final duration = moxtonDuration(context);
    final readout = Semantics(
      liveRegion: hasSelection,
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: Curves.easeOutCubic,
        layoutBuilder: (current, previous) => Stack(
          alignment: AlignmentDirectional.centerStart,
          children: [
            for (final old in previous)
              IgnorePointer(child: ExcludeSemantics(child: old)),
            ?current,
          ],
        ),
        child: Column(
          key: ValueKey(
            '${hasSelection}_${meta.rangeLabel}_${meta.primaryValue}',
          ),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: MoxtonMeasurement(
                    meta.primaryValue,
                    unit: meta.primaryUnit,
                  ),
                ),
                const SizedBox(width: MoxtonSpacing.iconGap),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: MoxtonSpacing.iconGap,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: hasSelection
                        ? MoxtonColors.surfaceSelected
                        : MoxtonColors.surfaceRaised,
                    borderRadius: BorderRadius.circular(MoxtonRadius.pill),
                    border: Border.all(
                      color: hasSelection
                          ? MoxtonColors.accent
                          : MoxtonColors.border,
                    ),
                  ),
                  child: Text(
                    meta.rangeLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.labelSmall?.copyWith(
                      color: hasSelection
                          ? MoxtonColors.accentBright
                          : MoxtonColors.textSecondary,
                      fontFeatures: MoxtonType.figures,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            if (!compact && !hasSelection)
              Text(
                strings.text('chartScrubHint'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.labelSmall?.copyWith(color: MoxtonColors.textMuted),
              ),
          ],
        ),
      ),
    );

    final controls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: strings.text('chartScrubPrevBin'),
          visualDensity: compact
              ? VisualDensity.compact
              : VisualDensity.standard,
          onPressed: canStepPrev ? onStepPrev : null,
          icon: const Icon(Icons.chevron_left_rounded),
        ),
        IconButton(
          tooltip: strings.text('chartScrubNextBin'),
          visualDensity: compact
              ? VisualDensity.compact
              : VisualDensity.standard,
          onPressed: canStepNext ? onStepNext : null,
          icon: const Icon(Icons.chevron_right_rounded),
        ),
        if (onClear != null)
          IconButton(
            tooltip: strings.text('chartScrubReset'),
            visualDensity: compact
                ? VisualDensity.compact
                : VisualDensity.standard,
            onPressed: onClear,
            icon: const Icon(
              Icons.close_rounded,
              size: MoxtonIconSize.regular,
              color: MoxtonColors.textSecondary,
            ),
          ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wrapRow =
            constraints.maxWidth < 290 ||
            MediaQuery.textScalerOf(context).scale(15) > 20;
        if (wrapRow) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              readout,
              Align(alignment: AlignmentDirectional.centerEnd, child: controls),
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: readout),
            controls,
          ],
        );
      },
    );
  }
}

class _ScrubDetailStrip extends StatelessWidget {
  const _ScrubDetailStrip({
    required this.details,
    required this.active,
    required this.compact,
  });

  final List<MoxtonChartMetricDetail> details;
  final bool active;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: MoxtonSpacing.tight,
        vertical: compact ? MoxtonSpacing.inline : MoxtonSpacing.iconGap,
      ),
      decoration: BoxDecoration(
        color: MoxtonColors.surfaceRaised,
        borderRadius: BorderRadius.circular(MoxtonRadius.control),
        border: Border.all(
          color: active
              ? MoxtonColors.accent.withValues(alpha: 0.45)
              : MoxtonColors.border,
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final columns = constraints.maxWidth < 260 ? 2 : details.length;
          final cellWidth =
              (constraints.maxWidth - (columns - 1) * MoxtonSpacing.iconGap) /
              columns;
          return Wrap(
            spacing: MoxtonSpacing.iconGap,
            runSpacing: MoxtonSpacing.inline,
            children: [
              for (final detail in details)
                SizedBox(
                  width: cellWidth,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        detail.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.labelSmall,
                      ),
                      const SizedBox(height: 2),
                      Text.rich(
                        TextSpan(
                          text: detail.value,
                          children: [
                            if (detail.unit != null)
                              TextSpan(
                                text: ' ${detail.unit}',
                                style: text.labelSmall,
                              ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.labelLarge?.copyWith(
                          fontFeatures: MoxtonType.figures,
                          color: detail.highlight
                              ? MoxtonColors.accentBright
                              : MoxtonColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _ScrubIndicatorPainter extends CustomPainter {
  const _ScrubIndicatorPainter({
    required this.x,
    required this.top,
    required this.bottomInset,
    required this.plotLeft,
    required this.plotRight,
    required this.label,
    required this.textDirection,
    required this.textScaler,
  });

  final double x;
  final double top;
  final double bottomInset;
  final double plotLeft;
  final double plotRight;
  final String label;
  final TextDirection textDirection;
  final TextScaler textScaler;

  @override
  void paint(Canvas canvas, Size size) {
    final lineBottom = math.max(top, size.height - bottomInset);
    final lineTop = math.min(top + 20, lineBottom);
    final clampedX = x.clamp(plotLeft, plotRight);

    // 1. 竖直吸附指示线（品牌橙细实线）。
    canvas.drawLine(
      Offset(clampedX, lineTop),
      Offset(clampedX, lineBottom),
      Paint()
        ..color = MoxtonColors.accentBright
        ..strokeWidth = 1.5,
    );

    // 2. 顶部锚点圆点。
    canvas.drawCircle(
      Offset(clampedX, lineTop),
      4.5,
      Paint()..color = MoxtonColors.canvas,
    );
    canvas.drawCircle(
      Offset(clampedX, lineTop),
      3.0,
      Paint()..color = MoxtonColors.accentBright,
    );

    // 3. 紧贴顶部的轻量炭黑胶囊标签（水平边界防溢出裁切）。
    final textPainter = TextPainter(
      text: TextSpan(
        text: label,
        style: MoxtonType.axis.copyWith(
          color: MoxtonColors.textPrimary,
          fontWeight: FontWeight.w600,
        ),
      ),
      maxLines: 1,
      textDirection: textDirection,
      textScaler: textScaler,
    )..layout();
    const padH = 8.0;
    const padV = 2.0;
    final pillW = textPainter.width + padH * 2;
    final pillH = textPainter.height + padV * 2;
    final minLeft = plotLeft;
    final maxLeft = math.max(minLeft, plotRight - pillW);
    final pillLeft = (clampedX - pillW / 2).clamp(minLeft, maxLeft);
    final pillTop = math.max(0.0, lineTop - pillH - 4);
    final pillRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(pillLeft, pillTop, pillW, pillH),
      const Radius.circular(MoxtonRadius.pill),
    );
    canvas.drawRRect(pillRect, Paint()..color = MoxtonColors.surfaceRaised);
    canvas.drawRRect(
      pillRect,
      Paint()
        ..color = MoxtonColors.accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
    textPainter.paint(canvas, Offset(pillLeft + padH, pillTop + padV));
    textPainter.dispose();
  }

  @override
  bool shouldRepaint(_ScrubIndicatorPainter oldDelegate) =>
      oldDelegate.x != x ||
      oldDelegate.label != label ||
      oldDelegate.plotLeft != plotLeft ||
      oldDelegate.plotRight != plotRight;
}
