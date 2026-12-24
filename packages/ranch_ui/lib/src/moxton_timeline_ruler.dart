import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'moxton_components.dart';
import 'moxton_haptics.dart';
import 'moxton_theme.dart';
import 'ranch_strings.dart';

/// 游标卡尺时间轴上的单个历史记录节点。
class MoxtonTimelineStop {
  const MoxtonTimelineStop({
    required this.id,
    required this.tickLabel,
    required this.headerLabel,
    required this.primaryValue,
    this.primaryUnit,
    this.detailText,
    this.activityLevel = 0.5,
  });

  final String id;
  final String tickLabel;
  final String headerLabel;
  final String primaryValue;
  final String? primaryUnit;
  final String? detailText;
  final double activityLevel;
}

/// 游标卡尺磁吸滚动物理：松手后自然减速并精准吸附至最近刻度，减弱动画下零过冲。
class _CaliperSnapScrollPhysics extends ScrollPhysics {
  const _CaliperSnapScrollPhysics({
    required this.itemExtent,
    required this.reducedMotion,
    super.parent,
  });

  final double itemExtent;
  final bool reducedMotion;

  @override
  _CaliperSnapScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      _CaliperSnapScrollPhysics(
        itemExtent: itemExtent,
        reducedMotion: reducedMotion,
        parent: buildParent(ancestor),
      );

  double _targetPixels(ScrollMetrics position, double velocity) {
    final maxPixels = position.maxScrollExtent;
    if (itemExtent <= 0 || maxPixels <= 0) return 0;
    final currentPage = position.pixels / itemExtent;
    final projected = reducedMotion
        ? currentPage.roundToDouble()
        : (currentPage + (velocity / (itemExtent * 8.0)).clamp(-3.0, 3.0))
              .roundToDouble();
    return (projected * itemExtent).clamp(0.0, maxPixels);
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    if ((velocity <= 0.0 && position.pixels <= position.minScrollExtent) ||
        (velocity >= 0.0 && position.pixels >= position.maxScrollExtent)) {
      return super.createBallisticSimulation(position, velocity);
    }
    final tolerance = toleranceFor(position);
    final target = _targetPixels(position, velocity);
    if ((target - position.pixels).abs() < tolerance.distance &&
        velocity.abs() < tolerance.velocity) {
      return null;
    }
    final spring = reducedMotion
        ? const SpringDescription(mass: 1.0, stiffness: 600.0, damping: 50.0)
        : const SpringDescription(mass: 1.0, stiffness: 320.0, damping: 32.0);
    return ScrollSpringSimulation(
      spring,
      position.pixels,
      target,
      reducedMotion ? 0.0 : velocity,
      tolerance: tolerance,
    );
  }

  @override
  bool get allowImplicitScrolling => false;
}

/// 高精度游标卡尺式历史时间轴回溯控件（借鉴 OpenUI Shots 1827，去除多余景深特效）：
/// - 中心固定品牌橙游标指针 + 5 等分细刻度标尺 + 活跃度刻度条
/// - 横向滑动惯性吸附 + 2D 平滑刻度/数字缩放节奏（reduced motion 下关闭缩放与过冲）
/// - 提供上一条/下一条 48dp 步进按钮与方向键替代，适配 1.3x 字体缩放与旋转重算锚点
class MoxtonTimelineRuler extends StatefulWidget {
  const MoxtonTimelineRuler({
    required this.stops,
    required this.selectedIndex,
    required this.onSelected,
    this.onPreviewChanged,
    this.title,
    this.trailingAction,
    this.itemExtent = 58.0,
    super.key,
  });

  final List<MoxtonTimelineStop> stops;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final ValueChanged<int>? onPreviewChanged;
  final String? title;
  final Widget? trailingAction;
  final double itemExtent;

  @override
  State<MoxtonTimelineRuler> createState() => _MoxtonTimelineRulerState();
}

class _MoxtonTimelineRulerState extends State<MoxtonTimelineRuler> {
  late final ScrollController _scrollController = ScrollController();
  final FocusNode _focusNode = FocusNode();
  late int _previewIndex = _clampedSelected;
  double _lastExtent = 58.0;
  bool _programmaticScroll = false;

