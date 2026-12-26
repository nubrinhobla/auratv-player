import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/input/console_input_controller.dart';
import '../../core/theme/apple_tv_theme.dart';

/// Barra inferior moderna estilo PS5 / Xbox Series / Steam Big Picture
/// com ícones vetoriais desenhados em alta definição (CustomPainter) para
/// DualSense PS5, DualShock 4, Xbox One/Series e Controle Remoto.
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
          padding: const EdgeInsets.fromLTRB(0, 0, 22, 14),
          child: Transform.scale(
            scale: 0.86,
            alignment: Alignment.bottomRight,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 26, sigmaY: 26),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xD80D0F16),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: const Color(0x28FFFFFF)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.45),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppleTvColors.hdrCyan.withOpacity(0.16),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isPs || isXbox
                                ? Icons.sports_esports_rounded
                                : Icons.settings_remote_rounded,
                            size: 14,
                            color: AppleTvColors.hdrCyan,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            input.bigPictureMode
                                ? 'MODO TV • ${input.deviceLabel}'
                                : input.deviceLabel,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: AppleTvColors.hdrCyan,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 14),
                    if (isPs) ...[
                      const _PsAction(symbol: _PsSymbol.cross, label: 'Selecionar'),
                      const SizedBox(width: 12),
                      const _PsAction(symbol: _PsSymbol.circle, label: 'Voltar'),
                      if (showSearch) ...[
                        const SizedBox(width: 12),
                        const _PsAction(symbol: _PsSymbol.square, label: 'Buscar'),
                      ],
                      const SizedBox(width: 12),
                      const _PsAction(symbol: _PsSymbol.triangle, label: 'Menu'),
                      if (showTabSwitch) ...[
                        const SizedBox(width: 12),
                        const _ShoulderAction(left: 'L1', right: 'R1', label: 'Abas'),
                      ],
                    ] else if (isXbox) ...[
                      const _XboxAction(letter: 'A', color: Color(0xFF34C759), label: 'Selecionar'),
                      const SizedBox(width: 12),
                      const _XboxAction(letter: 'B', color: Color(0xFFFF453A), label: 'Voltar'),
                      if (showSearch) ...[
                        const SizedBox(width: 12),
                        const _XboxAction(letter: 'X', color: Color(0xFF0A84FF), label: 'Buscar'),
                      ],
                      const SizedBox(width: 12),
                      const _XboxAction(letter: 'Y', color: Color(0xFFFFD60A), label: 'Menu'),
                      if (showTabSwitch) ...[
                        const SizedBox(width: 12),
                        const _ShoulderAction(left: 'LB', right: 'RB', label: 'Abas'),
                      ],
                    ] else ...[
                      const _RemotePill(icon: Icons.radio_button_checked_rounded, text: 'OK', label: 'Selecionar'),
                      const SizedBox(width: 12),
                      const _RemotePill(icon: Icons.keyboard_return_rounded, text: 'Voltar', label: 'Sair'),
                      const SizedBox(width: 12),
                      const _RemotePill(icon: Icons.open_with_rounded, text: 'Setas', label: 'Navegar'),
                    ],
                  ],
                ),
              ),
            ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _PsSymbol { cross, circle, square, triangle }

class _PsAction extends StatelessWidget {
  final _PsSymbol symbol;
  final String label;

  const _PsAction({required this.symbol, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF383C4A), Color(0xFF1A1D26)],
            ),
            border: Border.all(color: const Color(0x40FFFFFF), width: 1),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.55),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: CustomPaint(painter: _PsSymbolPainter(symbol)),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: Color(0xD8FFFFFF),
          ),
        ),
      ],
    );
  }
}

class _PsSymbolPainter extends CustomPainter {
  final _PsSymbol symbol;
  const _PsSymbolPainter(this.symbol);

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width * 0.25;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    switch (symbol) {
      case _PsSymbol.cross:
        paint.color = const Color(0xFF7EB3FF);
        canvas.drawLine(Offset(c.dx - r, c.dy - r), Offset(c.dx + r, c.dy + r), paint);
        canvas.drawLine(Offset(c.dx + r, c.dy - r), Offset(c.dx - r, c.dy + r), paint);
      case _PsSymbol.circle:
        paint.color = const Color(0xFFFF6B6B);
        canvas.drawCircle(c, r, paint);
      case _PsSymbol.square:
        paint.color = const Color(0xFFFF8AD4);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: c, width: r * 1.9, height: r * 1.9),
            const Radius.circular(1.5),
          ),
          paint,
        );
      case _PsSymbol.triangle:
        paint.color = const Color(0xFF4CD99B);
        final path = Path()
          ..moveTo(c.dx, c.dy - r * 1.05)
          ..lineTo(c.dx + r * 1.05, c.dy + r * 0.85)
          ..lineTo(c.dx - r * 1.05, c.dy + r * 0.85)
          ..close();
        canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _PsSymbolPainter oldDelegate) => oldDelegate.symbol != symbol;
}

class _XboxAction extends StatelessWidget {
  final String letter;
  final Color color;
  final String label;

  const _XboxAction({
    required this.letter,
    required this.color,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF343844), Color(0xFF161820)],
            ),
            border: Border.all(color: color.withOpacity(0.85), width: 1.5),
            boxShadow: [
              BoxShadow(
                color: color.withOpacity(0.25),
                blurRadius: 8,
              ),
            ],
          ),
          child: Text(
            letter,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w900,
              color: color,
              height: 1.0,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: Color(0xD8FFFFFF),
          ),
        ),
      ],
    );
  }
}

class _ShoulderAction extends StatelessWidget {
  final String left;
  final String right;
  final String label;

  const _ShoulderAction({
    required this.left,
    required this.right,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    Widget cap(String t) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF383C4A), Color(0xFF1B1E27)],
            ),
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: const Color(0x3DFFFFFF)),
          ),
          child: Text(
            t,
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w800,
              color: Colors.white,
              height: 1.0,
            ),
          ),
        );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        cap(left),
        const SizedBox(width: 3),
        cap(right),
        const SizedBox(width: 6),
        Text(
          label,
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: Color(0xD8FFFFFF),
          ),
        ),
      ],
    );
  }
}

class _RemotePill extends StatelessWidget {
  final IconData icon;
  final String text;
  final String label;

  const _RemotePill({
    required this.icon,
    required this.text,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
          decoration: BoxDecoration(
            color: const Color(0x22FFFFFF),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0x33FFFFFF)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 12, color: Colors.white),
              const SizedBox(width: 4),
              Text(
                text,
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: Color(0xD8FFFFFF),
          ),
        ),
      ],
    );
  }
}
