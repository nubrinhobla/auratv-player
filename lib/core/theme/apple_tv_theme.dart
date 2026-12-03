import 'package:flutter/material.dart';

/// Design System inspirado no Apple TV (tvOS 17/18) com superfícies
/// translúcidas (Liquid Glass), tipografia limpa e hierarquia cinematográfica.
class AppleTvColors {
  static const Color obsidian = Color(0xFF050608);
  static const Color cinemaSurface = Color(0xFF0D0F15);
  static const Color elevatedCard = Color(0xFF161923);
  static const Color glassFill = Color(0x24FFFFFF);
  static const Color glassFillFocused = Color(0x3DFFFFFF);
  static const Color glassBorder = Color(0x29FFFFFF);
  static const Color glassBorderFocused = Color(0xCCFFFFFF);

  static const Color textPrimary = Color(0xFFF5F7FA);
  static const Color textSecondary = Color(0xB3E5E9F2);
  static const Color textMuted = Color(0x73C7CEDB);

  static const Color accentBlue = Color(0xFF0A84FF);
  static const Color dolbyGold = Color(0xFFE5B84B);
  static const Color hdrCyan = Color(0xFF32D2FF);
  static const Color liveRed = Color(0xFFFF3B30);
  static const Color atmosPurple = Color(0xFFBF5AF2);
}

class AppleTvTheme {
  static ThemeData dark() {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: AppleTvColors.obsidian,
      colorScheme: const ColorScheme.dark(
        surface: AppleTvColors.cinemaSurface,
        primary: AppleTvColors.accentBlue,
        secondary: AppleTvColors.hdrCyan,
        onSurface: AppleTvColors.textPrimary,
      ),
      fontFamily: 'SF Pro Display',
      textTheme: const TextTheme(
        displayMedium: TextStyle(
          fontSize: 42,
          fontWeight: FontWeight.w700,
          letterSpacing: -1.1,
          height: 1.08,
          color: AppleTvColors.textPrimary,
        ),
        headlineMedium: TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.4,
          color: AppleTvColors.textPrimary,
        ),
        titleMedium: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.1,
          color: AppleTvColors.textPrimary,
        ),
        bodyMedium: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w400,
          height: 1.45,
          color: AppleTvColors.textSecondary,
        ),
        labelSmall: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.7,
          color: AppleTvColors.textPrimary,
        ),
      ),
    );
  }
}