  int get _clampedSelected => widget.stops.isEmpty
      ? 0
      : widget.selectedIndex.clamp(0, widget.stops.length - 1);

  double _effectiveExtent(BuildContext context) {
    final scaled = MediaQuery.textScalerOf(context).scale(14);
    return scaled > 16 ? math.max(widget.itemExtent, 70.0) : widget.itemExtent;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncScrollToIndex(_clampedSelected, animate: false);
    });
  }

  @override
  void didUpdateWidget(covariant MoxtonTimelineRuler oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = _clampedSelected;
    if (next != _previewIndex ||
        widget.stops.length != oldWidget.stops.length) {
      _previewIndex = next;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _syncScrollToIndex(
            next,
            animate:
                widget.stops.length == oldWidget.stops.length &&
                !MediaQuery.disableAnimationsOf(context),
          );
        }
      });
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _syncScrollToIndex(int index, {required bool animate}) {
    if (!_scrollController.hasClients || widget.stops.isEmpty) return;
    final target = (index * _lastExtent).clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );
    if ((_scrollController.offset - target).abs() < 0.5) return;
    if (!animate || MediaQuery.disableAnimationsOf(context)) {
      _programmaticScroll = true;
      _scrollController.jumpTo(target);
      _programmaticScroll = false;
      return;
    }
    _programmaticScroll = true;
    _scrollController
        .animateTo(
          target,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() => _programmaticScroll = false);
  }

  void _selectIndex(int index) {
    if (widget.stops.isEmpty) return;
    if (!_focusNode.hasFocus) {
      _focusNode.requestFocus();
    }
    final clamped = index.clamp(0, widget.stops.length - 1);
    if (clamped != _previewIndex) {
      setState(() => _previewIndex = clamped);
      MoxtonHaptics.selection();
    }
    _syncScrollToIndex(
      clamped,
      animate: !MediaQuery.disableAnimationsOf(context),
    );
    widget.onSelected(clamped);
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (widget.stops.isEmpty || _lastExtent <= 0) return false;
    final nearest = (notification.metrics.pixels / _lastExtent).round().clamp(
      0,
      widget.stops.length - 1,
    );
    if (notification is ScrollUpdateNotification && !_programmaticScroll) {
      if (nearest != _previewIndex) {
        setState(() => _previewIndex = nearest);
        MoxtonHaptics.selection();
        widget.onPreviewChanged?.call(nearest);
      }
    } else if (notification is ScrollEndNotification && !_programmaticScroll) {
      if (nearest != _previewIndex) {
        setState(() => _previewIndex = nearest);
      }
      if (nearest != _clampedSelected) {
        widget.onSelected(nearest);
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.stops.isEmpty) return const SizedBox.shrink();
    final strings = RanchStrings.of(context);
    final text = Theme.of(context).textTheme;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final extent = _effectiveExtent(context);
    if ((extent - _lastExtent).abs() > 0.1) {
      _lastExtent = extent;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncScrollToIndex(_previewIndex, animate: false);
      });
    }
    final activeStop =
        widget.stops[_previewIndex.clamp(0, widget.stops.length - 1)];

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _selectIndex(_previewIndex - 1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _selectIndex(_previewIndex + 1),
      },
      child: Focus(
        focusNode: _focusNode,
        canRequestFocus: true,
        child: MoxtonCard(
          backgroundColor: MoxtonColors.surface,
          padding: const EdgeInsets.fromLTRB(
            MoxtonSpacing.card,
            MoxtonSpacing.tight,
            MoxtonSpacing.card,
            MoxtonSpacing.tight,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.title != null || widget.trailingAction != null) ...[
                Row(
                  children: [
                    if (widget.title != null)
                      Expanded(
                        child: Text(
                          widget.title!,
                          style: text.labelLarge?.copyWith(
                            color: MoxtonColors.textSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    if (widget.trailingAction != null) widget.trailingAction!,
                  ],
                ),
                const SizedBox(height: MoxtonSpacing.inline),
              ],
              Row(
                children: [
                  IconButton(
                    tooltip: strings.text('timelinePrevStop'),
                    onPressed: _previewIndex > 0
                        ? () => _selectIndex(_previewIndex - 1)
                        : null,
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            activeStop.headerLabel,
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.labelMedium?.copyWith(
                              color: MoxtonColors.textSecondary,
                              fontFeatures: MoxtonType.figures,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Flexible(
                                child: MoxtonMeasurement(
                                  activeStop.primaryValue,
                                  unit: activeStop.primaryUnit,
                                ),
                              ),
                              if (activeStop.detailText != null &&
                                  activeStop.detailText!.isNotEmpty) ...[
                                const SizedBox(width: MoxtonSpacing.iconGap),
                                Flexible(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: MoxtonSpacing.iconGap,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: MoxtonColors.surfaceRaised,
                                      borderRadius: BorderRadius.circular(
                                        MoxtonRadius.pill,
                                      ),
                                      border: Border.all(
                                        color: MoxtonColors.border,
                                      ),
                                    ),
                                    child: Text(
                                      activeStop.detailText!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: text.labelSmall?.copyWith(
                                        fontFeatures: MoxtonType.figures,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: strings.text('timelineNextStop'),
                    onPressed: _previewIndex < widget.stops.length - 1
                        ? () => _selectIndex(_previewIndex + 1)
                        : null,
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                ],
              ),
              const SizedBox(height: MoxtonSpacing.iconGap),
              SizedBox(
                height: 76,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final sidePad = math.max(
                      0.0,
                      (constraints.maxWidth - extent) / 2,
                    );
                    return Container(
                      decoration: BoxDecoration(
                        color: MoxtonColors.surfaceRaised,
                        borderRadius: BorderRadius.circular(
                          MoxtonRadius.control,
                        ),
                        border: Border.all(color: MoxtonColors.border),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          NotificationListener<ScrollNotification>(
                            onNotification: _handleScrollNotification,
                            child: AnimatedBuilder(
                              animation: _scrollController,
                              builder: (context, _) {
                                final offset = _scrollController.hasClients
                                    ? _scrollController.offset
                                    : _previewIndex * extent;
                                final continuousIndex = extent > 0
                                    ? (offset / extent).clamp(
                                        0.0,
                                        math.max(
                                          0.0,
                                          (widget.stops.length - 1).toDouble(),
                                        ),
                                      )
                                    : 0.0;
                                return ListView.builder(
                                  controller: _scrollController,
                                  scrollDirection: Axis.horizontal,
                                  itemExtent: extent,
                                  padding: EdgeInsets.symmetric(
                                    horizontal: sidePad,
                                  ),
                                  physics: _CaliperSnapScrollPhysics(
                                    itemExtent: extent,
                                    reducedMotion: reduced,
                                  ),
                                  itemCount: widget.stops.length,
                                  itemBuilder: (context, index) {
                                    final stop = widget.stops[index];
                                    final proximity = reduced
                                        ? (index == _previewIndex ? 1.0 : 0.0)
                                        : (1.0 -
                                                  (index - continuousIndex)
                                                      .abs())
                                              .clamp(0.0, 1.0);
                                    return _CaliperTickCell(
                                      stop: stop,
                                      proximity: proximity,
                                      reducedMotion: reduced,
                                      hasPrev: index > 0,
                                      hasNext: index < widget.stops.length - 1,
                                      onTap: () => _selectIndex(index),
                                    );
                                  },
                                );
                              },
                            ),
                          ),
                          // 固定中心游标卡尺指示针（不拦截滚动手势）。
                          const IgnorePointer(
                            child: CustomPaint(painter: _CenterNeedlePainter()),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CaliperTickCell extends StatelessWidget {
  const _CaliperTickCell({
    required this.stop,
    required this.proximity,
    required this.reducedMotion,
    required this.hasPrev,
    required this.hasNext,
    required this.onTap,
  });

  final MoxtonTimelineStop stop;
  final double proximity;
  final bool reducedMotion;
  final bool hasPrev;
  final bool hasNext;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scale = reducedMotion ? 1.0 : (1.0 + 0.16 * proximity);
    final labelColor =
        Color.lerp(
          MoxtonColors.textMuted,
          MoxtonColors.textPrimary,
          proximity,
        ) ??
        MoxtonColors.textPrimary;
    return Semantics(
      button: true,
      selected: proximity > 0.7,
      label: '${stop.headerLabel} ${stop.primaryValue}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Expanded(
              child: CustomPaint(
                painter: _CaliperTickPainter(
                  proximity: proximity,
                  activityLevel: stop.activityLevel.clamp(0.0, 1.0),
                  hasPrev: hasPrev,
                  hasNext: hasNext,
                ),
                size: Size.infinite,
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Transform.scale(
                scale: scale,
                child: Text(
                  stop.tickLabel,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.fade,
                  style: MoxtonType.axis.copyWith(
                    color: labelColor,
                    fontWeight: proximity > 0.6
                        ? FontWeight.w700
                        : FontWeight.w500,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CaliperTickPainter extends CustomPainter {
  const _CaliperTickPainter({
    required this.proximity,
    required this.activityLevel,
    required this.hasPrev,
    required this.hasNext,
  });

  final double proximity;
  final double activityLevel;
  final bool hasPrev;
  final bool hasNext;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final baselineY = size.height - 4;

    // 1. 顶部活跃度小柱条（克制品牌橙语义，替代原案例绿色块）。
    final barHeight = 4.0 + 10.0 * activityLevel;
    final barColor = Color.lerp(
      MoxtonColors.border,
      MoxtonColors.accentBright,
      0.22 + 0.78 * proximity,
    )!;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(cx, 10 + (14 - barHeight) / 2),
          width: 4.0 + 2.0 * proximity,
          height: barHeight,
        ),
        const Radius.circular(2),
      ),
      Paint()..color = barColor,
    );

    // 2. 主游标刻度线（接近中心时平滑伸长加亮）。
    final majorHeight = 11.0 + 9.0 * proximity;
    final majorColor = Color.lerp(
      MoxtonColors.textMuted,
      MoxtonColors.accentBright,
      proximity,
    )!;
    canvas.drawLine(
      Offset(cx, baselineY - majorHeight),
      Offset(cx, baselineY),
      Paint()
        ..color = majorColor
        ..strokeWidth = 1.2 + 0.8 * proximity
        ..strokeCap = StrokeCap.round,
    );

    // 3. 5 等分细游标副刻度（位于相邻主刻度之间）。
    final minorPaint = Paint()
      ..color = MoxtonColors.border
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round;
    if (hasNext) {
      for (var step = 1; step <= 2; step++) {
        final mx = cx + (size.width * step / 5);
        canvas.drawLine(
          Offset(mx, baselineY - 6.0),
          Offset(mx, baselineY),
          minorPaint,
        );
      }
    }
    if (hasPrev) {
      for (var step = 1; step <= 2; step++) {
        final mx = cx - (size.width * step / 5);
        canvas.drawLine(
          Offset(mx, baselineY - 6.0),
          Offset(mx, baselineY),
          minorPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_CaliperTickPainter oldDelegate) =>
      oldDelegate.proximity != proximity ||
      oldDelegate.activityLevel != activityLevel ||
      oldDelegate.hasPrev != hasPrev ||
      oldDelegate.hasNext != hasNext;
}

class _CenterNeedlePainter extends CustomPainter {
  const _CenterNeedlePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final paint = Paint()
      ..color = MoxtonColors.accentBright
      ..style = PaintingStyle.fill;

    // 顶部倒三角精密游标卡口。
    final notch = Path()
      ..moveTo(cx - 5, 0)
      ..lineTo(cx + 5, 0)
      ..lineTo(cx, 6)
      ..close();
    canvas.drawPath(notch, paint);

    // 中心竖直基准游标线。
    canvas.drawLine(
      Offset(cx, 5),
      Offset(cx, size.height - 22),
      Paint()
        ..color = MoxtonColors.accentBright.withValues(alpha: 0.72)
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_CenterNeedlePainter oldDelegate) => false;
}
