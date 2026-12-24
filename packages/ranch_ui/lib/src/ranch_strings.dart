import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 来自 ranch_ui ARB 的轻量运行时字典，宿主与插件共用。
class RanchStrings {
  const RanchStrings(this.values);
  final Map<String, dynamic> values;
  String text(String key, [Map<String, Object> args = const {}]) {
    var value = values[key] as String? ?? key;
    for (final entry in args.entries) {
      value = value.replaceAll('{${entry.key}}', '${entry.value}');
    }
    return value;
  }

  static RanchStrings of(BuildContext context) =>
      Localizations.of<RanchStrings>(context, RanchStrings)!;
  static const delegate = _RanchStringsDelegate();
  static Future<RanchStrings> loadLocale(String locale) =>
      delegate.load(Locale(locale.startsWith('zh') ? 'zh' : 'en'));
}

class _RanchStringsDelegate extends LocalizationsDelegate<RanchStrings> {
  const _RanchStringsDelegate();
  static final _cache = <String, RanchStrings>{};
  @override
  bool isSupported(Locale locale) => ['zh', 'en'].contains(locale.languageCode);
  @override
  Future<RanchStrings> load(Locale locale) {
    final cached = _cache[locale.languageCode];
    if (cached != null) return SynchronousFuture(cached);
    return _load(locale.languageCode);
  }

  Future<RanchStrings> _load(String language) async {
    final data = await rootBundle.load(
      'packages/ranch_ui/lib/l10n/app_$language.arb',
    );
    final raw = utf8.decode(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
    final strings = RanchStrings(jsonDecode(raw) as Map<String, dynamic>);
    _cache[language] = strings;
    return strings;
  }

  @override
  bool shouldReload(_RanchStringsDelegate old) => false;
}
