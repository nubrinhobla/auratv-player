import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/input/console_input_controller.dart';
import '../../core/input/spatial_focus_helper.dart';
import '../../core/input/tv_device_layout.dart';
import '../../core/theme/apple_tv_theme.dart';

/// Wrapper de foco otimizado para controle remoto (Windows + Android TV 14):
/// - Realce branco estilo Apple TV+ / Claro tv+ de alto contraste no foco
/// - Escala suave com física easeOutCubic
/// - Auto-scroll (`Scrollable.ensureVisible`) para o item focado nunca ficar fora da tela
/// - Ativação imediata com OK / Select / Enter / NumpadEnter / GameButtonA
/// - Suporte opcional a callbacks direcionais (`onMoveLeft`, `onMoveRight`, `onMoveUp`, `onMoveDown`)
class TvFocusable extends ConsumerStatefulWidget {
  final Widget Function(BuildContext context, bool isFocused) builder;
  final VoidCallback onActivate;
  final double focusScale;
  final double borderRadius;
  final bool autofocus;
  final FocusNode? focusNode;
  final ValueChanged<bool>? onFocusChanged;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final bool prioritizeDirectionalCallbacks;
  final Color focusBorderColor;
  final double focusBorderWidth;
  final bool showFocusGlow;

  const TvFocusable({
    super.key,
    required this.builder,
    required this.onActivate,
    this.focusScale = 1.045,
    this.borderRadius = 14,
    this.autofocus = false,
    this.focusNode,
    this.onFocusChanged,
    this.onMoveLeft,
    this.onMoveRight,
    this.onMoveUp,
    this.onMoveDown,
    this.prioritizeDirectionalCallbacks = false,
    this.focusBorderColor = Colors.white,
    this.focusBorderWidth = 2.5,
    this.showFocusGlow = true,
  });

  @override
  ConsumerState<TvFocusable> createState() => _TvFocusableState();
}

