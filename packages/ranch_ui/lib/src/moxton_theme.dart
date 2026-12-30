import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'moxton_transitions.dart';

abstract final class MoxtonColors {
  static const taskBarrier = Color(0xB3101010);
  static const sheetBarrier = Color(0xB3000000);
  static const dialogBarrier = Color(0xB8000000);
  static const shimmer = Color(0xFF2C2C2C);
  static const offline = Color(0xFFABBECB);
  static const canvas = Color(0xFF101010);
  static const surface = Color(0xFF1B1B1B);
  static const surfaceRaised = Color(0xFF242424);
  static const surfaceSelected = Color(0xFF33261D);
  static const border = Color(0xFF343434);
  static const textPrimary = Color(0xFFF5F2EE);
  static const textSecondary = Color(0xFFB1ADA8);
  static const textMuted = Color(0xFF9A9590);
  static const accent = Color(0xFFE98235);
  static const accentBright = Color(0xFFF39A50);
  static const accentOn = Color(0xFF1B1008);
  static const accentDeep = Color(0xFFB94F12);
  static const success = Color(0xFF83C9A5);
  static const warning = Color(0xFFF2C26B);
  static const error = Color(0xFFFF8278);
  static const info = Color(0xFF91BDE0);
  static const chartGrid = Color(0x12FFFFFF);
  static const overlay = Color(0xF21B1B1B);
  static const chartBar = Color(0xFFF08B42);
  static const chartBarSoft = Color(0xFFC56328);

  /// 与 Web 地图 coloring.ts 共用的土地用途色序。
  static const mapUnassigned = Color(0xFF8C8984);
  static const landUsePalette = <String, Color>{
    'PASTURE': Color(0xFF3FB97A),
    'CROP': Color(0xFFE8B838),
    'FODDER': Color(0xFF79C753),
    'YARD': Color(0xFF7E8B99),
    'OTHER': Color(0xFF9E86D8),
  };

  /// 跨端同步的 8 色卫星地图分区调色板（与 Web 后台 zoneColors.ts 保持完全一致）。
  static const zonePalette = <Color>[
    Color(0xFFF39A50), // 品牌琥珀橙
    Color(0xFF4DA6FF), // 晴空钴蓝
    Color(0xFF5BD196), // 牧草翠绿
    Color(0xFFE8C547), // 麦穗金黄
    Color(0xFFB58BFF), // 薰衣紫罗兰
    Color(0xFF4FD1D9), // 溪流青碧
    Color(0xFFFF7B89), // 晚霞珊瑚红
    Color(0xFFA8D85B), // 春野青柠
  ];

  /// 按全牧场分区 ID 升序稳定映射颜色，确保前 8 个分区互不撞色且 App/Web 同色。
  static Color zoneColor(String zoneId, Iterable<String> allZoneIds) {
    final sorted = allZoneIds.toSet().toList()..sort();
    final index = sorted.indexOf(zoneId);
    if (index >= 0) return zonePalette[index % zonePalette.length];
    return zonePalette.first;
  }
}

/// 离线长图和 A4 报告使用独立的浅色印刷样式，不继承屏幕深色主题。
abstract final class MoxtonReportStyle {
  static const paper = Color(0xFFFFFFFF);
  static const surface = Color(0xFFF5F6F8);
  static const ink = Color(0xFF202124);
  static const secondary = Color(0xFF50545B);
  static const warning = Color(0xFF9C482E);
  static const bar = MoxtonColors.accentDeep;
  static const radius = 12.0;
  static const imageWidth = 1080.0;
  static const imageHeaderHeight = 190.0;
  static const imageRecordHeight = 560.0;
  static const imageMaxHeight = 8192;
  static const imageTitle = 36.0;
  static const imageBody = 22.0;
  static const imageLabel = 20.0;
  static const imageCaption = 17.0;
  static const pdfTitle = 20.0;
  static const pdfCaption = 9.0;
  static const pdfChartHeight = 40.0;
}

abstract final class MoxtonSpacing {
  // 仅用于图标、标签和数值内部，页面布局使用下面三档间距。
  static const inline = 4.0;
  static const iconGap = 8.0;
  static const tight = 12.0;
  static const regular = 16.0;
  static const section = 24.0;

