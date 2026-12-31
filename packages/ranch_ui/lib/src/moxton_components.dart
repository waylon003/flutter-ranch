import 'package:flutter/material.dart';

import 'moxton_theme.dart';
import 'moxton_haptics.dart';
import 'moxton_picker.dart';
import 'moxton_sheet_stack.dart';
import 'moxton_transitions.dart';
import 'ranch_strings.dart';

class MoxtonCard extends StatelessWidget {
  const MoxtonCard({
    required this.child,
    this.padding = MoxtonSpacing.cardPadding,
    this.backgroundColor = MoxtonColors.surface,
    this.borderRadius = MoxtonRadius.card,
    this.borderColor = MoxtonColors.border,
    this.clipBehavior = Clip.antiAlias,
    this.onTap,
    this.onLongPress,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color backgroundColor;
  final double borderRadius;
  final Color borderColor;
  final Clip clipBehavior;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final content = Padding(padding: padding, child: child);
    return Material(
      clipBehavior: clipBehavior,
      color: backgroundColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(borderRadius),
        side: BorderSide(color: borderColor),
      ),
      child: onTap == null && onLongPress == null
          ? content
          : InkWell(onTap: onTap, onLongPress: onLongPress, child: content),
    );
  }
}

class MoxtonMapControl extends StatelessWidget {
  const MoxtonMapControl({required this.child, super.key});
  final Widget child;
  @override
  Widget build(BuildContext context) => Material(
    color: MoxtonColors.overlay,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(MoxtonRadius.control),
      side: const BorderSide(color: MoxtonColors.border),
    ),
    clipBehavior: Clip.antiAlias,
    child: child,
  );
}

class MoxtonMapTitle extends StatelessWidget {
  const MoxtonMapTitle(this.title, {super.key});
  final String title;
  @override
  Widget build(BuildContext context) => MoxtonMapControl(
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
      child: Padding(
        padding: MoxtonSpacing.controlPadding,
        child: Text(title, style: Theme.of(context).textTheme.titleMedium),
      ),
    ),
  );
}

class MoxtonMeasurement extends StatelessWidget {
  const MoxtonMeasurement(
    this.value, {
    this.unit,
    this.primary = false,
    super.key,
  });
  final String value;
  final String? unit;
  final bool primary;

  @override
  Widget build(BuildContext context) => FittedBox(
    alignment: AlignmentDirectional.centerStart,
    fit: BoxFit.scaleDown,
    child: Text.rich(
      TextSpan(
        text: value,
        children: [
          if (unit != null) TextSpan(text: ' $unit', style: MoxtonType.unit),
        ],
      ),
      maxLines: 1,
      style: primary ? MoxtonType.value : MoxtonType.count,
    ),
  );
}

class MoxtonSectionTitle extends StatelessWidget {
  const MoxtonSectionTitle({
    required this.title,
    this.subtitle,
    this.trailing,
    super.key,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        if (subtitle != null) ...[
          const SizedBox(height: MoxtonSpacing.inline),
          Text(subtitle!, style: Theme.of(context).textTheme.bodyMedium),
        ],
      ],
    );
    if (trailing == null) return header;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 280 ||
            (constraints.maxWidth < 420 &&
                MediaQuery.textScalerOf(context).scale(16) > 19)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              header,
              const SizedBox(height: MoxtonSpacing.tight),
              trailing!,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: header),
            const SizedBox(width: MoxtonSpacing.tight),
            trailing!,
          ],
        );
      },
    );
  }
}

class MoxtonStatusBadge extends StatelessWidget {
  const MoxtonStatusBadge({
    required this.label,
    required this.color,
    this.icon,
    super.key,
  });

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 32),
    padding: const EdgeInsets.symmetric(
      horizontal: MoxtonSpacing.tight,
      vertical: MoxtonSpacing.inline,
    ),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(MoxtonRadius.pill),
      border: Border.all(color: color.withValues(alpha: 0.36)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: MoxtonIconSize.small, color: color),
          const SizedBox(width: MoxtonSpacing.iconGap),
        ],
        Flexible(
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );
}

