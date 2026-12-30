import 'package:flutter/material.dart';

import 'moxton_components.dart';
import 'moxton_haptics.dart';
import 'moxton_theme.dart';

/// 聚合日程视图模式（借鉴 OpenUI Shots 0090 Timepage Slide to Calendar）。
enum MoxtonCalendarViewMode { timeline, month }

/// 横滑日程视图切换的吸附数学（无视差/无景深过冲）。
abstract final class MoxtonCalendarSlideMath {
  static MoxtonCalendarViewMode settleMode({
    required double progress,
    required double startProgress,
    required double velocityX,
    double velocityThreshold = 320.0,
    double deadband = 0.14,
  }) {
    if (velocityX >= velocityThreshold) return MoxtonCalendarViewMode.month;
    if (velocityX <= -velocityThreshold) return MoxtonCalendarViewMode.timeline;
    if ((progress - startProgress).abs() <= deadband) {
      return startProgress >= 0.5
          ? MoxtonCalendarViewMode.month
          : MoxtonCalendarViewMode.timeline;
    }
    return progress >= 0.5
        ? MoxtonCalendarViewMode.month
        : MoxtonCalendarViewMode.timeline;
  }
}

/// 顶部「日程轴 / 月视图」999 胶囊切换条，作为横滑手势的戴手套与键盘无障碍替代入口。
class MoxtonCalendarViewToggle extends StatelessWidget {
  const MoxtonCalendarViewToggle({
    required this.mode,
    required this.timelineLabel,
    required this.monthLabel,
    required this.onChanged,
    super.key,
  });

  final MoxtonCalendarViewMode mode;
  final String timelineLabel;
  final String monthLabel;
  final ValueChanged<MoxtonCalendarViewMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final duration = reduced
        ? Duration.zero
        : const Duration(milliseconds: 180);
    final isMonth = mode == MoxtonCalendarViewMode.month;