  static const page = 20.0;
  static const login = 24.0;
  static const map = 16.0;
  static const card = 16.0;
  static const pageSides = EdgeInsets.symmetric(horizontal: page);
  static const cardPadding = EdgeInsets.all(card);
  static const controlPadding = EdgeInsets.symmetric(
    horizontal: regular,
    vertical: tight,
  );
  static const mapPadding = EdgeInsets.all(map);
  static const mapActionOffset = tight * 2 + kMinInteractiveDimension;

  // AppBar 或 SafeArea 已处理顶部。底部系统留白与滚动末端留白取较大值。
  static EdgeInsets pageInsets(BuildContext context, {double top = tight}) {
    final safe = MediaQuery.paddingOf(context);
    return EdgeInsets.fromLTRB(
      safe.left + page,
      top,
      safe.right + page,
      safe.bottom > regular ? safe.bottom : regular,
    );
  }
}

abstract final class MoxtonType {
  static const figures = [FontFeature.tabularFigures()];
  static const value = TextStyle(
    fontFeatures: figures,
    fontSize: 30,
    height: 1.15,
    fontWeight: FontWeight.w700,
    color: MoxtonColors.textPrimary,
  );
  static const count = TextStyle(
    fontFeatures: figures,
    fontSize: 20,
    height: 1.2,
    fontWeight: FontWeight.w600,
    color: MoxtonColors.textPrimary,
  );
  static const unit = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w500,
    color: MoxtonColors.textSecondary,
  );
  static const axis = TextStyle(
    fontFeatures: figures,
    fontSize: 11,
    height: 1.2,
    color: MoxtonColors.textSecondary,
  );
  static const tooltip = TextStyle(
    fontFeatures: figures,
    fontSize: 13,
    fontWeight: FontWeight.w600,
    color: MoxtonColors.textPrimary,
  );
}

abstract final class MoxtonRadius {
  static const bar = BorderRadius.vertical(top: Radius.circular(3));
  static const label = 6.0;
  static const control = 10.0;
  static const card = 14.0;
  static const large = 20.0;
  static const pill = 999.0;
}

abstract final class MoxtonIconSize {
  static const empty = 36.0;
  static const small = 16.0;
  static const regular = 20.0;
  static const navigation = 28.0;
  static const prominent = 24.0;
}