class MoxtonAdaptiveHeader extends StatelessWidget {
  const MoxtonAdaptiveHeader({
    required this.title,
    required this.status,
    super.key,
  });
  final Widget title;
  final Widget status;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final compactWidth = Localizations.localeOf(context).languageCode == 'zh'
          ? 280
          : 360;
      if (constraints.maxWidth < compactWidth ||
          MediaQuery.textScalerOf(context).scale(16) > 19) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            title,
            const SizedBox(height: MoxtonSpacing.tight),
            status,
          ],
        );
      }
      return Row(
        children: [
          Expanded(child: title),
          const SizedBox(width: MoxtonSpacing.tight),
          status,
        ],
      );
    },
  );
}

class MoxtonBrandMark extends StatelessWidget {
  const MoxtonBrandMark({this.size = 184, super.key});

  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/moxton_logo.png',
    package: 'ranch_ui',
    width: size,
    height: size * 178 / 741,
    fit: BoxFit.contain,
    semanticLabel: 'Moxton',
  );
}

class MoxtonZoneTab extends StatelessWidget {
  const MoxtonZoneTab({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.indicatorColor,
    this.count,
    this.showClearWhenSelected = false,
    this.onClear,
    super.key,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final Color? indicatorColor;
  final int? count;
  final bool showClearWhenSelected;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final accent = indicatorColor ?? MoxtonColors.accentBright;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final duration = reduced
        ? Duration.zero
        : const Duration(milliseconds: 180);
    final showClear = selected && showClearWhenSelected && onClear != null;
    final strings = Localizations.of<RanchStrings>(context, RanchStrings);
    final semanticLabel = showClear && strings != null
        ? strings.text('filterRemoveChip', {'label': label})
        : label;
    final bgColor = selected
        ? (indicatorColor == null
              ? MoxtonColors.surfaceSelected
              : Color.alphaBlend(
                  accent.withValues(alpha: 0.16),
                  MoxtonColors.surfaceRaised,
                ))
        : MoxtonColors.surfaceRaised;
    return Semantics(
      button: true,
      selected: selected,
      label: semanticLabel,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(MoxtonRadius.pill),
          onTap: () {
            MoxtonHaptics.selection();
            if (showClear) {
              onClear!();
            } else {
              onTap();
            }
          },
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
                decoration: BoxDecoration(
                  color: bgColor,
                  borderRadius: BorderRadius.circular(MoxtonRadius.pill),
                  border: Border.all(
                    color: selected ? accent : MoxtonColors.border,
                  ),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: MoxtonSpacing.tight,
                  vertical: MoxtonSpacing.iconGap,
                ),
                child: () {
                  final row = Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (indicatorColor != null) ...[
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: indicatorColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      if (icon != null) ...[
                        Icon(
                          icon,
                          size: MoxtonIconSize.small,
                          color: selected ? accent : MoxtonColors.textSecondary,
                        ),
                        const SizedBox(width: 6),
                      ],
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: selected ? accent : MoxtonColors.textSecondary,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                      ),
                      if (count != null && selected) ...[
                        const SizedBox(width: 5),
                        Text(
                          '$count',
                          maxLines: 1,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: accent.withValues(alpha: 0.88),
                                fontWeight: FontWeight.w600,
                                fontFeatures: MoxtonType.figures,
                              ),
                        ),
                      ],
                      if (showClear) ...[
                        const SizedBox(width: 5),
                        Icon(
                          Icons.close_rounded,
                          size: MoxtonIconSize.small,
                          color: accent,
                        ),
                      ],
                    ],
                  );
                  if (reduced) return row;
                  return AnimatedSize(
                    duration: duration,
                    curve: Curves.easeOutCubic,
                    alignment: AlignmentDirectional.centerStart,
                    child: row,
                  );
                }(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class MoxtonFilter extends StatelessWidget {
  const MoxtonFilter({
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.labels = const {},
    super.key,
  });

  final String label;
  final String? value;
  final List<String> items;
  final ValueChanged<String?> onChanged;
  final Map<String, String> labels;

  @override
  Widget build(BuildContext context) => MoxtonSelectField<String>(
    label: label,
    value: value,
    hint: label,
    items: items,
    itemLabel: (item) => labels[item] ?? item,
    allowClear: true,
    clearLabel: label,
    onChanged: onChanged,
  );
}

/// 移动端单行筛选胶囊，点击后由页面拉起底部选择器或日期选择器，保持 48dp 最小触控热区。
class MoxtonFilterPill extends StatelessWidget {
  const MoxtonFilterPill({
    required this.label,
    required this.onTap,
    this.active = false,
    this.leadingIcon,
    this.trailingIcon = Icons.expand_more,
    super.key,
  });

  final String label;
  final VoidCallback onTap;
  final bool active;
  final IconData? leadingIcon;
  final IconData? trailingIcon;

  @override
  Widget build(BuildContext context) {
    final foreground = active
        ? MoxtonColors.accentBright
        : MoxtonColors.textPrimary;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(MoxtonRadius.pill),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          child: Center(
            widthFactor: 1,
            child: Ink(
              decoration: BoxDecoration(
                color: active
                    ? MoxtonColors.surfaceSelected
                    : MoxtonColors.surfaceRaised,
                borderRadius: BorderRadius.circular(MoxtonRadius.pill),
                border: Border.all(
                  color: active ? MoxtonColors.accent : MoxtonColors.border,
                ),
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: MoxtonSpacing.tight,
                vertical: MoxtonSpacing.iconGap,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (leadingIcon != null) ...[
                    Icon(
                      leadingIcon,
                      size: MoxtonIconSize.small,
                      color: active
                          ? MoxtonColors.accentBright
                          : MoxtonColors.textSecondary,
                    ),
                    const SizedBox(width: MoxtonSpacing.inline),
                  ],
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 168),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: foreground,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                      ),
                    ),
                  ),
                  if (trailingIcon != null) ...[
                    const SizedBox(width: MoxtonSpacing.inline),
                    Icon(
                      trailingIcon,
                      size: MoxtonIconSize.small,
                      color: active
                          ? MoxtonColors.accentBright
                          : MoxtonColors.textSecondary,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 锚定悬浮菜单项的内容行。
class MoxtonMenuItem extends StatelessWidget {
  const MoxtonMenuItem(
    this.icon,
    this.label, {
    this.destructive = false,
    this.selected = false,
    super.key,
  });

  final IconData icon;
  final String label;
  final bool destructive;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final textColor = destructive
        ? MoxtonColors.error
        : selected
        ? MoxtonColors.accentBright
        : MoxtonColors.textPrimary;
    final iconColor = destructive
        ? MoxtonColors.error
        : selected
        ? MoxtonColors.accentBright
        : MoxtonColors.textSecondary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: MoxtonIconSize.regular, color: iconColor),
        const SizedBox(width: MoxtonSpacing.tight),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: textColor,
              fontWeight: selected ? FontWeight.w600 : null,
            ),
          ),
        ),
        if (selected) ...[
          const SizedBox(width: MoxtonSpacing.tight),
          const Icon(
            Icons.check,
            size: MoxtonIconSize.small,
            color: MoxtonColors.accentBright,
          ),
        ],
      ],
    );
  }
}

