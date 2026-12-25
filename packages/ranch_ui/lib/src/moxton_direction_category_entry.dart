import 'package:flutter/material.dart';

import 'moxton_haptics.dart';
import 'moxton_theme.dart';

/// 现场快速记账科目选项模型（借鉴 OpenUI Shots 1760 Qalta Expense/Income Flip）。
class MoxtonCategoryOption {
  const MoxtonCategoryOption({
    required this.id,
    required this.label,
    required this.icon,
    this.subtitle,
  });

  final String id;
  final String label;
  final IconData icon;
  final String? subtitle;
}

/// 顶部支出 / 收入 999 胶囊切换器（Shots 1760 骨架 + Moxton 深炭黑/语义微调皮肤）：
/// - 去掉全屏换色与 3D 翻转，仅在深炭黑轨道上平滑移动语义色胶囊滑块；
/// - 保证 >= 48dp 触控高度、支持 1.3x 文字缩放与 `MediaQuery.disableAnimationsOf(context)`。
class MoxtonDirectionPillToggle extends StatelessWidget {
  const MoxtonDirectionPillToggle({
    required this.isIncome,
    required this.expenseLabel,
    required this.incomeLabel,
    required this.onChanged,
    this.expenseColor = MoxtonColors.accentBright,
    this.incomeColor = MoxtonColors.success,
    super.key,
  });

  final bool isIncome;
  final String expenseLabel;
  final String incomeLabel;
  final ValueChanged<bool> onChanged;
  final Color expenseColor;
  final Color incomeColor;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final duration = reduced
        ? Duration.zero
        : const Duration(milliseconds: 190);
    final activeColor = isIncome ? incomeColor : expenseColor;
    final activeBg = Color.alphaBlend(
      activeColor.withValues(alpha: 0.16),
      MoxtonColors.surface,
    );

