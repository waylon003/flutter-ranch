import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

abstract final class MoxtonColors {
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
  static const chartGrid = Color(0xFF393939);
  static const chartBar = Color(0xFFF08B42);
  static const chartBarSoft = Color(0xFFC56328);
}

abstract final class MoxtonSpace {
  static const xxs = 4.0;
  static const xs = 8.0;
  static const sm = 12.0;
  static const md = 16.0;
  static const lg = 20.0;
  static const xl = 24.0;
  static const xxl = 32.0;
}

abstract final class MoxtonRadius {
  static const control = 14.0;
  static const card = 20.0;
  static const large = 26.0;
  static const pill = 999.0;
}

abstract final class MoxtonIconSize {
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
      fontSize: 27,
      fontWeight: FontWeight.w600,
      height: 1.15,
    ),
    titleLarge: baseTextTheme.titleLarge?.copyWith(
      color: MoxtonColors.textPrimary,
      fontSize: 21,
      fontWeight: FontWeight.w600,
    ),
    titleMedium: baseTextTheme.titleMedium?.copyWith(
      color: MoxtonColors.textPrimary,
      fontSize: 17,
      fontWeight: FontWeight.w600,
    ),
    bodyLarge: baseTextTheme.bodyLarge?.copyWith(
      color: MoxtonColors.textPrimary,
      fontSize: 17,
      height: 1.45,
    ),
    bodyMedium: baseTextTheme.bodyMedium?.copyWith(
      color: MoxtonColors.textSecondary,
      fontSize: 15,
      height: 1.4,
    ),
    bodySmall: baseTextTheme.bodySmall?.copyWith(
      color: MoxtonColors.textSecondary,
      fontSize: 13,
      height: 1.35,
    ),
    labelSmall: baseTextTheme.labelSmall?.copyWith(
      color: MoxtonColors.textSecondary,
      fontSize: 12,
    ),
    labelMedium: baseTextTheme.labelMedium?.copyWith(
      color: MoxtonColors.textSecondary,
      fontSize: 13,
    ),
    labelLarge: baseTextTheme.labelLarge?.copyWith(
      color: MoxtonColors.textPrimary,
      fontSize: 15,
      fontWeight: FontWeight.w600,
    ),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: MoxtonColors.canvas,
    canvasColor: MoxtonColors.canvas,
    textTheme: textTheme,
    dividerColor: MoxtonColors.border,
    splashColor: MoxtonColors.accent.withValues(alpha: 0.12),
    highlightColor: MoxtonColors.accent.withValues(alpha: 0.08),
    appBarTheme: AppBarTheme(
      backgroundColor: MoxtonColors.canvas,
      foregroundColor: MoxtonColors.textPrimary,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: textTheme.titleLarge,
      iconTheme: const IconThemeData(color: MoxtonColors.textPrimary, size: 22),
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
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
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
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      hintStyle: const TextStyle(color: MoxtonColors.textMuted),
      prefixIconColor: MoxtonColors.accent,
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
          fontSize: 13,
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
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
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
      iconColor: MoxtonColors.accent,
      textColor: MoxtonColors.textPrimary,
      minVerticalPadding: 12,
      contentPadding: EdgeInsets.symmetric(horizontal: 16),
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