/// 底部选择器与短表单的统一标题区。
class MoxtonSheetTitle extends StatelessWidget {
  const MoxtonSheetTitle(this.title, {this.subtitle, super.key});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(title, style: Theme.of(context).textTheme.titleLarge),
      if (subtitle != null && subtitle!.isNotEmpty) ...[
        const SizedBox(height: MoxtonSpacing.inline),
        Text(subtitle!, style: Theme.of(context).textTheme.bodyMedium),
      ],
    ],
  );
}

/// 统一在根导航层弹出的底部选择器／短表单，保证覆盖底部 Tab 并适配安全区与键盘；
/// 当在已有弹窗内再拉起二级选择器时，自动挂接 `MoxtonSheetStackSurface` 形成轻微缩退景深层次（Shots 1288）。
Future<T?> showMoxtonSheet<T>(
  BuildContext context,
  WidgetBuilder builder, {
  String? title,
  String? subtitle,
  WidgetBuilder? header,
  WidgetBuilder? footer,
}) async {
  final parentStack = MoxtonSheetStackScope.readOf(context);
  final previousFocus = parentStack != null
      ? FocusManager.instance.primaryFocus
      : null;
  parentStack?.pushNested();
  try {
    return await showModalBottomSheet<T>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: false,
      backgroundColor: Colors.transparent,
      elevation: 0,
      barrierColor: parentStack != null
          ? MoxtonColors.sheetBarrier.withValues(alpha: 0.48)
          : MoxtonColors.sheetBarrier,
      sheetAnimationStyle: AnimationStyle(
        duration: moxtonDuration(context),
        reverseDuration: moxtonDuration(context),
      ),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .88,
        maxWidth: 640,
      ),
      builder: (sheet) => MoxtonSheetStackSurface(
        parentController: parentStack,
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(sheet).bottom,
          ),
          child: SafeArea(
            top: false,
            minimum: const EdgeInsets.only(bottom: MoxtonSpacing.regular),
            child: Padding(
              padding: MoxtonSpacing.pageSides,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (title != null)
                    Padding(
                      padding: const EdgeInsets.only(
                        bottom: MoxtonSpacing.tight,
                      ),
                      child: MoxtonSheetTitle(title, subtitle: subtitle),
                    ),
                  if (header != null) header(sheet),
                  Flexible(child: SingleChildScrollView(child: builder(sheet))),
                  if (footer != null)
                    Padding(
                      padding: const EdgeInsets.only(top: MoxtonSpacing.tight),
                      child: footer(sheet),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  } finally {
    parentStack?.popNested();
    if (previousFocus != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted &&
            previousFocus.context != null &&
            previousFocus.canRequestFocus) {
          previousFocus.requestFocus();
        }
      });
    }
  }
}

