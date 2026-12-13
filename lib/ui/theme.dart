import 'package:flutter/material.dart';

class AppThemes {
  static const Color brandCyan = Color(0xFF06B6D4);
  static const Color brandDeep = Color(0xFF0E7490);
  static const Color tvBg = Color(0xFF0B1120);
  static const Color tvSurface = Color(0xFF162032);
  static const Color tvBorder = Color(0xFF2B3B54);

  static ThemeData lightTheme() {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: brandCyan,
      brightness: Brightness.light,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: const Color(0xFFF4F7FA),
      cardTheme: CardThemeData(
        elevation: 0,
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.grey.shade200),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFFF8FAFC),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.grey.shade300),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.grey.shade300),
        ),
      ),
    );
  }

  static ThemeData darkTheme({bool isTv = false}) {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: brandCyan,
      brightness: Brightness.dark,
      surface: isTv ? tvSurface : const Color(0xFF151E2E),
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: isTv ? tvBg : const Color(0xFF0F172A),
      cardTheme: CardThemeData(
        elevation: 0,
        color: isTv ? tvSurface : const Color(0xFF1E293B),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(isTv ? 18 : 16),
          side: const BorderSide(color: tvBorder),
        ),
      ),
      textTheme: isTv
          ? const TextTheme(
              headlineSmall: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
              titleLarge: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
              titleMedium: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
              bodyLarge: TextStyle(fontSize: 16),
              bodyMedium: TextStyle(fontSize: 15),
            )
          : null,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFF0F172A),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: tvBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: tvBorder),
        ),
      ),
    );
  }
}
