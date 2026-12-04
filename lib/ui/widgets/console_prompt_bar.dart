import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/input/console_input_controller.dart';
import '../../core/theme/apple_tv_theme.dart';

/// Barra inferior estilo Steam Big Picture / Xbox Dashboard / PS5:
/// Exibe automaticamente os ícones exatos do controle conectado
/// (Xbox A/B/X/LB/RB, DualShock 4 / DualSense ✕/○/□/L1/R1 ou Controle Remoto OK/Voltar).
class ConsolePromptBar extends ConsumerWidget {
  final bool showTabSwitch;
  final bool showSearch;

  const ConsolePromptBar({
    super.key,
    this.showTabSwitch = true,
    this.showSearch = true,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final input = ref.watch(consoleInputProvider);
    final isPs = input.device == ActiveInputDevice.dualshock4 ||
        input.device == ActiveInputDevice.dualsense;
    final isXbox = input.device == ActiveInputDevice.xbox;

    return IgnorePointer(
      child: Align(
        alignment: Alignment.bottomRight,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(0, 0, 26, 16),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xCC12141C),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: const Color(0x2BFFFFFF)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isPs || isXbox
                          ? Icons.sports_esports_rounded
                          : Icons.settings_remote_rounded,
                      size: 15,
                      color: AppleTvColors.hdrCyan,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      input.bigPictureMode ? 'MODO TV • ${input.deviceLabel}' : input.deviceLabel,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppleTvColors.hdrCyan,
                      ),
                    ),
                    const SizedBox(width: 14),
                    _GlyphPrompt(
                      glyph: isPs ? '✕' : (isXbox ? 'A' : 'OK'),
                      color: isPs
                          ? const Color(0xFF4C8BF5)
                          : (isXbox ? const Color(0xFF30D158) : Colors.white),
                      label: 'Selecionar',
                    ),
                    const SizedBox(width: 12),
                    _GlyphPrompt(
                      glyph: isPs ? '○' : (isXbox ? 'B' : 'Voltar'),
                      color: isPs
                          ? const Color(0xFFFF453A)
                          : (isXbox ? const Color(0xFFFF453A) : Colors.white70),
                      label: 'Voltar',
                    ),
                    if (showSearch) ...[
                      const SizedBox(width: 12),
                      _GlyphPrompt(
                        glyph: isPs ? '□' : (isXbox ? 'X' : 'Buscar'),
                        color: isPs
                            ? const Color(0xFFFF66B2)
                            : (isXbox ? const Color(0xFF0A84FF) : Colors.white70),
                        label: 'Buscar',
                      ),
                    ],
                    if (showTabSwitch) ...[
                      const SizedBox(width: 12),
                      _GlyphPrompt(
                        glyph: isPs ? 'L1 / R1' : (isXbox ? 'LB / RB' : '◀ ▶'),
                        color: Colors.white70,
                        label: isPs || isXbox ? 'Abas' : 'Navegar',
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GlyphPrompt extends StatelessWidget {
  final String glyph;
  final Color color;
  final String label;

  const _GlyphPrompt({
    required this.glyph,
    required this.color,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: color.withOpacity(0.22),
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: color, width: 1.3),
          ),
          child: Text(
            glyph,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w900,
              color: color == Colors.white ? Colors.white : color,
            ),
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: Colors.white70,
          ),
        ),
      ],
    );
  }
}
