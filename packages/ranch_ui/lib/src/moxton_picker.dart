import 'package:flutter/material.dart';
import 'moxton_components.dart';
import 'moxton_haptics.dart';
import 'moxton_theme.dart';
import 'ranch_strings.dart';

Future<T?> showMoxtonPickerSheet<T>(
  BuildContext context, {
  required String title,
  required List<T> items,
  required String Function(T) label,
  T? selected,
  String? subtitle,
  String? Function(T)? detail,
  IconData? Function(T)? icon,
  Widget? Function(T)? leading,
  bool searchable = false,
  String? clearLabel,
  VoidCallback? onClear,
  String? emptyLabel,
  WidgetBuilder? footer,
}) async {
  final strings = RanchStrings.of(context);
  final query = ValueNotifier('');
  try {
    return await showMoxtonSheet<T>(
      context,
      (sheet) => ValueListenableBuilder(
        valueListenable: query,
        builder: (context, filter, _) {
          final options = items
              .where((item) => label(item).toLowerCase().contains(filter))
              .toList(growable: false);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (onClear != null && clearLabel != null && filter.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: MoxtonPickerTile(
                    label: clearLabel,
                    selected: selected == null,
                    onTap: () {
                      Navigator.pop(sheet);
                      onClear();
                    },
                  ),
                ),
              if (options.isEmpty)
                Padding(
                  padding: MoxtonSpacing.cardPadding,
                  child: Text(
                    filter.isEmpty
                        ? (emptyLabel ?? strings.text('pickerEmpty'))
                        : strings.text('pickerEmpty'),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              for (final item in options)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: MoxtonPickerTile(
                    label: label(item),
                    selected: selected == item,
                    detail: detail?.call(item),
                    icon: icon?.call(item),
                    leading: leading?.call(item),
                    onTap: () => Navigator.pop(sheet, item),
                  ),
                ),
            ],
          );
        },
      ),
      title: title,
      subtitle: subtitle,
      footer: footer,
      header: !searchable
          ? null
          : (_) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextField(
                decoration: InputDecoration(
                  hintText: strings.text('pickerSearch'),
                  prefixIcon: const Icon(Icons.search),
                ),
                onChanged: (s) => query.value = s.trim().toLowerCase(),
              ),
            ),
    );
  } finally {
    query.dispose();
  }
}

/// 统一表单选择框：外观与主题下 TextFormField 一致，右侧固定下箭头，
/// 点击前自动收起软键盘并拉起深色底部选择器（选项 > 6 项自动启用搜索，支持空态、清空与禁用态）。
class MoxtonSelectField<T> extends StatelessWidget {
  const MoxtonSelectField({
    super.key,
    required this.label,
    required this.items,
    required this.itemLabel,
    required this.onChanged,
    this.value,
    this.hint,
    this.sheetTitle,
    this.sheetSubtitle,
    this.itemDetail,
    this.itemIcon,
    this.itemLeading,
    this.prefixIcon,
    this.searchable,
    this.allowClear = false,
    this.clearLabel,
    this.emptyLabel,
    this.enabled = true,
    this.errorText,
  });

  final String label;
  final T? value;
  final List<T> items;
  final String Function(T) itemLabel;
  final ValueChanged<T?>? onChanged;
  final String? hint;
  final String? sheetTitle;
  final String? sheetSubtitle;
  final String? Function(T)? itemDetail;
  final IconData? Function(T)? itemIcon;
  final Widget? Function(T)? itemLeading;
  final Widget? prefixIcon;
  final bool? searchable;
  final bool allowClear;
  final String? clearLabel;
  final String? emptyLabel;
  final bool enabled;
  final String? errorText;

  Future<void> _open(BuildContext context) async {
    if (!enabled || onChanged == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    MoxtonHaptics.selection();
    final strings = RanchStrings.of(context);
    var cleared = false;
    final hasValidSelection = value != null && items.contains(value);
    final chosen = await showMoxtonPickerSheet<T>(
      context,
      title: sheetTitle ?? label,
      subtitle: sheetSubtitle,
      items: items,
      selected: hasValidSelection ? value : null,
      label: itemLabel,
      detail: itemDetail,
      icon: itemIcon,
      leading: itemLeading,
      searchable: searchable ?? items.length > 6,
      clearLabel: allowClear
          ? (clearLabel ?? hint ?? strings.text('filterClearAll'))
          : null,
      onClear: allowClear
          ? () {
              cleared = true;
            }
          : null,
      emptyLabel: emptyLabel,
    );
    if (cleared) {
      onChanged!(null);
    } else if (chosen != null) {
      onChanged!(chosen);
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = enabled && onChanged != null;
    final hasSelection = value != null && items.contains(value);
    final selectedText = hasSelection ? itemLabel(value as T) : null;
    final displayText = selectedText ?? hint;
    final hasDisplay = displayText != null && displayText.isNotEmpty;
    final selectedLeading = hasSelection ? itemLeading?.call(value as T) : null;
    final textTheme = Theme.of(context).textTheme;
    final valueColor = !active
        ? MoxtonColors.textMuted
        : hasSelection
        ? MoxtonColors.textPrimary
        : MoxtonColors.textSecondary;

    return Semantics(
      button: true,
      enabled: active,
      label: label,
      value: displayText,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(MoxtonRadius.control),
          onTap: active ? () => _open(context) : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimension,
            ),
            child: InputDecorator(
              isEmpty: !hasDisplay,
              decoration: InputDecoration(
                labelText: label,
                errorText: errorText,
                enabled: active,
                prefixIcon: prefixIcon,
                suffixIcon: Icon(
                  Icons.expand_more,
                  size: MoxtonIconSize.regular,
                  color: active
                      ? MoxtonColors.textSecondary
                      : MoxtonColors.textMuted,
                ),
              ),
              child: hasDisplay
                  ? Row(
                      children: [
                        if (selectedLeading != null) ...[
                          selectedLeading,
                          const SizedBox(width: MoxtonSpacing.iconGap),
                        ],
                        Expanded(
                          child: Text(
                            displayText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodyLarge?.copyWith(
                              color: valueColor,
                            ),
                          ),
                        ),
                      ],
                    )
                  : const SizedBox(height: 24),
            ),
          ),
        ),
      ),
    );
  }
}

