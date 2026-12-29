import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('en', 'AU'),
    Locale('zh'),
    Locale('zh', 'CN'),
  ];

  /// No description provided for @appTitle.
  ///
  /// In en_AU, this message translates to:
  /// **'Moxton Ranch'**
  String get appTitle;

  /// No description provided for @pasture.
  ///
  /// In en_AU, this message translates to:
  /// **'Farm'**
  String get pasture;

  /// No description provided for @reports.
  ///
  /// In en_AU, this message translates to:
  /// **'Reports'**
  String get reports;

  /// No description provided for @profile.
  ///
  /// In en_AU, this message translates to:
  /// **'Profile'**
  String get profile;

  /// No description provided for @pastureHome.
  ///
  /// In en_AU, this message translates to:
  /// **'Farm home'**
  String get pastureHome;

  /// No description provided for @reportHome.
  ///
  /// In en_AU, this message translates to:
  /// **'Reports home'**
  String get reportHome;

  /// No description provided for @profileHome.
  ///
  /// In en_AU, this message translates to:
  /// **'Profile'**
  String get profileHome;

  /// No description provided for @signInRequired.
  ///
  /// In en_AU, this message translates to:
  /// **'Sign in to continue'**
  String get signInRequired;

  /// No description provided for @ranchRequired.
  ///
  /// In en_AU, this message translates to:
  /// **'Select a farm to continue'**
  String get ranchRequired;

  /// No description provided for @deviceReconnect.
  ///
  /// In en_AU, this message translates to:
  /// **'Scan the analyser to reconnect'**
  String get deviceReconnect;

  /// No description provided for @calendarTitle.
  ///
  /// In en_AU, this message translates to:
  /// **'Farm calendar'**
  String get calendarTitle;

  /// No description provided for @calendarTask.
  ///
  /// In en_AU, this message translates to:
  /// **'Tasks'**
  String get calendarTask;

  /// No description provided for @calendarMovement.
  ///
  /// In en_AU, this message translates to:
  /// **'Livestock movement'**
  String get calendarMovement;

  /// No description provided for @calendarNote.
  ///
  /// In en_AU, this message translates to:
  /// **'Note'**
  String get calendarNote;

  /// No description provided for @calendarLeave.
  ///
  /// In en_AU, this message translates to:
  /// **'Leave'**
  String get calendarLeave;

  /// No description provided for @calendarRainfall.
  ///
  /// In en_AU, this message translates to:
  /// **'Rainfall'**
  String get calendarRainfall;

  /// No description provided for @calendarAdd.
  ///
  /// In en_AU, this message translates to:
  /// **'Add farm log'**
  String get calendarAdd;

  /// No description provided for @calendarEmpty.
  ///
  /// In en_AU, this message translates to:
  /// **'No calendar entries'**
  String get calendarEmpty;

  /// No description provided for @calendarDate.
  ///
  /// In en_AU, this message translates to:
  /// **'Date'**
  String get calendarDate;

  /// No description provided for @calendarType.
  ///
  /// In en_AU, this message translates to:
  /// **'Type'**
  String get calendarType;

  /// No description provided for @calendarTitleField.
  ///
  /// In en_AU, this message translates to:
  /// **'Title'**
  String get calendarTitleField;

  /// No description provided for @calendarContent.
  ///
  /// In en_AU, this message translates to:
  /// **'Details'**
  String get calendarContent;

  /// No description provided for @calendarRainMm.
  ///
  /// In en_AU, this message translates to:
  /// **'Rainfall (mm)'**
  String get calendarRainMm;

  /// No description provided for @calendarSave.
  ///
  /// In en_AU, this message translates to:
  /// **'Save'**
  String get calendarSave;

  /// No description provided for @calendarInvalidRain.
  ///
  /// In en_AU, this message translates to:
  /// **'Enter a rainfall reading between 0 and 99,999.9 mm.'**
  String get calendarInvalidRain;

  /// No description provided for @calendarSynced.
  ///
  /// In en_AU, this message translates to:
  /// **'Entry saved'**
  String get calendarSynced;

  /// No description provided for @calendarOffline.
  ///
  /// In en_AU, this message translates to:
  /// **'Saved offline. This entry will sync when you reconnect.'**
  String get calendarOffline;

  /// No description provided for @calendarLoading.
  ///
  /// In en_AU, this message translates to:
  /// **'Loading calendar'**
  String get calendarLoading;

  /// No description provided for @calendarError.
  ///
  /// In en_AU, this message translates to:
  /// **'Couldn’t load the calendar. Try again.'**
  String get calendarError;

  /// No description provided for @calendarAll.
  ///
  /// In en_AU, this message translates to:
  /// **'All'**
  String get calendarAll;

  /// No description provided for @fixedAssets.
  ///
  /// In en_AU, this message translates to:
  /// **'Fixed assets'**
  String get fixedAssets;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'zh'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when language+country codes are specified.
  switch (locale.languageCode) {
    case 'en':
      {
        switch (locale.countryCode) {
          case 'AU':
            return AppLocalizationsEnAu();
        }
        break;
      }
    case 'zh':
      {
        switch (locale.countryCode) {
          case 'CN':
            return AppLocalizationsZhCn();
        }
        break;
      }
  }

  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