class _TvFocusableState extends ConsumerState<TvFocusable> {
  bool _focused = false;

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final k = event.logicalKey;
    final isDirection = k == LogicalKeyboardKey.arrowLeft ||
        k == LogicalKeyboardKey.arrowRight ||
        k == LogicalKeyboardKey.arrowUp ||
        k == LogicalKeyboardKey.arrowDown;
    final explicitMove = switch (k) {
      LogicalKeyboardKey.arrowLeft => widget.onMoveLeft,
      LogicalKeyboardKey.arrowRight => widget.onMoveRight,
      LogicalKeyboardKey.arrowUp => widget.onMoveUp,
      LogicalKeyboardKey.arrowDown => widget.onMoveDown,
      _ => null,
    };
    if (isDirection &&
        widget.prioritizeDirectionalCallbacks &&
        explicitMove != null) {
      explicitMove();
      return KeyEventResult.handled;
    }
    if (isDirection &&
        node.context != null &&
        SpatialFocusHelper.moveFocusInDirection(k, node.context!)) {
      return KeyEventResult.handled;
    }
    // Explicit links remain as edge fallbacks (for example, entering the
    // sidebar) instead of overriding the nearest directional neighbor.
    if (k == LogicalKeyboardKey.arrowLeft && widget.onMoveLeft != null) {
      widget.onMoveLeft!();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowRight && widget.onMoveRight != null) {
      widget.onMoveRight!();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp && widget.onMoveUp != null) {
      widget.onMoveUp!();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowDown && widget.onMoveDown != null) {
      widget.onMoveDown!();
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        (k == LogicalKeyboardKey.select ||
            k == LogicalKeyboardKey.enter ||
            k == LogicalKeyboardKey.numpadEnter ||
            k == LogicalKeyboardKey.gameButtonA ||
            k == LogicalKeyboardKey.mediaPlayPause ||
            k == LogicalKeyboardKey.mediaPlay ||
            k == LogicalKeyboardKey.space)) {
      widget.onActivate();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final bigPictureMode =
        ref.watch(consoleInputProvider.select((state) => state.bigPictureMode));
    return Focus(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onKeyEvent: _handleKey,
      onFocusChange: (v) {
        if (mounted) setState(() => _focused = v);
        widget.onFocusChanged?.call(v);
        if (v && TvDeviceLayout.isAndroidTv) {
          SpatialFocusHelper.revealOnTv(FocusManager.instance.primaryFocus);
        } else if (v) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              Scrollable.ensureVisible(
                context,
                alignment: 0.42,
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
              );
            }
          });
        }
      },
      child: Builder(
        builder: (touchContext) => MouseRegion(
          cursor: Platform.isAndroid && bigPictureMode
              ? SystemMouseCursors.none
              : SystemMouseCursors.click,
          child: GestureDetector(
            onTap: () {
              Focus.of(touchContext).requestFocus();
              widget.onActivate();
            },
            child: AnimatedScale(
              scale: _focused && !TvDeviceLayout.isAndroidTv ? widget.focusScale : 1.0,
              duration: const Duration(milliseconds: 165),
              curve: Curves.easeOutCubic,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 165),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(widget.borderRadius),
                  border: Border.all(
                    color: _focused ? widget.focusBorderColor : Colors.transparent,
                    width: _focused ? widget.focusBorderWidth : 0.0,
                  ),
                  boxShadow: _focused && widget.showFocusGlow
                      ? [
                          BoxShadow(
                            color: widget.focusBorderColor.withOpacity(0.28),
                            blurRadius: 18,
                            spreadRadius: 1,
                          ),
                        ]
                      : null,
                ),
                child: widget.builder(context, _focused),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Barra de progresso/seek VOD otimizada para controle remoto (estilo Claro tv+ / Apple TV+):
/// - Setas esquerda/direita movem a posição em passos de 1 minuto.
/// - Clique e arraste com mouse continuam permitindo posicionamento preciso.
/// - Setas Esquerda/Direita avançam ou voltam o vídeo sem perder o foco da barra
/// - Setas Cima/Baixo saem normalmente para os outros botões do OSD
/// - Também aceita clique e arraste com mouse no Windows
class TvScrubberBar extends StatefulWidget {
  final Duration position;
  final Duration duration;
  final ValueChanged<Duration> onSeek;
  final VoidCallback onTogglePlayPause;
  final VoidCallback? onInteraction;
  final FocusNode? focusNode;

  const TvScrubberBar({
    super.key,
    required this.position,
    required this.duration,
    required this.onSeek,
    required this.onTogglePlayPause,
    this.onInteraction,
    this.focusNode,
  });

  @override
  State<TvScrubberBar> createState() => _TvScrubberBarState();
}

class _TvScrubberBarState extends State<TvScrubberBar> {
  bool _focused = false;

  String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  void _stepSeek(int deltaSeconds) {
    widget.onInteraction?.call();
    final nextMs = (widget.position.inMilliseconds + deltaSeconds * 1000)
        .clamp(0, widget.duration.inMilliseconds);
    widget.onSeek(Duration(milliseconds: nextMs));
  }

  @override
  Widget build(BuildContext context) {
    final totalMs = widget.duration.inMilliseconds.clamp(1, 1 << 30);
    final posMs = widget.position.inMilliseconds.clamp(0, totalMs);
    final ratio = posMs / totalMs;
    final remaining = widget.duration - widget.position;

    return Focus(
      focusNode: widget.focusNode,
      onFocusChange: (v) {
        if (mounted) setState(() => _focused = v);
        if (v) widget.onInteraction?.call();
      },
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final k = event.logicalKey;
        const step = 60;
        if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.mediaRewind) {
          _stepSeek(-step);
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.mediaFastForward) {
          _stepSeek(step);
          return KeyEventResult.handled;
        }
        if (event is KeyDownEvent &&
            (k == LogicalKeyboardKey.select ||
                k == LogicalKeyboardKey.enter ||
                k == LogicalKeyboardKey.numpadEnter ||
                k == LogicalKeyboardKey.space ||
                k == LogicalKeyboardKey.gameButtonA)) {
          widget.onInteraction?.call();
          widget.onTogglePlayPause();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: _focused ? const Color(0x26FFFFFF) : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: _focused ? Colors.white : Colors.transparent,
            width: _focused ? 2.2 : 0,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_focused)
              const Padding(
                padding: EdgeInsets.only(bottom: 6),
                child: Text(
                  '◀ -1 min   •   OK Pausar/Continuar   •   +1 min ▶   (▲▼ trocar controle)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppleTvColors.hdrCyan,
                  ),
                ),
              ),
            Row(
              children: [
                Text(
                  _fmt(widget.position),
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: LayoutBuilder(
                    builder: (ctx, box) {
                      void seekFromDx(double dx) {
                        widget.onInteraction?.call();
                        final r = (dx / box.maxWidth).clamp(0.0, 1.0);
                        widget.onSeek(Duration(milliseconds: (totalMs * r).round()));
                      }

                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapDown: (d) => seekFromDx(d.localPosition.dx),
                        onHorizontalDragUpdate: (d) => seekFromDx(d.localPosition.dx),
                        child: SizedBox(
                          height: 24,
                          child: Stack(
                            alignment: Alignment.centerLeft,
                            children: [
                              Container(
                                height: _focused ? 7 : 5,
                                decoration: BoxDecoration(
                                  color: Colors.white24,
                                  borderRadius: BorderRadius.circular(99),
                                ),
                              ),
                              FractionallySizedBox(
                                widthFactor: ratio.clamp(0.0, 1.0),
                                child: Container(
                                  height: _focused ? 7 : 5,
                                  decoration: BoxDecoration(
                                    color: _focused ? AppleTvColors.hdrCyan : Colors.white,
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                ),
                              ),
                              Align(
                                alignment: Alignment((ratio * 2) - 1, 0),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 140),
                                  width: _focused ? 18 : 12,
                                  height: _focused ? 18 : 12,
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    shape: BoxShape.circle,
                                    boxShadow: [
                                      BoxShadow(
                                        color: (_focused ? AppleTvColors.hdrCyan : Colors.black)
                                            .withOpacity(0.6),
                                        blurRadius: _focused ? 10 : 4,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(width: 14),
                Text(
                  '-${_fmt(remaining.isNegative ? Duration.zero : remaining)}',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.white70,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Controle de Volume 100% operável por controle remoto:
/// - Focado: moldura branca + porcentagem; Setas Cima/Baixo (ou OK para mudo) ajustam ±5%,
///   enquanto Setas Esquerda/Direita navegam normalmente para os botões vizinhos do OSD!
/// - Também aceita clique/arraste com mouse.
class TvVolumeControl extends StatefulWidget {
  final double volume; // 0..100
  final bool muted;
  final ValueChanged<double> onChanged;
  final VoidCallback onToggleMute;
  final VoidCallback? onInteraction;

  const TvVolumeControl({
    super.key,
    required this.volume,
    required this.muted,
    required this.onChanged,
    required this.onToggleMute,
    this.onInteraction,
  });

  @override
  State<TvVolumeControl> createState() => _TvVolumeControlState();
}

class _TvVolumeControlState extends State<TvVolumeControl> {
  bool _focused = false;

  void _step(double delta) {
    widget.onInteraction?.call();
    final base = widget.muted ? 0.0 : widget.volume;
    final next = (base + delta).clamp(0.0, 100.0);
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final effective = widget.muted ? 0.0 : widget.volume;
    return Focus(
      onFocusChange: (v) {
        if (mounted) setState(() => _focused = v);
        if (v) widget.onInteraction?.call();
      },
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final k = event.logicalKey;
        if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.audioVolumeUp) {
          _step(5);
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.audioVolumeDown) {
          _step(-5);
          return KeyEventResult.handled;
        }
        if (event is KeyDownEvent &&
            (k == LogicalKeyboardKey.select ||
                k == LogicalKeyboardKey.enter ||
                k == LogicalKeyboardKey.numpadEnter ||
                k == LogicalKeyboardKey.gameButtonA)) {
          widget.onInteraction?.call();
          widget.onToggleMute();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Tooltip(
        message: 'Volume (▲/▼ ajustar • OK mudo)',
        child: GestureDetector(
          onTap: widget.onToggleMute,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: _focused ? const Color(0x38FFFFFF) : const Color(0x18FFFFFF),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _focused ? Colors.white : const Color(0x26FFFFFF),
                width: _focused ? 2.4 : 1.0,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  widget.muted || effective == 0
                      ? Icons.volume_off_rounded
                      : (effective < 50 ? Icons.volume_down_rounded : Icons.volume_up_rounded),
                  size: 19,
                  color: widget.muted ? AppleTvColors.liveRed : Colors.white,
                ),
                const SizedBox(width: 7),
                SizedBox(
                  width: 58,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: LinearProgressIndicator(
                      value: (effective / 100.0).clamp(0.0, 1.0),
                      minHeight: 5,
                      backgroundColor: Colors.white24,
                      color: _focused ? AppleTvColors.hdrCyan : Colors.white,
                    ),
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  widget.muted ? 'Mudo' : '${effective.round()}%',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: _focused ? Colors.white : Colors.white70,
                  ),
                ),
                if (_focused) ...[
                  const SizedBox(width: 4),
                  const Text(
                    '▲▼',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: AppleTvColors.hdrCyan,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}


/// Barra de Timeshift ao Vivo (Gravação Automática em Buffer) 100% controle remoto:
/// - Exibe o tempo gravado no buffer e o atraso atual em relação ao ao vivo
/// - Quando focada: ◀ (-10s) / ▶ (+10s) navega no buffer sem perder o foco; OK pausa/retoma
/// - Botão "AO VIVO" retorna instantaneamente ao tempo real
class TvTimeshiftBar extends StatefulWidget {
  final int bufferedSeconds;
  final int behindLiveSeconds;
  final ValueChanged<Duration> onSeekRelative;
  final VoidCallback onTogglePlayPause;
  final VoidCallback onJumpToLive;
  final VoidCallback? onInteraction;

  const TvTimeshiftBar({
    super.key,
    required this.bufferedSeconds,
    required this.behindLiveSeconds,
    required this.onSeekRelative,
    required this.onTogglePlayPause,
    required this.onJumpToLive,
    this.onInteraction,
  });

  @override
  State<TvTimeshiftBar> createState() => _TvTimeshiftBarState();
}

class _TvTimeshiftBarState extends State<TvTimeshiftBar> {
  bool _focused = false;

  String _fmtSec(int sec) {
    final s = sec.abs();
    final m = (s ~/ 60).toString().padLeft(2, '0');
    final r = (s % 60).toString().padLeft(2, '0');
    return '$m:$r';
  }

  @override
  Widget build(BuildContext context) {
    final buf = widget.bufferedSeconds.clamp(1, 3600);
    final behind = widget.behindLiveSeconds.clamp(0, buf);
    final posRatio = ((buf - behind) / buf).clamp(0.0, 1.0);
    final isRewound = behind > 3;

    return Focus(
      onFocusChange: (v) {
        if (mounted) setState(() => _focused = v);
        if (v) widget.onInteraction?.call();
      },
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final k = event.logicalKey;
        final step = event is KeyRepeatEvent ? 20 : 10;
        if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.mediaRewind) {
          widget.onInteraction?.call();
          widget.onSeekRelative(Duration(seconds: -step));
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.mediaFastForward) {
          widget.onInteraction?.call();
          widget.onSeekRelative(Duration(seconds: step));
          return KeyEventResult.handled;
        }
        if (event is KeyDownEvent &&
            (k == LogicalKeyboardKey.select ||
                k == LogicalKeyboardKey.enter ||
                k == LogicalKeyboardKey.numpadEnter ||
                k == LogicalKeyboardKey.space ||
                k == LogicalKeyboardKey.gameButtonA)) {
          widget.onInteraction?.call();
          widget.onTogglePlayPause();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: _focused ? const Color(0x28FFFFFF) : const Color(0x14FFFFFF),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: _focused ? Colors.white : const Color(0x22FFFFFF),
            width: _focused ? 2.2 : 1.0,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_focused)
              const Padding(
                padding: EdgeInsets.only(bottom: 6),
                child: Text(
                  'TIMESHIFT AO VIVO  •  ◀ Voltar 10s   •   OK Pausar   •   Avançar 10s ▶   (▲▼ trocar controle)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppleTvColors.hdrCyan,
                  ),
                ),
              ),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: isRewound
                        ? AppleTvColors.dolbyGold.withOpacity(0.24)
                        : AppleTvColors.liveRed.withOpacity(0.22),
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(
                      color: isRewound ? AppleTvColors.dolbyGold : AppleTvColors.liveRed,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isRewound ? Icons.history_rounded : Icons.fiber_manual_record_rounded,
                        size: 11,
                        color: isRewound ? AppleTvColors.dolbyGold : AppleTvColors.liveRed,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        isRewound
                            ? 'TIMESHIFT -${_fmtSec(behind)}'
                            : 'BUFFER ${_fmtSec(widget.bufferedSeconds)}',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: isRewound ? AppleTvColors.dolbyGold : Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SizedBox(
                    height: 20,
                    child: Stack(
                      alignment: Alignment.centerLeft,
                      children: [
                        Container(
                          height: _focused ? 7 : 5,
                          decoration: BoxDecoration(
                            color: Colors.white24,
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                        FractionallySizedBox(
                          widthFactor: posRatio,
                          child: Container(
                            height: _focused ? 7 : 5,
                            decoration: BoxDecoration(
                              color: isRewound ? AppleTvColors.dolbyGold : AppleTvColors.hdrCyan,
                              borderRadius: BorderRadius.circular(99),
                            ),
                          ),
                        ),
                        Align(
                          alignment: Alignment((posRatio * 2) - 1, 0),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 140),
                            width: _focused ? 16 : 12,
                            height: _focused ? 16 : 12,
                            decoration: const BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                GestureDetector(
                  onTap: widget.onJumpToLive,
                  child: Text(
                    isRewound ? '● IR AO VIVO' : '● AO VIVO',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: isRewound ? AppleTvColors.hdrCyan : AppleTvColors.liveRed,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
