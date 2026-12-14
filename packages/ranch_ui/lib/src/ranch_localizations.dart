import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'ranch_strings.dart';

const ranchSupportedLocales = [Locale('zh', 'CN'), Locale('en', 'AU')];
const ranchLocalizationsDelegates = <LocalizationsDelegate<dynamic>>[
  RanchStrings.delegate,
  GlobalMaterialLocalizations.delegate,
  GlobalCupertinoLocalizations.delegate,
  GlobalWidgetsLocalizations.delegate,
];
