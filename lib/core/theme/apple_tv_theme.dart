import 'package:flutter/material.dart';

class AppleTvColors {
  static const Color obsidian = Color(0xFF050608);
  static const Color cinemaSurface = Color(0xFF0D0F15);
  static const Color elevatedCard = Color(0xFF161923);
  static const Color glassFill = Color(0x24FFFFFF);
  static const Color glassFillFocused = Color(0x3DFFFFFF);
  static const Color glassBorder = Color(0x29FFFFFF);
  static const Color glassBorderFocused = Color(0xE6FFFFFF);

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
  static WidgetStateProperty<BorderSide?> _focusRingSide([Color defaultColor = Colors.transparent]) =>
      WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.focused)) {
          return const BorderSide(color: Colors.white, width: 2.5);
        }
        return defaultColor == Colors.transparent
            ? null
            : BorderSide(color: defaultColor, width: 1.0);
      });

  static ThemeData dark() {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: AppleTvColors.obsidian,
      focusColor: const Color(0x38FFFFFF),
      hoverColor: const Color(0x1CFFFFFF),
      colorScheme: const ColorScheme.dark(
        surface: AppleTvColors.cinemaSurface,
        primary: AppleTvColors.accentBlue,
        secondary: AppleTvColors.hdrCyan,
        onSurface: AppleTvColors.textPrimary,
      ),
      fontFamily: 'SF Pro Display',
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          side: _focusRingSide(),
          overlayColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.focused) ? Colors.white24 : null),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          side: _focusRingSide(AppleTvColors.glassBorder),
          overlayColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.focused) ? Colors.white24 : null),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          side: _focusRingSide(),
          overlayColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.focused) ? Colors.white24 : null),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          side: _focusRingSide(),
          overlayColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.focused) ? Colors.white30 : null),
        ),
      ),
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
