import 'package:flutter/material.dart';

import 'moxton_components.dart';
import 'moxton_haptics.dart';
import 'moxton_sheet_stack.dart';
import 'moxton_theme.dart';
import 'ranch_strings.dart';

/// 4 动作快速半屏弹层的单个动作块模型（借鉴 OpenUI Shots 0423 Quick Actions Bottom Sheet）。
class MoxtonQuickActionItem<T> {
  const MoxtonQuickActionItem({
    required this.value,
    required this.label,
    required this.icon,
    this.subtitle,
    this.enabled = true,
  });

  final T value;
  final String label;
  final IconData icon;
  final String? subtitle;
  final bool enabled;
}

/// 4 动作快速半屏弹层 ↔ 紧凑悬浮胶囊条骨架（Shots 0423 骨架 + Moxton 深炭黑/品牌橙皮肤）：
/// - 展开态：深炭黑二级抬升表面 + 动作块网格 + 业务配置表单 + 品牌橙唯一主按钮
/// - 收起态：干脆退回底部紧凑 999 悬浮胶囊条，保留当前已填状态与计数读数，不丢失草稿
/// - 手势阻尼干脆（单调 `Curves.easeOutCubic`，严格去掉 overshoot 过冲）
/// - 减弱动画 (`MediaQuery.disableAnimationsOf(context)`) 下零过冲直接切换状态
/// - 内置 `MoxtonSheetStackSurface`，支持从动作表单内拉起二级选择器时形成景深缩退层次
class MoxtonQuickActionsSheet<T> extends StatefulWidget {
  const MoxtonQuickActionsSheet({
    required this.title,
    required this.metricValue,
    required this.actions,
    required this.selectedAction,
    required this.onSelectAction,
    required this.detailBuilder,
    required this.primaryLabel,
    required this.onPrimaryPressed,
    required this.onDismiss,
    this.metricUnit,
    this.primaryLoading = false,
    this.primaryDestructive = false,
    this.initiallyExpanded = true,
    this.onExpandedChanged,
    super.key,
  });

  final String title;
  final String metricValue;
  final String? metricUnit;
  final List<MoxtonQuickActionItem<T>> actions;
  final T selectedAction;
  final ValueChanged<T> onSelectAction;
  final Widget Function(BuildContext context, T selected) detailBuilder;
  final String primaryLabel;
  final VoidCallback? onPrimaryPressed;
  final bool primaryLoading;
  final bool primaryDestructive;
  final VoidCallback onDismiss;
  final bool initiallyExpanded;
  final ValueChanged<bool>? onExpandedChanged;

  @override
  State<MoxtonQuickActionsSheet<T>> createState() =>
      MoxtonQuickActionsSheetState<T>();
}

