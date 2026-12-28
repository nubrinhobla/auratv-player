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

  // Identidade Nexo: violeta elétrico sobre grafite, com ciano apenas para estados ao vivo.
  static const Color accentPurple = Color(0xFF9B6DFF);
  static const Color dolbyGold = Color(0xFFF4C96B);
  static const Color hdrCyan = Color(0xFF54D7E8);
  static const Color liveRed = Color(0xFFFF5263);
  static const Color atmosPurple = Color(0xFFC084FC);

  // Identidade "aurora": o anel de foco recebe dois tons de luz, e o card
  // focado ganha halo suave. Referência visual: Apple TV + Prime Video.
  static const Color auroraRing = Color(0xFFC9B4FF);
  static const Color auroraGlow = Color(0x669B6DFF);
  static const Color auroraHalo = Color(0x3354D7E8);
}

/// Brilho reutilizável do item focado. Usar o mesmo halo em todas as telas é o
/// que faz a navegação parecer consistente — cada streaming tem o seu.
class AppleTvAura {
  static List<BoxShadow> focused({double scale = 1.0}) => [
        BoxShadow(
          color: AppleTvColors.auroraGlow,
          blurRadius: 34 * scale,
          spreadRadius: 3 * scale,
        ),
        BoxShadow(
          color: AppleTvColors.auroraHalo,
          blurRadius: 52 * scale,
          spreadRadius: 7 * scale,
        ),
        BoxShadow(
          color: Colors.black.withOpacity(0.72),
          blurRadius: 30 * scale,
          offset: const Offset(0, 16),
        ),
      ];

  static List<BoxShadow> resting() => [
        BoxShadow(
          color: Colors.black.withOpacity(0.4),
          blurRadius: 12,
          offset: const Offset(0, 6),
        ),
      ];
}

class AppleTvTheme {
  static WidgetStateProperty<BorderSide?> _focusRingSide([Color defaultColor = Colors.transparent]) =>
      WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.focused)) {
          return const BorderSide(color: AppleTvColors.auroraRing, width: 3.0);
        }
        return defaultColor == Colors.transparent
            ? null
            : BorderSide(color: defaultColor, width: 1.0);
      });

  static WidgetStateProperty<Color?> _focusOverlay([Color focusColor = const Color(0x3DFFFFFF)]) =>
      WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.focused)) return focusColor;
        if (states.contains(WidgetState.hovered)) return const Color(0x1EFFFFFF);
        return null;
      });

  static ThemeData dark() {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: AppleTvColors.obsidian,
      focusColor: const Color(0x40FFFFFF),
      hoverColor: const Color(0x1EFFFFFF),
      highlightColor: const Color(0x33FFFFFF),
      colorScheme: const ColorScheme.dark(
        surface: AppleTvColors.cinemaSurface,
        primary: AppleTvColors.accentPurple,
        secondary: AppleTvColors.hdrCyan,
        onSurface: AppleTvColors.textPrimary,
      ),
      fontFamily: 'SF Pro Display',
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ButtonStyle(
          side: _focusRingSide(),
          overlayColor: _focusOverlay(),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          side: _focusRingSide(),
          overlayColor: _focusOverlay(),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          side: _focusRingSide(AppleTvColors.glassBorder),
          overlayColor: _focusOverlay(),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          side: _focusRingSide(),
          overlayColor: _focusOverlay(),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          side: _focusRingSide(),
          overlayColor: _focusOverlay(const Color(0x45FFFFFF)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFF1F222C),
        labelStyle: const TextStyle(color: Colors.white70),
        hintStyle: const TextStyle(color: AppleTvColors.textMuted),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0x33FFFFFF), width: 1),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Colors.white, width: 2.5),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return Colors.white70;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return AppleTvColors.accentPurple;
          return const Color(0x33FFFFFF);
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.focused)) return Colors.white;
          return Colors.transparent;
        }),
      ),
      listTileTheme: ListTileThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        selectedTileColor: const Color(0x33FFFFFF),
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