    return Container(
      constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: MoxtonColors.surfaceRaised,
        borderRadius: BorderRadius.circular(MoxtonRadius.control),
        border: Border.all(color: MoxtonColors.border),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final halfWidth = constraints.maxWidth / 2;
          return Stack(
            children: [
              Positioned.fill(
                child: AnimatedAlign(
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  alignment: isMonth
                      ? AlignmentDirectional.centerEnd
                      : AlignmentDirectional.centerStart,
                  child: Container(
                    width: halfWidth,
                    decoration: BoxDecoration(
                      color: MoxtonColors.surfaceSelected,
                      borderRadius: BorderRadius.circular(
                        MoxtonRadius.control - 2,
                      ),
                      border: Border.all(color: MoxtonColors.accent),
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: _ModeTab(
                      label: timelineLabel,
                      icon: Icons.view_agenda_outlined,
                      selected: !isMonth,
                      onTap: () {
                        if (isMonth) {
                          MoxtonHaptics.selection();
                          onChanged(MoxtonCalendarViewMode.timeline);
                        }
                      },
                    ),
                  ),
                  Expanded(
                    child: _ModeTab(
                      label: monthLabel,
                      icon: Icons.calendar_month_outlined,
                      selected: isMonth,
                      onTap: () {
                        if (!isMonth) {
                          MoxtonHaptics.selection();
                          onChanged(MoxtonCalendarViewMode.month);
                        }
                      },
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ModeTab extends StatelessWidget {
  const _ModeTab({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected
        ? MoxtonColors.accentBright
        : MoxtonColors.textSecondary;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(MoxtonRadius.pill),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: MoxtonSpacing.tight,
              vertical: MoxtonSpacing.iconGap,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: MoxtonIconSize.small, color: color),
                const SizedBox(width: MoxtonSpacing.inline),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: color,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 纵向按日卡片块 ↔ 月视图横滑跟手吸附容器（Shots 0090 骨架 + Moxton 深炭黑皮肤）：
/// - `progress = 0.0` 为按日时间轴卡片流，`progress = 1.0` 为紧凑月视图网格；
/// - 跟随水平拖拽实时滑动并在越过阈值或快滑时干脆吸附，短拖取消回原位；
/// - 严格关闭过度视差/景深/3D 旋转，隐藏视图套 `IgnorePointer` + `ExcludeSemantics` 防止穿透点击；
/// - `MediaQuery.disableAnimationsOf(context)` 下零位移动画直接切换。
class MoxtonCalendarSlideView extends StatefulWidget {
  const MoxtonCalendarSlideView({
    required this.mode,
    required this.onModeChanged,
    required this.timelineChild,
    required this.monthChild,
    super.key,
  });

  final MoxtonCalendarViewMode mode;
  final ValueChanged<MoxtonCalendarViewMode> onModeChanged;
  final Widget timelineChild;
  final Widget monthChild;

  @override
  State<MoxtonCalendarSlideView> createState() =>
      _MoxtonCalendarSlideViewState();
}

class _MoxtonCalendarSlideViewState extends State<MoxtonCalendarSlideView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: widget.mode == MoxtonCalendarViewMode.month ? 1.0 : 0.0,
    duration: const Duration(milliseconds: 220),
    reverseDuration: const Duration(milliseconds: 200),
  );
  double _dragStart = 0.0;
  double _viewportWidth = 360.0;

  @override
  void didUpdateWidget(covariant MoxtonCalendarSlideView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mode != widget.mode) {
      _animateToMode(widget.mode);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _animateToMode(MoxtonCalendarViewMode target) {
    final targetValue = target == MoxtonCalendarViewMode.month ? 1.0 : 0.0;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = targetValue;
    } else {
      _controller.animateTo(targetValue, curve: Curves.easeOutCubic);
    }
  }

  void _onDragStart(DragStartDetails details) {
    _dragStart = _controller.value;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final width = _viewportWidth.clamp(220.0, 800.0);
    _controller.value = (_controller.value + details.delta.dx / width).clamp(
      0.0,
      1.0,
    );
  }

  void _onDragEnd(DragEndDetails details) {
    final next = MoxtonCalendarSlideMath.settleMode(
      progress: _controller.value,
      startProgress: _dragStart,
      velocityX: details.primaryVelocity ?? 0.0,
    );
    if (next != widget.mode) {
      MoxtonHaptics.selection();
      widget.onModeChanged(next);
    }
    _animateToMode(next);
  }

  void _onDragCancel() {
    _animateToMode(widget.mode);
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth.isFinite && constraints.maxWidth > 0) {
          _viewportWidth = constraints.maxWidth;
        }
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragStart: _onDragStart,
          onHorizontalDragUpdate: _onDragUpdate,
          onHorizontalDragEnd: _onDragEnd,
          onHorizontalDragCancel: _onDragCancel,
          child: ClipRect(
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                final progress = _controller.value.clamp(0.0, 1.0);
                final showTimeline = progress < 0.99;
                final showMonth = progress > 0.01;
                final monthInteractive = progress >= 0.5;
                final timelineInteractive = !monthInteractive;

                return Stack(
                  fit: StackFit.expand,
                  children: [
                    if (showTimeline)
                      Positioned.fill(
                        child: IgnorePointer(
                          ignoring: !timelineInteractive,
                          child: ExcludeSemantics(
                            excluding: !timelineInteractive,
                            child: reduced
                                ? widget.timelineChild
                                : FractionalTranslation(
                                    translation: Offset(progress, 0),
                                    child: Opacity(
                                      opacity: (1.0 - progress * 0.35).clamp(
                                        0.0,
                                        1.0,
                                      ),
                                      child: widget.timelineChild,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                    if (showMonth)
                      Positioned.fill(
                        child: IgnorePointer(
                          ignoring: !monthInteractive,
                          child: ExcludeSemantics(
                            excluding: !monthInteractive,
                            child: reduced
                                ? widget.monthChild
                                : FractionalTranslation(
                                    translation: Offset(progress - 1.0, 0),
                                    child: Opacity(
                                      opacity: (0.65 + progress * 0.35).clamp(
                                        0.0,
                                        1.0,
                                      ),
                                      child: widget.monthChild,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}

/// 按日聚合的纵向卡片块：保留 `en_AU` (`dd/MM/yyyy`) 与 `zh` (`yyyy-MM-dd`) 分组头与高亮态。
class MoxtonCalendarDayBlock extends StatelessWidget {
  const MoxtonCalendarDayBlock({
    required this.dateLabel,
    required this.countLabel,
    required this.children,
    this.highlighted = false,
    this.accentDots = const [],
    super.key,
  });

  final String dateLabel;
  final String countLabel;
  final List<Widget> children;
  final bool highlighted;
  final List<Color> accentDots;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: MoxtonSpacing.iconGap),
          child: Row(
            children: [
              if (highlighted) ...[
                Container(
                  width: 3,
                  height: 16,
                  margin: const EdgeInsetsDirectional.only(end: 8),
                  decoration: BoxDecoration(
                    color: MoxtonColors.accentBright,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ],
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        dateLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleSmall?.copyWith(
                          color: highlighted
                              ? MoxtonColors.accentBright
                              : MoxtonColors.textPrimary,
                          fontWeight: FontWeight.w600,
                          fontFeatures: MoxtonType.figures,
                        ),
                      ),
                    ),
                    if (accentDots.isNotEmpty) ...[
                      const SizedBox(width: MoxtonSpacing.iconGap),
                      for (final color in accentDots.take(4))
                        Padding(
                          padding: const EdgeInsetsDirectional.only(end: 4),
                          child: Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: color,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: MoxtonSpacing.iconGap),
              Text(
                countLabel,
                style: text.labelSmall?.copyWith(
                  color: MoxtonColors.textMuted,
                  fontFeatures: MoxtonType.figures,
                ),
              ),
            ],
          ),
        ),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 2,
                margin: const EdgeInsetsDirectional.only(
                  start: 5,
                  end: MoxtonSpacing.tight,
                  top: 4,
                  bottom: 4,
                ),
                decoration: BoxDecoration(
                  color: highlighted
                      ? MoxtonColors.accent.withValues(alpha: 0.65)
                      : MoxtonColors.border,
                  borderRadius: BorderRadius.circular(1),
                ),
              ),
              Expanded(
                child: Material(
                  color: highlighted
                      ? MoxtonColors.surfaceSelected.withValues(alpha: 0.5)
                      : MoxtonColors.surface,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(MoxtonRadius.card),
                    side: BorderSide(
                      color: highlighted
                          ? MoxtonColors.accentBright
                          : MoxtonColors.border,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < children.length; i++) ...[
                        if (i > 0)
                          const Divider(
                            indent: MoxtonSpacing.card,
                            endIndent: MoxtonSpacing.card,
                          ),
                        children[i],
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 紧凑深炭黑月视图网格：展示每日事件语义圆点，点选日期立即吸附切回按日时间轴。
class MoxtonMonthGridCard extends StatelessWidget {
  const MoxtonMonthGridCard({
    required this.month,
    required this.monthLabel,
    required this.weekdayLabels,
    required this.dayMarkers,
    required this.onSelectDate,
    required this.onPrevMonth,
    required this.onNextMonth,
    required this.prevTooltip,
    required this.nextTooltip,
    this.selectedDate,
    this.today,
    super.key,
  });

  final DateTime month;
  final String monthLabel;
  final List<String> weekdayLabels;
  final Map<String, List<Color>> dayMarkers;
  final DateTime? selectedDate;
  final DateTime? today;
  final ValueChanged<DateTime> onSelectDate;
  final VoidCallback onPrevMonth;
  final VoidCallback onNextMonth;
  final String prevTooltip;
  final String nextTooltip;

  String _iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  bool _sameDay(DateTime? a, DateTime b) =>
      a != null && a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final first = DateTime(month.year, month.month, 1);
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final leadingBlanks = (first.weekday - DateTime.monday) % 7;
    final totalCells = ((leadingBlanks + daysInMonth + 6) ~/ 7) * 7;

    return MoxtonCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: prevTooltip,
                onPressed: () {
                  MoxtonHaptics.selection();
                  onPrevMonth();
                },
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Expanded(
                child: Text(
                  monthLabel,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleMedium?.copyWith(
                    fontFeatures: MoxtonType.figures,
                  ),
                ),
              ),
              IconButton(
                tooltip: nextTooltip,
                onPressed: () {
                  MoxtonHaptics.selection();
                  onNextMonth();
                },
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
          const SizedBox(height: MoxtonSpacing.iconGap),
          Row(
            children: [
              for (final w in weekdayLabels)
                Expanded(
                  child: Center(
                    child: Text(
                      w,
                      style: text.labelSmall?.copyWith(
                        color: MoxtonColors.textMuted,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: MoxtonSpacing.iconGap),
          for (var row = 0; row < totalCells ~/ 7; row++)
            Row(
              children: [
                for (var col = 0; col < 7; col++)
                  Expanded(
                    child: () {
                      final cellIndex = row * 7 + col;
                      final dayNum = cellIndex - leadingBlanks + 1;
                      if (dayNum < 1 || dayNum > daysInMonth) {
                        return const SizedBox(height: kMinInteractiveDimension);
                      }
                      final date = DateTime(month.year, month.month, dayNum);
                      final dots = dayMarkers[_iso(date)] ?? const <Color>[];
                      final isSelected = _sameDay(selectedDate, date);
                      final isToday = _sameDay(today, date);
                      return Semantics(
                        button: true,
                        selected: isSelected,
                        label: _iso(date),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(
                            MoxtonRadius.control,
                          ),
                          onTap: () {
                            MoxtonHaptics.selection();
                            onSelectDate(date);
                          },
                          child: Container(
                            constraints: const BoxConstraints(
                              minHeight: kMinInteractiveDimension,
                            ),
                            margin: const EdgeInsets.all(2),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? MoxtonColors.surfaceSelected
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(
                                MoxtonRadius.control,
                              ),
                              border: Border.all(
                                color: isSelected
                                    ? MoxtonColors.accentBright
                                    : isToday
                                    ? MoxtonColors.border
                                    : Colors.transparent,
                              ),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  '$dayNum',
                                  style: text.labelLarge?.copyWith(
                                    color: isSelected
                                        ? MoxtonColors.accentBright
                                        : MoxtonColors.textPrimary,
                                    fontFeatures: MoxtonType.figures,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                SizedBox(
                                  height: 5,
                                  child: dots.isEmpty
                                      ? null
                                      : Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            for (final dot in dots.take(3))
                                              Container(
                                                width: 5,
                                                height: 5,
                                                margin:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 1,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: dot,
                                                  shape: BoxShape.circle,
                                                ),
                                              ),
                                          ],
                                        ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }(),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