/// 首页设备卡片长按多选态作用域，所有产品插件复用 `MoxtonDeviceCard` 即可自动获得米家风格选态交互。
class MoxtonDeviceCardSelectionScope extends InheritedWidget {
  const MoxtonDeviceCardSelectionScope({
    required this.editing,
    required this.selected,
    required this.isLarge,
    required this.onLongPress,
    required this.onToggleSelect,
    this.onQuickResize,
    this.zoneColor,
    this.onZoneTap,
    required super.child,
    super.key,
  });

  final bool editing;
  final bool selected;
  final bool isLarge;
  final VoidCallback onLongPress;
  final VoidCallback onToggleSelect;
  final VoidCallback? onQuickResize;
  final Color? zoneColor;
  final VoidCallback? onZoneTap;

  static MoxtonDeviceCardSelectionScope? maybeOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<MoxtonDeviceCardSelectionScope>();

  @override
  bool updateShouldNotify(MoxtonDeviceCardSelectionScope oldWidget) =>
      editing != oldWidget.editing ||
      selected != oldWidget.selected ||
      isLarge != oldWidget.isLarge ||
      zoneColor != oldWidget.zoneColor ||
      onZoneTap != oldWidget.onZoneTap;
}

/// 设备卡片右下角的一键快连按钮，提供 48dp 独立触控热区而不干扰卡片主体点击。
class MoxtonCardQuickAction extends StatelessWidget {
  const MoxtonCardQuickAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.label,
    super.key,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final hasLabel = label != null && label!.isNotEmpty;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: Material(
          color: MoxtonColors.surfaceSelected,
          shape: hasLabel
              ? StadiumBorder(
                  side: BorderSide(
                    color: MoxtonColors.accent.withValues(alpha: 0.7),
                  ),
                )
              : CircleBorder(
                  side: BorderSide(
                    color: MoxtonColors.accent.withValues(alpha: 0.7),
                  ),
                ),
          child: InkWell(
            customBorder: hasLabel
                ? const StadiumBorder()
                : const CircleBorder(),
            onTap: onPressed,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: kMinInteractiveDimension,
                minHeight: kMinInteractiveDimension,
              ),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: hasLabel ? MoxtonSpacing.tight : 8,
                  vertical: 8,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      icon,
                      size: MoxtonIconSize.small,
                      color: MoxtonColors.accentBright,
                    ),
                    if (hasLabel) ...[
                      const SizedBox(width: 5),
                      Text(
                        label!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(color: MoxtonColors.accentBright),
                      ),
                    ],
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

/// 首页设备的公共交互。各产品提供自己的状态、摘要和快捷操作。
class MoxtonDeviceCard extends StatelessWidget {
  const MoxtonDeviceCard({
    required this.name,
    required this.serial,
    required this.zone,
    required this.icon,
    required this.status,
    required this.onOptions,
    this.onOpen,
    this.quickAction,
    this.details,
    this.onZoneTap,
    super.key,
  });

