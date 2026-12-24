import 'package:flutter/widgets.dart';

String formatWithholdingDate(BuildContext context, Object? value) {
  final raw = value?.toString() ?? '';
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(raw);
  if (match == null) return raw.isEmpty ? '—' : raw;
  final year = match.group(1)!;
  final month = match.group(2)!;
  final day = match.group(3)!;
  return Localizations.localeOf(context).languageCode == 'zh'
      ? '$year-$month-$day'
      : '$day/$month/$year';
}
