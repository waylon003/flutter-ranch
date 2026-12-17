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
  bool searchable = false,
  String? clearLabel,
  VoidCallback? onClear,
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
          final options = items.where(
            (item) => label(item).toLowerCase().contains(filter),
          );
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (onClear != null && clearLabel != null)
                TextButton(
                  onPressed: () {
                    Navigator.pop(sheet);
                    onClear();
                  },
                  child: Text(clearLabel),
                ),
              if (options.isEmpty)
                Padding(
                  padding: MoxtonSpacing.cardPadding,
                  child: Text(strings.text('pickerEmpty')),
                ),
              for (final item in options)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: MoxtonPickerTile(
                    label: label(item),
                    selected: selected == item,
                    detail: detail?.call(item),
                    icon: icon?.call(item),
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
