import 'package:flutter/material.dart';

ThemeData appTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final background =
      dark ? const Color(0xFF0F1416) : const Color(0xFFF7FAFA);
  final colors = ColorScheme.fromSeed(
    seedColor: const Color(0xFF0F8B8D),
    brightness: brightness,
  ).copyWith(
    surface: background,
    surfaceContainerHighest:
        dark ? const Color(0xFF1D2528) : const Color(0xFFE8F0F0),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: colors,
    scaffoldBackgroundColor: background,
    appBarTheme: AppBarTheme(
      backgroundColor: background,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
    ),
  );
}
