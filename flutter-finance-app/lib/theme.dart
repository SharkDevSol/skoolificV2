import 'package:flutter/material.dart';
import 'brand.dart';

class AppColors {
  static Color get primary => kHadraawi
      ? const Color(0xFF7B16E6)
      : (kNoble ? const Color(0xFF0E6B7A) : const Color(0xFFB21E23));
  static Color get primaryDeep => kHadraawi
      ? const Color(0xFF4E0A9E)
      : (kNoble ? const Color(0xFF0A4E59) : const Color(0xFF8B1A1A));
  static Color get accent => kHadraawi
      ? const Color(0xFFE59A3A)
      : (kNoble ? const Color(0xFF7A4A1E) : const Color(0xFFF7941E));
  static Color get accentLight => kHadraawi
      ? const Color(0xFFF0B45A)
      : (kNoble ? const Color(0xFFA9784A) : const Color(0xFFFFB04D));

  static Color scaffold(bool dark) => dark ? const Color(0xFF0C1216) : const Color(0xFFF1F4F8);
  static Color card(bool dark) => dark ? const Color(0xFF142028) : Colors.white;
  static Color text(bool dark) => dark ? const Color(0xFFEAF3F5) : const Color(0xFF0F172A);
  static Color muted(bool dark) => dark ? const Color(0xFF94A9B2) : const Color(0xFF64748B);
  static Color line(bool dark) => dark ? const Color(0xFF243945) : const Color(0xFFE2E8F0);

  static LinearGradient get gradient => kHadraawi
      ? const LinearGradient(colors: [Color(0xFF3B0A78), Color(0xFF7B16E6), Color(0xFF4E0A9E)], begin: Alignment.topLeft, end: Alignment.bottomRight)
      : (kNoble
          ? const LinearGradient(colors: [Color(0xFF073A42), Color(0xFF0E6B7A), Color(0xFF0A4E59)], begin: Alignment.topLeft, end: Alignment.bottomRight)
          : const LinearGradient(colors: [Color(0xFF7E1418), Color(0xFFB21E23), Color(0xFF8B1A1A)], begin: Alignment.topLeft, end: Alignment.bottomRight));
}

ThemeData buildTheme(bool dark) {
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.primary,
    brightness: dark ? Brightness.dark : Brightness.light,
  ).copyWith(
    primary: AppColors.primary,
    secondary: AppColors.accent,
    surface: AppColors.card(dark),
  );
  return ThemeData(
    useMaterial3: true,
    brightness: dark ? Brightness.dark : Brightness.light,
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.scaffold(dark),
    appBarTheme: const AppBarTheme(backgroundColor: Colors.transparent, elevation: 0),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xFF172731) : Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: AppColors.line(dark))),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: AppColors.line(dark))),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: AppColors.primary, width: 1.6)),
    ),
  );
}
