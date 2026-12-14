// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get appTitle => 'Moxton 牧场';

  @override
  String get pasture => '牧场';

  @override
  String get reports => '报告';

  @override
  String get profile => '我的';

  @override
  String get pastureHome => '牧场首页';

  @override
  String get reportHome => '报告首页';

  @override
  String get profileHome => '个人中心';

  @override
  String get signInRequired => '请先登录';

  @override
  String get ranchRequired => '请先选择牧场';

  @override
  String get deviceReconnect => '请扫描测毛仪重新连接';
}

/// The translations for Chinese, as used in China (`zh_CN`).
class AppLocalizationsZhCn extends AppLocalizationsZh {
  AppLocalizationsZhCn() : super('zh_CN');

  @override
  String get appTitle => 'Moxton 牧场';

  @override
  String get pasture => '牧场';

  @override
  String get reports => '报告';

  @override
  String get profile => '我的';

  @override
  String get pastureHome => '牧场首页';

  @override
  String get reportHome => '报告首页';

  @override
  String get profileHome => '个人中心';

  @override
  String get signInRequired => '请先登录';

  @override
  String get ranchRequired => '请先选择牧场';

  @override
  String get deviceReconnect => '请扫描测毛仪重新连接';
}