ThemeData moxtonTheme({Brightness brightness = Brightness.dark}) {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: MoxtonColors.accent,
        brightness: brightness,
        surface: MoxtonColors.surface,
        error: MoxtonColors.error,
      ).copyWith(
        primary: MoxtonColors.accentBright,
        onPrimary: MoxtonColors.accentOn,
        primaryContainer: MoxtonColors.surfaceSelected,
        onPrimaryContainer: MoxtonColors.accentBright,
        secondary: MoxtonColors.info,
        onSecondary: MoxtonColors.canvas,
        tertiary: MoxtonColors.success,
        onTertiary: MoxtonColors.canvas,
        error: MoxtonColors.error,
        onError: MoxtonColors.canvas,
        surface: MoxtonColors.surface,
        onSurface: MoxtonColors.textPrimary,
        surfaceContainerLowest: MoxtonColors.canvas,
        surfaceContainerLow: MoxtonColors.surface,
        surfaceContainer: MoxtonColors.surfaceRaised,
        surfaceContainerHigh: const Color(0xFF2D2D2D),
        surfaceContainerHighest: const Color(0xFF363636),
        outline: MoxtonColors.border,
        outlineVariant: const Color(0xFF292929),
        shadow: Colors.black,
        scrim: Colors.black,
      );

  final baseTextTheme = ThemeData(brightness: brightness).textTheme;
  final textTheme = baseTextTheme.copyWith(
    headlineSmall: baseTextTheme.headlineSmall?.copyWith(
      color: MoxtonColors.textPrimary,
      fontFeatures: MoxtonType.figures,
      fontSize: 27,
      fontWeight: FontWeight.w600,
      height: 1.15,
    ),
    titleLarge: baseTextTheme.titleLarge?.copyWith(
      color: MoxtonColors.textPrimary,
      fontFeatures: MoxtonType.figures,
      fontSize: 21,
      fontWeight: FontWeight.w600,
    ),
    titleMedium: baseTextTheme.titleMedium?.copyWith(
      color: MoxtonColors.textPrimary,
      fontFeatures: MoxtonType.figures,
      fontSize: 17,
      fontWeight: FontWeight.w600,
    ),
    bodyLarge: baseTextTheme.bodyLarge?.copyWith(
      color: MoxtonColors.textPrimary,
      fontFeatures: MoxtonType.figures,
      fontSize: 17,
      height: 1.45,
    ),
    bodyMedium: baseTextTheme.bodyMedium?.copyWith(
      color: MoxtonColors.textSecondary,
      fontFeatures: MoxtonType.figures,
      fontSize: 15,
      height: 1.4,
    ),
    bodySmall: baseTextTheme.bodySmall?.copyWith(
      color: MoxtonColors.textSecondary,
      fontFeatures: MoxtonType.figures,
      fontSize: 13,
      height: 1.35,
    ),
    labelSmall: baseTextTheme.labelSmall?.copyWith(
      color: MoxtonColors.textSecondary,
      fontFeatures: MoxtonType.figures,
      fontSize: 12,
    ),
    labelMedium: baseTextTheme.labelMedium?.copyWith(
      color: MoxtonColors.textSecondary,
      fontFeatures: MoxtonType.figures,
      fontSize: 13,
    ),
    labelLarge: baseTextTheme.labelLarge?.copyWith(
      color: MoxtonColors.textPrimary,
      fontFeatures: MoxtonType.figures,
      fontSize: 15,
      fontWeight: FontWeight.w600,
    ),
  );

  return ThemeData(
    useMaterial3: true,
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: MoxtonTransitions(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
      },
    ),
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: MoxtonColors.canvas,
    canvasColor: MoxtonColors.canvas,
    textTheme: textTheme,
    dividerColor: MoxtonColors.border,
    iconTheme: const IconThemeData(
      size: MoxtonIconSize.regular,
      color: MoxtonColors.textSecondary,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: MoxtonColors.surfaceRaised,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: MoxtonColors.textMuted,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(MoxtonRadius.large),
        ),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: MoxtonColors.surfaceRaised,
      surfaceTintColor: Colors.transparent,
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(MoxtonRadius.control),
        side: const BorderSide(color: MoxtonColors.border),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: MoxtonColors.surfaceRaised,
      contentTextStyle: textTheme.bodyMedium?.copyWith(
        color: MoxtonColors.textPrimary,
      ),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(MoxtonRadius.control),
        side: const BorderSide(color: MoxtonColors.border),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        backgroundColor: MoxtonColors.surfaceRaised,
        foregroundColor: MoxtonColors.textSecondary,
        selectedBackgroundColor: MoxtonColors.surfaceSelected,
        selectedForegroundColor: MoxtonColors.accentBright,
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: MoxtonSpacing.iconGap),
        side: const BorderSide(color: MoxtonColors.border),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MoxtonRadius.control),
        ),
      ),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(MoxtonSpacing.inline),
      ),
      side: const BorderSide(color: MoxtonColors.textMuted, width: 1.5),
      checkColor: const WidgetStatePropertyAll(MoxtonColors.accentOn),
    ),
    expansionTileTheme: ExpansionTileThemeData(
      tilePadding: EdgeInsets.zero,
      shape: const Border(),
      collapsedShape: const Border(),
      textColor: MoxtonColors.textPrimary,
      collapsedTextColor: MoxtonColors.textPrimary,
      iconColor: MoxtonColors.textSecondary,
      collapsedIconColor: MoxtonColors.textSecondary,
    ),
    splashColor: MoxtonColors.accent.withValues(alpha: 0.12),
    highlightColor: MoxtonColors.accent.withValues(alpha: 0.08),
    appBarTheme: AppBarTheme(
      backgroundColor: MoxtonColors.canvas,
      foregroundColor: MoxtonColors.textPrimary,
      elevation: 0,
      centerTitle: false,
      titleSpacing: MoxtonSpacing.page,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: textTheme.titleLarge,
      iconTheme: const IconThemeData(
        color: MoxtonColors.textPrimary,
        size: MoxtonIconSize.prominent,
      ),
      systemOverlayStyle: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        systemNavigationBarColor: MoxtonColors.surface,
        systemNavigationBarIconBrightness: Brightness.light,
        systemNavigationBarDividerColor: MoxtonColors.surface,
      ),
    ),
    cardTheme: CardThemeData(
      color: MoxtonColors.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(MoxtonRadius.card),
        side: const BorderSide(color: MoxtonColors.border),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        backgroundColor: MoxtonColors.accentBright,
        foregroundColor: MoxtonColors.accentOn,
        disabledBackgroundColor: MoxtonColors.surfaceRaised,
        disabledForegroundColor: MoxtonColors.textMuted,
        padding: MoxtonSpacing.controlPadding,
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MoxtonRadius.control),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        foregroundColor: MoxtonColors.textPrimary,
        side: const BorderSide(color: MoxtonColors.border),
        padding: MoxtonSpacing.controlPadding,
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MoxtonRadius.control),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        foregroundColor: MoxtonColors.accentBright,
        textStyle: const TextStyle(
          fontWeight: FontWeight.w600,
          fontFeatures: MoxtonType.figures,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MoxtonRadius.control),
        ),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(48, 48),
        foregroundColor: MoxtonColors.textPrimary,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: MoxtonColors.surfaceRaised,
      contentPadding: MoxtonSpacing.cardPadding,
      hintStyle: const TextStyle(color: MoxtonColors.textMuted),
      prefixIconColor: MoxtonColors.textSecondary,
      errorMaxLines: 1,
      errorStyle: textTheme.bodySmall?.copyWith(color: MoxtonColors.error),
      labelStyle: textTheme.bodyMedium,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(MoxtonRadius.control),
        borderSide: const BorderSide(color: MoxtonColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(MoxtonRadius.control),
        borderSide: const BorderSide(color: MoxtonColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(MoxtonRadius.control),
        borderSide: const BorderSide(
          color: MoxtonColors.accentBright,
          width: 1.5,
        ),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(MoxtonRadius.control),
        borderSide: const BorderSide(color: MoxtonColors.error),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 76,
      backgroundColor: MoxtonColors.surface,
      elevation: 0,
      indicatorColor: Colors.transparent,
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          size: MoxtonIconSize.navigation,
          color: selected
              ? MoxtonColors.accentBright
              : MoxtonColors.textSecondary,
        );
      }),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 12,
          height: 1.15,
          overflow: TextOverflow.ellipsis,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          color: selected
              ? MoxtonColors.accentBright
              : MoxtonColors.textSecondary,
        );
      }),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: MoxtonColors.surfaceRaised,
      selectedColor: MoxtonColors.surfaceSelected,
      disabledColor: MoxtonColors.surface,
      labelStyle: const TextStyle(color: MoxtonColors.textSecondary),
      secondaryLabelStyle: const TextStyle(color: MoxtonColors.accentBright),
      side: const BorderSide(color: MoxtonColors.border),
      shape: const StadiumBorder(),
      padding: const EdgeInsets.symmetric(
        horizontal: MoxtonSpacing.iconGap,
        vertical: MoxtonSpacing.inline,
      ),
    ),
    dropdownMenuTheme: DropdownMenuThemeData(
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: MoxtonColors.surfaceRaised,
        constraints: const BoxConstraints(minHeight: 48),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(MoxtonRadius.control),
          borderSide: const BorderSide(color: MoxtonColors.border),
        ),
      ),
      menuStyle: MenuStyle(
        backgroundColor: const WidgetStatePropertyAll(
          MoxtonColors.surfaceRaised,
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(MoxtonRadius.control),
            side: const BorderSide(color: MoxtonColors.border),
          ),
        ),
      ),
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: MoxtonColors.textSecondary,
      minTileHeight: kMinInteractiveDimension,
      horizontalTitleGap: MoxtonSpacing.tight,
      textColor: MoxtonColors.textPrimary,
      minVerticalPadding: MoxtonSpacing.tight,
      contentPadding: EdgeInsets.symmetric(horizontal: MoxtonSpacing.card),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: MoxtonColors.surfaceRaised,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(MoxtonRadius.card),
        side: const BorderSide(color: MoxtonColors.border),
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: MoxtonColors.border,
      thickness: 1,
      space: 1,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: MoxtonColors.accentBright,
      refreshBackgroundColor: MoxtonColors.surfaceRaised,
      linearTrackColor: MoxtonColors.surfaceRaised,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? MoxtonColors.accentBright
            : MoxtonColors.textSecondary,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? MoxtonColors.accentDeep
            : MoxtonColors.border,
      ),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: MoxtonColors.accentBright,
      foregroundColor: MoxtonColors.accentOn,
      elevation: 0,
    ),
  );
}
