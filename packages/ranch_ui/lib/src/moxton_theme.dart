import 'package:flutter/material.dart';

abstract final class MoxtonColors {
  static const pasture = Color(0xFF326B55);
  static const deepPasture = Color(0xFF214A3A);
  static const wool = Color(0xFFF7F4EC);
  static const paper = Color(0xFFFFFEFA);
  static const ink = Color(0xFF24332C);
  static const muted = Color(0xFF64736A);
  static const border = Color(0xFFD9E1D8);
  static const sky = Color(0xFF32658A);
  static const rust = Color(0xFF9C482E);
}

ThemeData moxtonTheme({Brightness brightness = Brightness.light}) {
  final colors = ColorScheme.fromSeed(
    seedColor: MoxtonColors.pasture,
    brightness: brightness,
    surface: brightness == Brightness.light
        ? MoxtonColors.paper
        : const Color(0xFF18231D),
    error: MoxtonColors.rust,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: colors,
    scaffoldBackgroundColor: brightness == Brightness.light
        ? MoxtonColors.wool
        : const Color(0xFF121A15),
    textTheme: const TextTheme(
      headlineSmall: TextStyle(
        fontSize: 24,
        fontWeight: FontWeight.w700,
        color: MoxtonColors.ink,
      ),
      titleLarge: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        color: MoxtonColors.ink,
      ),
      titleMedium: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: MoxtonColors.ink,
      ),
      bodyLarge: TextStyle(fontSize: 16, color: MoxtonColors.ink),
      bodyMedium: TextStyle(fontSize: 14, color: MoxtonColors.muted),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(),
      isDense: false,
    ),
    dividerColor: MoxtonColors.border,
  );
}
