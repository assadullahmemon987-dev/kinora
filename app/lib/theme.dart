import 'package:flutter/material.dart';

/// Kinora brand colours: deep teal with warm coral accents.
class KinoraColors {
  static const teal = Color(0xFF0F5C5C);
  static const tealLight = Color(0xFF1F8A84);
  static const coral = Color(0xFFFF6F59);
  static const offWhite = Color(0xFFF7F5F0);
  static const charcoal = Color(0xFF1E2324);
}

ThemeData kinoraTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(
    seedColor: KinoraColors.teal,
    brightness: brightness,
    primary: brightness == Brightness.light ? KinoraColors.teal : KinoraColors.tealLight,
    secondary: KinoraColors.coral,
    surface: brightness == Brightness.light ? KinoraColors.offWhite : KinoraColors.charcoal,
  );
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
    ),
  );
}
