import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

const ranchSupportedLocales = [Locale('zh', 'CN'), Locale('en', 'AU')];
const ranchLocalizationsDelegates = [
  GlobalMaterialLocalizations.delegate,
  GlobalCupertinoLocalizations.delegate,
  GlobalWidgetsLocalizations.delegate,
];
