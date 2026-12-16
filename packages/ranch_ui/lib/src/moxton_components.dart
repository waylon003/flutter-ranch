import 'package:flutter/material.dart';

import 'moxton_theme.dart';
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
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            if (subtitle != null) ...[
              const SizedBox(height: MoxtonSpacing.inline),
              Text(subtitle!, style: Theme.of(context).textTheme.bodyMedium),
            ],
          ],
        ),
      ),
      if (trailing != null) ...[
        const SizedBox(width: MoxtonSpacing.tight),
        trailing!,
      ],
    ],
  );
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

/// 供后续云端登录入口使用的 Moxton 品牌表单。
///
/// 组件不管理认证状态或网络请求，由宿主在接入 Go 登录流程时提供回调。
class MoxtonSignInCard extends StatelessWidget {
  const MoxtonSignInCard({
    required this.onSubmit,
    required this.onRequestCode,
    this.footer,
    super.key,
  });

  final VoidCallback onSubmit;
  final VoidCallback onRequestCode;
  final Widget? footer;

  @override
  Widget build(BuildContext context) => MoxtonCard(
    backgroundColor: MoxtonColors.surface,
    borderRadius: MoxtonRadius.large,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Center(child: MoxtonBrandMark()),
        const SizedBox(height: MoxtonSpacing.section),
        TextField(
          keyboardType: TextInputType.phone,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.person_outline),
            hintText: RanchStrings.of(context).text('uiPhoneOrEmail933f83'),
          ),
        ),
        const SizedBox(height: MoxtonSpacing.tight),
        Row(
          children: [
            Expanded(
              child: TextField(
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.pin_outlined),
                  hintText: RanchStrings.of(
                    context,
                  ).text('uiVerificationCodeb9766e'),
                ),
              ),
            ),
            const SizedBox(width: MoxtonSpacing.tight),
            TextButton(
              onPressed: onRequestCode,
              child: Text(RanchStrings.of(context).text('uiGetCode089397')),
            ),
          ],
        ),
        const SizedBox(height: MoxtonSpacing.regular),
        FilledButton(
          onPressed: onSubmit,
          child: Text(RanchStrings.of(context).text('uiSignInRegisterd85627')),
        ),
        if (footer != null) ...[
          const SizedBox(height: MoxtonSpacing.tight),
          footer!,
        ],
      ],
    ),
  );
}

class MoxtonZoneTab extends StatelessWidget {
  const MoxtonZoneTab({
    required this.label,
    required this.selected,
    required this.onTap,
    super.key,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => ChoiceChip(
    selected: selected,
    showCheckmark: false,
    onSelected: (_) => onTap(),
    label: Text(
      label,
      style: Theme.of(context).textTheme.titleSmall?.copyWith(
        color: selected
            ? MoxtonColors.accentBright
            : MoxtonColors.textSecondary,
      ),
    ),
    side: BorderSide(
      color: selected ? MoxtonColors.accent : MoxtonColors.border,
    ),
  );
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
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: MoxtonColors.surfaceRaised,
      borderRadius: BorderRadius.circular(MoxtonRadius.control),
      border: Border.all(color: MoxtonColors.border),
    ),
    child: Padding(
      padding: const EdgeInsetsDirectional.only(
        start: MoxtonSpacing.tight,
        end: MoxtonSpacing.iconGap,
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String?>(
          value: value,
          isExpanded: true,
          hint: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          dropdownColor: MoxtonColors.surfaceRaised,
          borderRadius: BorderRadius.circular(MoxtonRadius.control),
          icon: const Icon(Icons.expand_more, size: MoxtonIconSize.regular),
          iconEnabledColor: MoxtonColors.textSecondary,
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(color: MoxtonColors.textPrimary),
          items: [
            DropdownMenuItem<String?>(
              value: null,
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            for (final item in items)
              DropdownMenuItem<String?>(
                value: item,
                child: Text(
                  labels[item] ?? item,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: onChanged,
        ),
      ),
    ),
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

/// 统一在根导航层弹出的底部选择器／短表单，保证覆盖底部 Tab 并适配安全区与键盘。
Future<T?> showMoxtonSheet<T>(BuildContext context, WidgetBuilder builder) =>
    showModalBottomSheet<T>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
        ),
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.only(bottom: MoxtonSpacing.regular),
          child: SingleChildScrollView(
            padding: MoxtonSpacing.pageSides,
            child: builder(sheetContext),
          ),
        ),
      ),
    );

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
    this.details,
    super.key,
  });

  final String name;
  final String serial;
  final String zone;
  final IconData icon;
  final Widget status;
  final VoidCallback onOptions;
  final VoidCallback? onOpen;
  final Widget? details;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return MoxtonCard(
      onTap: onOpen,
      onLongPress: onOptions,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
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
            padding: const EdgeInsets.fromLTRB(
              MoxtonSpacing.card,
              0,
              MoxtonSpacing.card,
              MoxtonSpacing.card,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: text.titleMedium,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (serial != name) ...[
                  const SizedBox(height: MoxtonSpacing.inline),
                  Text(
                    serial,
                    style: text.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                const SizedBox(height: MoxtonSpacing.iconGap),
                Row(
                  children: [
                    const Icon(
                      Icons.place_outlined,
                      size: 14,
                      color: MoxtonColors.textMuted,
                    ),
                    const SizedBox(width: MoxtonSpacing.inline),
                    Expanded(
                      child: Text(
                        zone,
                        style: text.labelSmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: MoxtonSpacing.iconGap),
                status,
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
    );
  }
}
