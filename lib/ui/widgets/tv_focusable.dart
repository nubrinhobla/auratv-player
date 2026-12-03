import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Wrapper de foco otimizado para controle remoto (Android TV 14 D-Pad + Teclado Windows):
/// - Realce branco estilo Apple TV+ no foco
/// - Escala suave com física easeOutCubic
/// - Auto-scroll (`Scrollable.ensureVisible`) para o item focado nunca ficar fora da tela
/// - Ativação imediata com OK / Select / Enter / NumpadEnter
class TvFocusable extends StatefulWidget {
  final Widget Function(BuildContext context, bool isFocused) builder;
  final VoidCallback onActivate;
  final double focusScale;
  final double borderRadius;
  final bool autofocus;

  const TvFocusable({
    super.key,
    required this.builder,
    required this.onActivate,
    this.focusScale = 1.045,
    this.borderRadius = 14,
    this.autofocus = false,
  });

  @override
  State<TvFocusable> createState() => _TvFocusableState();
}

class _TvFocusableState extends State<TvFocusable> {
  bool _focused = false;
  bool _hovered = false;

  bool get _active => _focused || _hovered;

  @override
  Widget build(BuildContext context) {
    return FocusableActionDetector(
      autofocus: widget.autofocus,
      onShowFocusHighlight: (v) {
        if (mounted) setState(() => _focused = v);
        if (v) {
          Scrollable.ensureVisible(
            context,
            alignment: 0.4,
            duration: const Duration(milliseconds: 190),
            curve: Curves.easeOutCubic,
          );
        }
      },
      onShowHoverHighlight: (v) {
        if (mounted) setState(() => _hovered = v);
      },
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onActivate();
            return null;
          },
        ),
      },
      child: GestureDetector(
        onTap: widget.onActivate,
        child: AnimatedScale(
          scale: _active ? widget.focusScale : 1.0,
          duration: const Duration(milliseconds: 170),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 170),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.borderRadius),
              border: Border.all(
                color: _focused ? Colors.white : Colors.transparent,
                width: _focused ? 2.2 : 0.0,
              ),
              boxShadow: _focused
                  ? [
                      BoxShadow(
                        color: Colors.white.withOpacity(0.22),
                        blurRadius: 16,
                        spreadRadius: 1,
                      ),
                    ]
                  : null,
            ),
            child: widget.builder(context, _active),
          ),
        ),
      ),
    );
  }
}
