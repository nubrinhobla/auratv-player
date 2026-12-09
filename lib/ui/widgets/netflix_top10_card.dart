import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/input/console_input_controller.dart';
import '../../core/theme/apple_tv_theme.dart';

/// Card Top 10 estilo Netflix com capa vertical grande (2:3), número gigante
/// e controle determinístico de foco D-Pad (`onMoveLeft`/`onMoveRight`/`focusNode`).
class NetflixTop10Card extends ConsumerStatefulWidget {
  final int rank;
  final String title;
  final String subtitle;
  final String? posterUrl;
  final List<String> badges;
  final VoidCallback onSelect;
  final FocusNode? focusNode;
  final VoidCallback? onMoveLeft;

  const NetflixTop10Card({
    super.key,
    required this.rank,
    required this.title,
    required this.subtitle,
    required this.onSelect,
    this.posterUrl,
    this.badges = const [],
    this.focusNode,
    this.onMoveLeft,
  });

  @override
  ConsumerState<NetflixTop10Card> createState() => _NetflixTop10CardState();
}

class _NetflixTop10CardState extends ConsumerState<NetflixTop10Card> {
  bool _focused = false;
  bool _hovered = false;

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final k = event.logicalKey;
    if (k == LogicalKeyboardKey.arrowLeft && widget.onMoveLeft != null) {
      widget.onMoveLeft!();
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        (k == LogicalKeyboardKey.select ||
            k == LogicalKeyboardKey.enter ||
            k == LogicalKeyboardKey.numpadEnter ||
            k == LogicalKeyboardKey.gameButtonA ||
            k == LogicalKeyboardKey.space)) {
      widget.onSelect();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(
      consoleInputProvider.select((state) => state.bigPictureMode),
      (_, isEnabled) {
        if (isEnabled && mounted && _hovered) {
          setState(() => _hovered = false);
        }
      },
    );
    final bigPictureMode =
        ref.watch(consoleInputProvider.select((state) => state.bigPictureMode));
    final pointerHovered = _hovered && !bigPictureMode;
    final active = _focused || pointerHovered;
    final isDoubleDigit = widget.rank >= 10;
    final totalWidth = isDoubleDigit ? 228.0 : 210.0;
    const posterWidth = 152.0;
    const posterHeight = 222.0;

    return Focus(
      focusNode: widget.focusNode,
      onKeyEvent: _handleKey,
      onFocusChange: (v) {
        if (mounted) setState(() => _focused = v);
        if (v) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              Scrollable.ensureVisible(
                context,
                alignment: 0.35,
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
              );
            }
          });
        }
      },
      child: MouseRegion(
        cursor: Platform.isAndroid && bigPictureMode
            ? SystemMouseCursors.none
            : SystemMouseCursors.click,
        onEnter: (_) {
          if (mounted && !ref.read(consoleInputProvider).bigPictureMode) {
            setState(() => _hovered = true);
          }
        },
        onExit: (_) {
          if (mounted && _hovered) setState(() => _hovered = false);
        },
        child: GestureDetector(
          onTap: widget.onSelect,
          child: AnimatedScale(
            scale: active ? 1.055 : 1.0,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            child: SizedBox(
              width: totalWidth,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: totalWidth,
                    height: posterHeight,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned(
                          left: isDoubleDigit ? -8 : 0,
                          bottom: -14,
                          child: Stack(
                            children: [
                              Text(
                                '${widget.rank}',
                                style: TextStyle(
                                  fontSize: isDoubleDigit ? 114 : 134,
                                  height: 0.88,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: -10,
                                  foreground: Paint()
                                    ..style = PaintingStyle.stroke
                                    ..strokeWidth = 5.5
                                    ..color = active
                                        ? Colors.white
                                        : const Color(0xCC9EA4B3),
                                ),
                              ),
                              Text(
                                '${widget.rank}',
                                style: TextStyle(
                                  fontSize: isDoubleDigit ? 114 : 134,
                                  height: 0.88,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: -10,
                                  color: const Color(0xFF0A0B0F),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Positioned(
                          right: 0,
                          top: 0,
                          width: posterWidth,
                          height: posterHeight,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(18),
                              color: const Color(0xFF1A1C24),
                              border: Border.all(
                                color: _focused
                                    ? Colors.white
                                    : (pointerHovered ? Colors.white70 : const Color(0x28FFFFFF)),
                                width: _focused ? 3.0 : (pointerHovered ? 1.8 : 1.0),
                              ),
                              boxShadow: [
                                if (_focused)
                                  BoxShadow(
                                    color: Colors.white.withOpacity(0.28),
                                    blurRadius: 22,
                                    spreadRadius: 1,
                                  ),
                                BoxShadow(
                                  color: active
                                      ? Colors.black.withOpacity(0.85)
                                      : Colors.black.withOpacity(0.55),
                                  blurRadius: active ? 28 : 16,
                                  offset: const Offset(-6, 12),
                                ),
                              ],
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(15),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Container(
                                    decoration: const BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: [Color(0xFF252E47), Color(0xFF0E1018)],
                                      ),
                                    ),
                                  ),
                                  if (widget.posterUrl != null && widget.posterUrl!.isNotEmpty)
                                    Image.network(
                                      widget.posterUrl!,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, __, ___) => const Center(
                                        child: Icon(
                                          Icons.movie_filter_rounded,
                                          size: 52,
                                          color: Colors.white24,
                                        ),
                                      ),
                                    ),
                                  Container(
                                    decoration: const BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          Colors.transparent,
                                          Colors.transparent,
                                          Color(0xB3000000),
                                        ],
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    top: 10,
                                    right: 10,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: widget.rank <= 3
                                            ? AppleTvColors.liveRed.withOpacity(0.92)
                                            : Colors.black54,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        widget.badges.isNotEmpty
                                            ? widget.badges.first
                                            : 'TOP ${widget.rank}',
                                        style: const TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.4,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Padding(
                    padding: EdgeInsets.only(left: totalWidth - posterWidth),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFF5F5F7),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0x88FFFFFF),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