/// 统一深色主题日期选择器封装（复用 MoxtonColors，点击前自动收起软键盘）。
Future<DateTime?> showMoxtonDatePicker(
  BuildContext context, {
  required DateTime initialDate,
  required DateTime firstDate,
  required DateTime lastDate,
  DateTime? currentDate,
  String? helpText,
  String? cancelText,
  String? confirmText,
  DatePickerEntryMode initialEntryMode = DatePickerEntryMode.calendar,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  return showDatePicker(
    context: context,
    useRootNavigator: true,
    barrierColor: MoxtonColors.dialogBarrier,
    initialDate: initialDate,
    firstDate: firstDate,
    lastDate: lastDate,
    currentDate: currentDate,
    helpText: helpText,
    cancelText: cancelText,
    confirmText: confirmText,
    initialEntryMode: initialEntryMode,
    builder: (dialogContext, child) {
      final base = moxtonTheme();
      final themed = base.copyWith(
        datePickerTheme: DatePickerThemeData(
          backgroundColor: MoxtonColors.surfaceRaised,
          surfaceTintColor: Colors.transparent,
          headerBackgroundColor: MoxtonColors.surface,
          headerForegroundColor: MoxtonColors.textPrimary,
          dividerColor: MoxtonColors.border,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(MoxtonRadius.card),
            side: const BorderSide(color: MoxtonColors.border),
          ),
          weekdayStyle: base.textTheme.labelMedium?.copyWith(
            color: MoxtonColors.textSecondary,
            fontFeatures: MoxtonType.figures,
          ),
          dayStyle: base.textTheme.bodyMedium?.copyWith(
            fontFeatures: MoxtonType.figures,
          ),
          yearStyle: base.textTheme.bodyMedium?.copyWith(
            fontFeatures: MoxtonType.figures,
          ),
          dayForegroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return MoxtonColors.accentOn;
            }
            if (states.contains(WidgetState.disabled)) {
              return MoxtonColors.textMuted;
            }
            return MoxtonColors.textPrimary;
          }),
          dayBackgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? MoxtonColors.accentBright
                : null,
          ),
          todayForegroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? MoxtonColors.accentOn
                : MoxtonColors.accentBright,
          ),
          todayBackgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? MoxtonColors.accentBright
                : Colors.transparent,
          ),
          todayBorder: const BorderSide(color: MoxtonColors.accentBright),
          yearForegroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return MoxtonColors.accentOn;
            }
            if (states.contains(WidgetState.disabled)) {
              return MoxtonColors.textMuted;
            }
            return MoxtonColors.textPrimary;
          }),
          yearBackgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? MoxtonColors.accentBright
                : null,
          ),
        ),
      );
      return Theme(data: themed, child: child!);
    },
  );
}

class MoxtonPickerTile extends StatelessWidget {
  const MoxtonPickerTile({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.leading,
    this.detail,
  });
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final Widget? leading;
  final IconData? icon;
  final String? detail;
  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    child: MoxtonCard(
      borderRadius: MoxtonRadius.control,
      padding: MoxtonSpacing.controlPadding,
      backgroundColor: selected
          ? MoxtonColors.surfaceSelected
          : MoxtonColors.surface,
      borderColor: selected
          ? MoxtonColors.accentBright.withValues(alpha: .4)
          : MoxtonColors.border,
      onTap: onTap == null
          ? null
          : () {
              MoxtonHaptics.selection();
              onTap!();
            },
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 24),
        child: Row(
          children: [
            if (icon != null || leading != null) ...[
              leading ?? Icon(icon),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: Theme.of(context).textTheme.labelLarge),
                  if (detail != null)
                    Text(detail!, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
            if (selected)
              const Icon(Icons.check_rounded, color: MoxtonColors.accentBright),
          ],
        ),
      ),
    ),
  );
}