class MoxtonQuickActionsSheetState<T> extends State<MoxtonQuickActionsSheet<T>>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: widget.initiallyExpanded ? 1.0 : 0.0,
    duration: const Duration(milliseconds: 220),
    reverseDuration: const Duration(milliseconds: 190),
  );
  late final MoxtonSheetStackController _stackController =
      MoxtonSheetStackController();
  double _dragStartValue = 1.0;

  bool get isExpanded => _controller.value >= 0.5;

  @override
  void dispose() {
    _controller.dispose();
    _stackController.dispose();
    super.dispose();
  }

  void setExpanded(bool expanded) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final target = expanded ? 1.0 : 0.0;
    if (reduced) {
      _controller.value = target;
    } else if (expanded) {
      _controller.animateTo(1.0, curve: Curves.easeOutCubic);
    } else {
      _controller.animateTo(0.0, curve: Curves.easeOutCubic);
    }
    widget.onExpandedChanged?.call(expanded);
  }

  void _handleDragStart(DragStartDetails details) {
    _dragStartValue = _controller.value;
  }

  void _handleDragUpdate(DragUpdateDetails details, double travelDistance) {
    final range = travelDistance.clamp(160.0, 420.0);
    _controller.value = (_controller.value - details.delta.dy / range).clamp(
      0.0,
      1.0,
    );
  }

  void _handleDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0.0;
    bool targetExpanded;
    if (velocity.abs() >= 320) {
      targetExpanded = velocity < 0;
    } else if ((_controller.value - _dragStartValue).abs() <= 0.12) {
      targetExpanded = _dragStartValue >= 0.5;
    } else {
      targetExpanded = _controller.value >= 0.5;
    }
    MoxtonHaptics.selection();
    setExpanded(targetExpanded);
  }

  MoxtonQuickActionItem<T>? get _activeItem {
    for (final item in widget.actions) {
      if (item.value == widget.selectedAction) return item;
    }
    return widget.actions.isEmpty ? null : widget.actions.first;
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    final media = MediaQuery.of(context);
    final maxSheetHeight = (media.size.height * 0.78).clamp(320.0, 680.0);
    final activeItem = _activeItem;

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        // 严格钳位在 [0.0, 1.0]，零 overshoot 过冲。
        final progress = _controller.value.clamp(0.0, 1.0);
        final showSheet = progress > 0.01;
        final showPill = progress < 0.99;

        return Stack(
          fit: StackFit.expand,
          children: [
            if (showSheet)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    MoxtonHaptics.selection();
                    setExpanded(false);
                  },
                  child: ColoredBox(
                    color: MoxtonColors.sheetBarrier.withValues(
                      alpha: 0.65 * progress,
                    ),
                  ),
                ),
              ),
            if (showPill)
              Align(
                alignment: Alignment.bottomCenter,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      MoxtonSpacing.page,
                      0,
                      MoxtonSpacing.page,
                      MoxtonSpacing.regular,
                    ),
                    child: IgnorePointer(
                      ignoring: progress > 0.45,
                      child: Opacity(
                        opacity: (1.0 - progress * 1.4).clamp(0.0, 1.0),
                        child: GestureDetector(
                          onVerticalDragStart: _handleDragStart,
                          onVerticalDragUpdate: (d) =>
                              _handleDragUpdate(d, 220),
                          onVerticalDragEnd: _handleDragEnd,
                          child: _CompactFloatingPill(
                            metricValue: widget.metricValue,
                            metricUnit: widget.metricUnit,
                            actionLabel: activeItem?.label ?? widget.title,
                            actionIcon:
                                activeItem?.icon ?? Icons.grid_view_rounded,
                            expandTooltip: strings.text('quickActionsExpand'),
                            dismissTooltip: strings.text('quickActionsDismiss'),
                            onExpand: () {
                              MoxtonHaptics.selection();
                              setExpanded(true);
                            },
                            onDismiss: () {
                              MoxtonHaptics.light();
                              widget.onDismiss();
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (showSheet)
              Align(
                alignment: Alignment.bottomCenter,
                child: FractionalTranslation(
                  translation: Offset(0, 1.0 - progress),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: 640,
                      maxHeight: maxSheetHeight,
                    ),
                    child: MoxtonSheetStackSurface(
                      controller: _stackController,
                      showDragHandle: false,
                      child: Padding(
                        padding: EdgeInsets.only(
                          bottom: media.viewInsets.bottom,
                        ),
                        child: SafeArea(
                          top: false,
                          minimum: const EdgeInsets.only(
                            bottom: MoxtonSpacing.regular,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onVerticalDragStart: _handleDragStart,
                                onVerticalDragUpdate: (d) =>
                                    _handleDragUpdate(d, maxSheetHeight * 0.65),
                                onVerticalDragEnd: _handleDragEnd,
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    MoxtonSpacing.page,
                                    MoxtonSpacing.iconGap,
                                    MoxtonSpacing.tight,
                                    MoxtonSpacing.iconGap,
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      const Center(
                                        child: Padding(
                                          padding: EdgeInsets.only(
                                            bottom: MoxtonSpacing.iconGap,
                                          ),
                                          child: SizedBox(
                                            width: 36,
                                            height: 4,
                                            child: DecoratedBox(
                                              decoration: BoxDecoration(
                                                color: MoxtonColors.textMuted,
                                                borderRadius: BorderRadius.all(
                                                  Radius.circular(
                                                    MoxtonRadius.pill,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Text(
                                                  widget.title,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: Theme.of(
                                                    context,
                                                  ).textTheme.titleLarge,
                                                ),
                                                const SizedBox(height: 2),
                                                MoxtonMeasurement(
                                                  widget.metricValue,
                                                  unit: widget.metricUnit,
                                                ),
                                              ],
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: strings.text(
                                              'quickActionsCollapse',
                                            ),
                                            onPressed: () {
                                              MoxtonHaptics.selection();
                                              setExpanded(false);
                                            },
                                            icon: const Icon(
                                              Icons.keyboard_arrow_down_rounded,
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: strings.text(
                                              'quickActionsDismiss',
                                            ),
                                            onPressed: () {
                                              MoxtonHaptics.light();
                                              widget.onDismiss();
                                            },
                                            icon: const Icon(Icons.close),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const Divider(),
                              Flexible(
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.fromLTRB(
                                    MoxtonSpacing.page,
                                    MoxtonSpacing.tight,
                                    MoxtonSpacing.page,
                                    MoxtonSpacing.tight,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      _ActionBlockGrid<T>(
                                        items: widget.actions,
                                        selected: widget.selectedAction,
                                        onSelect: (value) {
                                          if (value != widget.selectedAction) {
                                            MoxtonHaptics.selection();
                                            widget.onSelectAction(value);
                                          }
                                        },
                                      ),
                                      const SizedBox(
                                        height: MoxtonSpacing.regular,
                                      ),
                                      widget.detailBuilder(
                                        context,
                                        widget.selectedAction,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  MoxtonSpacing.page,
                                  MoxtonSpacing.iconGap,
                                  MoxtonSpacing.page,
                                  0,
                                ),
                                child: FilledButton(
                                  style: widget.primaryDestructive
                                      ? FilledButton.styleFrom(
                                          backgroundColor: MoxtonColors.error,
                                          foregroundColor: MoxtonColors.canvas,
                                        )
                                      : null,
                                  onPressed: widget.primaryLoading
                                      ? null
                                      : widget.onPrimaryPressed,
                                  child: Text(
                                    widget.primaryLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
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
              ),
          ],
        );
      },
    );
  }
}

class _CompactFloatingPill extends StatelessWidget {
  const _CompactFloatingPill({
    required this.metricValue,
    required this.actionLabel,
    required this.actionIcon,
    required this.expandTooltip,
    required this.dismissTooltip,
    required this.onExpand,
    required this.onDismiss,
    this.metricUnit,
  });

  final String metricValue;
  final String? metricUnit;
  final String actionLabel;
  final IconData actionIcon;
  final String expandTooltip;
  final String dismissTooltip;
  final VoidCallback onExpand;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Material(
      color: MoxtonColors.surfaceRaised,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: const StadiumBorder(
        side: BorderSide(color: MoxtonColors.accent, width: 1),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: kMinInteractiveDimension + 4,
          maxWidth: 460,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: InkWell(
                onTap: onExpand,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: kMinInteractiveDimension,
                  ),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: MoxtonSpacing.regular,
                      end: MoxtonSpacing.iconGap,
                      top: MoxtonSpacing.iconGap,
                      bottom: MoxtonSpacing.iconGap,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          actionIcon,
                          size: MoxtonIconSize.regular,
                          color: MoxtonColors.accentBright,
                        ),
                        const SizedBox(width: MoxtonSpacing.iconGap),
                        Text(
                          metricUnit == null
                              ? metricValue
                              : '$metricValue $metricUnit',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.labelLarge?.copyWith(
                            color: MoxtonColors.accentBright,
                            fontFeatures: MoxtonType.figures,
                          ),
                        ),
                        const SizedBox(width: MoxtonSpacing.iconGap),
                        Flexible(
                          child: Text(
                            actionLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodyMedium?.copyWith(
                              color: MoxtonColors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: expandTooltip,
              onPressed: onExpand,
              icon: const Icon(
                Icons.grid_view_rounded,
                color: MoxtonColors.accentBright,
              ),
            ),
            IconButton(
              tooltip: dismissTooltip,
              onPressed: onDismiss,
              icon: const Icon(Icons.close, color: MoxtonColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionBlockGrid<T> extends StatelessWidget {
  const _ActionBlockGrid({
    required this.items,
    required this.selected,
    required this.onSelect,
  });

  final List<MoxtonQuickActionItem<T>> items;
  final T selected;
  final ValueChanged<T> onSelect;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final singleColumn = items.length == 1 || constraints.maxWidth < 270;
        if (singleColumn) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const SizedBox(height: MoxtonSpacing.iconGap),
                _ActionBlockTile<T>(
                  item: items[i],
                  selected: items[i].value == selected,
                  onTap: items[i].enabled
                      ? () => onSelect(items[i].value)
                      : null,
                ),
              ],
            ],
          );
        }
        final rows = <List<MoxtonQuickActionItem<T>>>[];
        for (var i = 0; i < items.length; i += 2) {
          rows.add(items.sublist(i, (i + 2).clamp(0, items.length)));
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var r = 0; r < rows.length; r++) ...[
              if (r > 0) const SizedBox(height: MoxtonSpacing.iconGap),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _ActionBlockTile<T>(
                        item: rows[r][0],
                        selected: rows[r][0].value == selected,
                        onTap: rows[r][0].enabled
                            ? () => onSelect(rows[r][0].value)
                            : null,
                      ),
                    ),
                    const SizedBox(width: MoxtonSpacing.iconGap),
                    Expanded(
                      child: rows[r].length > 1
                          ? _ActionBlockTile<T>(
                              item: rows[r][1],
                              selected: rows[r][1].value == selected,
                              onTap: rows[r][1].enabled
                                  ? () => onSelect(rows[r][1].value)
                                  : null,
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _ActionBlockTile<T> extends StatelessWidget {
  const _ActionBlockTile({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final MoxtonQuickActionItem<T> item;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      selected: selected,
      enabled: onTap != null,
      label: item.label,
      child: MoxtonCard(
        borderRadius: MoxtonRadius.control,
        padding: const EdgeInsets.all(MoxtonSpacing.tight),
        backgroundColor: selected
            ? MoxtonColors.surfaceSelected
            : MoxtonColors.surface,
        borderColor: selected ? MoxtonColors.accentBright : MoxtonColors.border,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(
                    item.icon,
                    size: MoxtonIconSize.regular,
                    color: selected
                        ? MoxtonColors.accentBright
                        : MoxtonColors.textSecondary,
                  ),
                  const Spacer(),
                  if (selected)
                    const Icon(
                      Icons.check_circle_rounded,
                      size: MoxtonIconSize.small,
                      color: MoxtonColors.accentBright,
                    ),
                ],
              ),
              const SizedBox(height: MoxtonSpacing.iconGap),
              Text(
                item.label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: text.labelLarge?.copyWith(
                  color: selected
                      ? MoxtonColors.accentBright
                      : MoxtonColors.textPrimary,
                ),
              ),
              if (item.subtitle != null && item.subtitle!.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  item.subtitle!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
