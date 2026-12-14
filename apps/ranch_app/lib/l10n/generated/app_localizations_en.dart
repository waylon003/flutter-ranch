// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Moxton Ranch';

  @override
  String get pasture => 'Ranch';

  @override
  String get reports => 'Reports';

  @override
  String get profile => 'Profile';

  @override
  String get pastureHome => 'Ranch home';

  @override
  String get reportHome => 'Reports home';

  @override
  String get profileHome => 'Profile';

  @override
  String get signInRequired => 'Sign in to continue';

  @override
  String get ranchRequired => 'Select a ranch to continue';

  @override
  String get deviceReconnect => 'Scan the analyzer to reconnect';
}

/// The translations for English, as used in Australia (`en_AU`).
class AppLocalizationsEnAu extends AppLocalizationsEn {
  AppLocalizationsEnAu() : super('en_AU');

  @override
  String get appTitle => 'Moxton Ranch';

  @override
  String get pasture => 'Ranch';

  @override
  String get reports => 'Reports';

  @override
  String get profile => 'Profile';

  @override
  String get pastureHome => 'Ranch home';

  @override
  String get reportHome => 'Reports home';

  @override
  String get profileHome => 'Profile';

  @override
  String get signInRequired => 'Sign in to continue';

  @override
  String get ranchRequired => 'Select a ranch to continue';

  @override
  String get deviceReconnect => 'Scan the analyzer to reconnect';
}