    return Container(
      constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: MoxtonColors.surfaceRaised,
        borderRadius: BorderRadius.circular(MoxtonRadius.pill),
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
                  alignment: isIncome
                      ? AlignmentDirectional.centerEnd
                      : AlignmentDirectional.centerStart,
                  child: AnimatedContainer(
                    duration: duration,
                    curve: Curves.easeOutCubic,
                    width: halfWidth,
                    decoration: BoxDecoration(
                      color: activeBg,
                      borderRadius: BorderRadius.circular(MoxtonRadius.pill),
                      border: Border.all(
                        color: activeColor.withValues(alpha: 0.65),
                      ),
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: _DirectionTab(
                      label: expenseLabel,
                      icon: Icons.south_west_rounded,
                      selected: !isIncome,
                      activeColor: expenseColor,
                      onTap: () {
                        if (isIncome) {
                          MoxtonHaptics.selection();
                          onChanged(false);
                        }
                      },
                    ),
                  ),
                  Expanded(
                    child: _DirectionTab(
                      label: incomeLabel,
                      icon: Icons.north_east_rounded,
                      selected: isIncome,
                      activeColor: incomeColor,
                      onTap: () {
                        if (!isIncome) {
                          MoxtonHaptics.selection();
                          onChanged(true);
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

class _DirectionTab extends StatelessWidget {
  const _DirectionTab({
    required this.label,
    required this.icon,
    required this.selected,
    required this.activeColor,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final Color activeColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? activeColor : MoxtonColors.textSecondary;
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
                Icon(icon, size: MoxtonIconSize.small, color: fg),
                const SizedBox(width: MoxtonSpacing.inline),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: fg,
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

/// 语义金额输入区：切换支出/收入时仅做符号与微调边框的轻量切换，严格保留键盘光标与已输入金额。
class MoxtonSemanticAmountField extends StatelessWidget {
  const MoxtonSemanticAmountField({
    required this.controller,
    required this.isIncome,
    required this.labelText,
    this.currencySymbol = r'$',
    this.errorText,
    this.directionHint,
    this.onChanged,
    super.key,
  });

  final TextEditingController controller;
  final bool isIncome;
  final String labelText;
  final String currencySymbol;
  final String? errorText;
  final String? directionHint;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final duration = reduced
        ? Duration.zero
        : const Duration(milliseconds: 180);
    final accent = isIncome ? MoxtonColors.success : MoxtonColors.accentBright;
    final sign = isIncome ? '+' : '−';

    return AnimatedContainer(
      duration: duration,
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.all(MoxtonSpacing.tight),
      decoration: BoxDecoration(
        color: MoxtonColors.surface,
        borderRadius: BorderRadius.circular(MoxtonRadius.card),
        border: Border.all(
          color: errorText != null
              ? MoxtonColors.error
              : accent.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  labelText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: MoxtonColors.textSecondary,
                  ),
                ),
              ),
              if (directionHint != null && directionHint!.isNotEmpty)
                AnimatedSwitcher(
                  duration: duration,
                  child: Container(
                    key: ValueKey((isIncome, directionHint)),
                    padding: const EdgeInsets.symmetric(
                      horizontal: MoxtonSpacing.iconGap,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(MoxtonRadius.pill),
                    ),
                    child: Text(
                      directionHint!,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: MoxtonSpacing.iconGap),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              AnimatedSwitcher(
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
                        begin: Offset(0, isIncome ? 0.18 : -0.18),
                        end: Offset.zero,
                      ).animate(curved),
                      child: child,
                    ),
                  );
                },
                child: SizedBox(
                  key: ValueKey(sign),
                  width: 44,
                  child: Text(
                    '$sign$currencySymbol',
                    style: MoxtonType.value.copyWith(
                      fontSize: 24,
                      color: accent,
                      fontFeatures: MoxtonType.figures,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: MoxtonSpacing.iconGap),
              Expanded(
                child: TextField(
                  controller: controller,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  style: MoxtonType.value.copyWith(
                    fontSize: 26,
                    fontFeatures: MoxtonType.figures,
                  ),
                  onChanged: onChanged,
                  decoration: InputDecoration(
                    hintText: '0.00',
                    errorText: errorText,
                    errorMaxLines: 2,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: MoxtonSpacing.tight,
                      vertical: MoxtonSpacing.tight,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 单手横向科目胶囊滑条（Shots 1760 骨架）：
/// - 选中项自动居中并高亮语义色边框；
/// - 附带上一项 / 下一项 >= 48dp 无障碍切换按钮，戴手套也可精准点选；
/// - 切换支出/收入时联动刷新科目列表（轻量淡入，无过冲，`reduced motion` 下直接切换）。
class MoxtonCategoryStripPicker extends StatefulWidget {
  const MoxtonCategoryStripPicker({
    required this.options,
    required this.selectedId,
    required this.onSelected,
    required this.label,
    required this.prevTooltip,
    required this.nextTooltip,
    this.accentColor = MoxtonColors.accentBright,
    this.helperText,
    super.key,
  });

  final List<MoxtonCategoryOption> options;
  final String? selectedId;
  final ValueChanged<String> onSelected;
  final String label;
  final String prevTooltip;
  final String nextTooltip;
  final Color accentColor;
  final String? helperText;

  @override
  State<MoxtonCategoryStripPicker> createState() =>
      _MoxtonCategoryStripPickerState();
}

class _MoxtonCategoryStripPickerState extends State<MoxtonCategoryStripPicker> {
  final Map<String, GlobalKey> _itemKeys = {};

  int get _selectedIndex {
    final idx = widget.options.indexWhere((o) => o.id == widget.selectedId);
    return idx < 0 ? 0 : idx;
  }

  GlobalKey _keyFor(String id) =>
      _itemKeys.putIfAbsent(id, () => GlobalKey(debugLabel: 'cat-$id'));

  @override
  void didUpdateWidget(covariant MoxtonCategoryStripPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedId != widget.selectedId &&
        widget.selectedId != null) {
      _centerSelected(widget.selectedId!);
    }
  }

  void _centerSelected(String id) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _itemKeys[id]?.currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.5,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _step(int delta) {
    if (widget.options.isEmpty) return;
    final next = (_selectedIndex + delta).clamp(0, widget.options.length - 1);
    if (next == _selectedIndex) return;
    MoxtonHaptics.selection();
    widget.onSelected(widget.options[next].id);
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final duration = reduced
        ? Duration.zero
        : const Duration(milliseconds: 180);
    final index = _selectedIndex;
    final canPrev = widget.options.length > 1 && index > 0;
    final canNext =
        widget.options.length > 1 && index < widget.options.length - 1;
    final signature = widget.options.map((o) => o.id).join(',');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: MoxtonColors.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (widget.helperText != null &&
                      widget.helperText!.isNotEmpty)
                    Text(
                      widget.helperText!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                ],
              ),
            ),
            IconButton(
              tooltip: widget.prevTooltip,
              onPressed: canPrev ? () => _step(-1) : null,
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            IconButton(
              tooltip: widget.nextTooltip,
              onPressed: canNext ? () => _step(1) : null,
              icon: const Icon(Icons.chevron_right_rounded),
            ),
          ],
        ),
        const SizedBox(height: MoxtonSpacing.inline),
        AnimatedSwitcher(
          duration: duration,
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeOutCubic,
          child: SingleChildScrollView(
            key: ValueKey(signature),
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < widget.options.length; i++) ...[
                  if (i > 0) const SizedBox(width: MoxtonSpacing.iconGap),
                  _CategoryChip(
                    key: _keyFor(widget.options[i].id),
                    option: widget.options[i],
                    selected: widget.options[i].id == widget.selectedId,
                    accentColor: widget.accentColor,
                    duration: duration,
                    onTap: () {
                      MoxtonHaptics.selection();
                      widget.onSelected(widget.options[i].id);
                      _centerSelected(widget.options[i].id);
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({
    required this.option,
    required this.selected,
    required this.accentColor,
    required this.duration,
    required this.onTap,
    super.key,
  });

  final MoxtonCategoryOption option;
  final bool selected;
  final Color accentColor;
  final Duration duration;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = selected
        ? Color.alphaBlend(
            accentColor.withValues(alpha: 0.16),
            MoxtonColors.surfaceRaised,
          )
        : MoxtonColors.surfaceRaised;
    return Semantics(
      button: true,
      selected: selected,
      label: option.label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(MoxtonRadius.pill),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimension,
              minWidth: kMinInteractiveDimension,
            ),
            child: Center(
              widthFactor: 1,
              child: AnimatedContainer(
                duration: duration,
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.symmetric(
                  horizontal: MoxtonSpacing.regular,
                  vertical: MoxtonSpacing.iconGap,
                ),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(MoxtonRadius.pill),
                  border: Border.all(
                    color: selected ? accentColor : MoxtonColors.border,
                    width: selected ? 1.5 : 1.0,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      option.icon,
                      size: MoxtonIconSize.small,
                      color: selected
                          ? accentColor
                          : MoxtonColors.textSecondary,
                    ),
                    const SizedBox(width: MoxtonSpacing.iconGap),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 164),
                      child: Text(
                        option.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: selected
                              ? accentColor
                              : MoxtonColors.textPrimary,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w500,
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
  }
}