  final String name;
  final String serial;
  final String zone;
  final IconData icon;
  final Widget status;
  final VoidCallback onOptions;
  final VoidCallback? onOpen;
  final Widget? quickAction;
  final Widget? details;
  final VoidCallback? onZoneTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scope = MoxtonDeviceCardSelectionScope.maybeOf(context);
    final editing = scope?.editing == true;
    final selected = scope?.selected == true;
    final isLarge = scope?.isLarge == true;
    final card = MoxtonCard(
      onTap: editing ? scope?.onToggleSelect : onOpen,
      onLongPress: editing
          ? scope?.onToggleSelect
          : () {
              MoxtonHaptics.medium();
              (scope?.onLongPress ?? onOptions)();
            },
      backgroundColor: editing && selected
          ? MoxtonColors.surfaceSelected
          : MoxtonColors.surface,
      borderColor: editing && selected
          ? MoxtonColors.accentBright
          : MoxtonColors.border,
      padding: EdgeInsets.zero,
      child: AnimatedOpacity(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 160),
        opacity: editing && !selected ? 0.72 : 1.0,
        child: Stack(
          children: [
            if (isLarge)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: MoxtonSpacing.card,
                      end: MoxtonSpacing.inline,
                      top: 6,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Icon(
                          icon,
                          size: MoxtonIconSize.prominent,
                          color: MoxtonColors.accentBright,
                        ),
                        const SizedBox(width: MoxtonSpacing.tight),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                name,
                                style: text.titleMedium,
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (serial != name) ...[
                                const SizedBox(height: 2),
                                Text(
                                  serial,
                                  style: text.bodySmall,
                                  maxLines: 1,
                                  softWrap: false,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (editing)
                          Padding(
                            padding: const EdgeInsets.all(10),
                            child: AnimatedContainer(
                              duration: MediaQuery.disableAnimationsOf(context)
                                  ? Duration.zero
                                  : const Duration(milliseconds: 150),
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(
                                color: selected
                                    ? MoxtonColors.accentBright
                                    : MoxtonColors.surfaceRaised,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: selected
                                      ? MoxtonColors.accentBright
                                      : MoxtonColors.textMuted,
                                  width: 1.5,
                                ),
                              ),
                              child: selected
                                  ? const Icon(
                                      Icons.check,
                                      size: 16,
                                      color: MoxtonColors.accentOn,
                                    )
                                  : null,
                            ),
                          )
                        else
                          IconButton(
                            tooltip: RanchStrings.of(
                              context,
                            ).text('homeCardOptions', {'name': name}),
                            onPressed: onOptions,
                            icon: const Icon(
                              Icons.more_horiz,
                              color: MoxtonColors.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: EdgeInsetsDirectional.fromSTEB(
                      MoxtonSpacing.card,
                      0,
                      editing && selected && scope?.onQuickResize != null
                          ? MoxtonSpacing.card + 44
                          : MoxtonSpacing.card,
                      MoxtonSpacing.tight,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(
                            minHeight: kMinInteractiveDimension,
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: Wrap(
                                  spacing: MoxtonSpacing.tight,
                                  runSpacing: 2,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    status,
                                    MoxtonZoneBadge(
                                      label: zone,
                                      color: scope?.zoneColor,
                                      assigned: scope?.zoneColor != null,
                                      onTap: scope?.zoneColor == null
                                          ? null
                                          : (onZoneTap ?? scope?.onZoneTap),
                                    ),
                                  ],
                                ),
                              ),
                              if (!editing && quickAction != null) ...[
                                const SizedBox(width: MoxtonSpacing.iconGap),
                                quickAction!,
                              ],
                            ],
                          ),
                        ),
                        if (details != null) ...[
                          const SizedBox(height: MoxtonSpacing.iconGap),
                          const Divider(),
                          const SizedBox(height: MoxtonSpacing.iconGap),
                          details!,
                        ],
                      ],
                    ),
                  ),
                ],
              )
            else
              Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                          start: MoxtonSpacing.card,
                          end: MoxtonSpacing.inline,
                          top: MoxtonSpacing.inline,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              icon,
                              size: MoxtonIconSize.prominent,
                              color: MoxtonColors.accentBright,
                            ),
                            const Spacer(),
                            if (editing)
                              Padding(
                                padding: const EdgeInsets.all(10),
                                child: AnimatedContainer(
                                  duration:
                                      MediaQuery.disableAnimationsOf(context)
                                      ? Duration.zero
                                      : const Duration(milliseconds: 150),
                                  width: 24,
                                  height: 24,
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? MoxtonColors.accentBright
                                        : MoxtonColors.surfaceRaised,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: selected
                                          ? MoxtonColors.accentBright
                                          : MoxtonColors.textMuted,
                                      width: 1.5,
                                    ),
                                  ),
                                  child: selected
                                      ? const Icon(
                                          Icons.check,
                                          size: 16,
                                          color: MoxtonColors.accentOn,
                                        )
                                      : null,
                                ),
                              )
                            else
                              IconButton(
                                tooltip: RanchStrings.of(
                                  context,
                                ).text('homeCardOptions', {'name': name}),
                                onPressed: onOptions,
                                icon: const Icon(
                                  Icons.more_horiz,
                                  color: MoxtonColors.textSecondary,
                                ),
                              ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: MoxtonSpacing.card,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              name,
                              style: text.titleMedium,
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (serial != name) ...[
                              const SizedBox(height: MoxtonSpacing.inline),
                              Text(
                                serial,
                                style: text.bodySmall,
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                            MoxtonZoneBadge(
                              label: zone,
                              color: scope?.zoneColor,
                              assigned: scope?.zoneColor != null,
                              onTap: scope?.zoneColor == null
                                  ? null
                                  : (onZoneTap ?? scope?.onZoneTap),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      MoxtonSpacing.card,
                      0,
                      MoxtonSpacing.card,
                      MoxtonSpacing.card,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(
                            minHeight: kMinInteractiveDimension,
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(child: status),
                              if (!editing && quickAction != null) ...[
                                const SizedBox(width: MoxtonSpacing.inline),
                                quickAction!,
                              ],
                            ],
                          ),
                        ),
                        if (details != null) ...[
                          const SizedBox(height: MoxtonSpacing.tight),
                          const Divider(),
                          const SizedBox(height: MoxtonSpacing.tight),
                          details!,
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            if (editing && selected && scope?.onQuickResize != null)
              PositionedDirectional(
                end: 6,
                bottom: 6,
                child: Material(
                  color: MoxtonColors.surfaceRaised,
                  shape: const CircleBorder(
                    side: BorderSide(color: MoxtonColors.border),
                  ),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: scope!.onQuickResize,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Icon(
                        isLarge
                            ? Icons.close_fullscreen_rounded
                            : Icons.open_in_full_rounded,
                        size: MoxtonIconSize.small,
                        color: MoxtonColors.accentBright,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    return card;
  }
}

/// 三类牧场台账共用的分区入口标记。
class MoxtonZoneBadge extends StatelessWidget {
  const MoxtonZoneBadge({
    required this.label,
    this.color,
    this.assigned = true,
    this.onTap,
    super.key,
  });

  final String label;
  final Color? color;
  final bool assigned;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final iconColor = assigned
        ? (color ?? MoxtonColors.textSecondary)
        : MoxtonColors.textMuted;
    final badge = ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: onTap == null ? 32 : kMinInteractiveDimension,
        minWidth: onTap == null ? 0 : kMinInteractiveDimension,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            assigned ? Icons.fence_outlined : Icons.location_off_outlined,
            size: MoxtonIconSize.small,
            color: iconColor,
          ),
          const SizedBox(width: MoxtonSpacing.inline),
          Flexible(
            child: Text(
              label,
              style: Theme.of(
                context,
              ).textTheme.labelMedium?.copyWith(color: iconColor),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return badge;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(MoxtonRadius.control),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: MoxtonSpacing.inline),
          child: badge,
        ),
      ),
    );
  }
}
