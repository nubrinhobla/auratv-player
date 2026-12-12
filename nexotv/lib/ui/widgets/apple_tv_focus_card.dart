import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/input/console_input_controller.dart';
import '../../core/models/iptv_models.dart';
import '../../core/theme/apple_tv_theme.dart';

/// Card fiel ao Apple TV+ com controle determinístico de foco D-Pad:
/// - Suporta `focusNode`, `autofocus` e callbacks direcionais (`onMoveLeft`, `onMoveRight`, `onMoveUp`, `onMoveDown`)
/// - Realce branco nítido + escala suave + auto-scroll no foco
class AppleTvFocusCard extends ConsumerStatefulWidget {
  final IptvItem item;
  final VoidCallback onSelect;
  final double width;
  final double height;
  final double? watchProgressRatio;
  final bool isFavorite;
  final int? rankNumber;
  final bool isPortraitPoster;
  final bool showBadge;
  final bool showPortraitTitle;
  final FocusNode? focusNode;
  final bool autofocus;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;

  const AppleTvFocusCard({
    super.key,
    required this.item,
    required this.onSelect,
    this.width = 228,
    this.height = 128,
    this.watchProgressRatio,
    this.isFavorite = false,
    this.rankNumber,
    this.isPortraitPoster = false,
    this.showBadge = true,
    this.showPortraitTitle = true,
    this.focusNode,
    this.autofocus = false,
    this.onMoveLeft,
    this.onMoveRight,
    this.onMoveUp,
    this.onMoveDown,
  });

  @override
  ConsumerState<AppleTvFocusCard> createState() => _AppleTvFocusCardState();
}

class _AppleTvFocusCardState extends ConsumerState<AppleTvFocusCard> {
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
    final imgUrl = widget.isPortraitPoster
        ? (widget.item.logoUrl ?? widget.item.backdropUrl)
        : (widget.item.backdropUrl ?? widget.item.logoUrl);

    return Focus(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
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
          child: SizedBox(
            width: widget.width,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedScale(
                  scale: active ? 1.055 : 1.0,
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: widget.width,
                    height: widget.height,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(widget.isPortraitPoster ? 18 : 14),
                      color: const Color(0xFF1A1C24),
                      border: Border.all(
                        color: _focused
                            ? Colors.white
                            : (pointerHovered ? Colors.white70 : const Color(0x1FFFFFFF)),
                        width: _focused ? 3.0 : (pointerHovered ? 1.8 : 0.8),
                      ),
                      boxShadow: _focused
                          ? [
                              BoxShadow(
                                color: Colors.white.withOpacity(0.28),
                                blurRadius: 22,
                                spreadRadius: 1,
                              ),
                              BoxShadow(
                                color: Colors.black.withOpacity(0.75),
                                blurRadius: 28,
                                offset: const Offset(0, 14),
                              ),
                            ]
                          : [
                              BoxShadow(
                                color: Colors.black.withOpacity(0.4),
                                blurRadius: 12,
                                offset: const Offset(0, 6),
                              ),
                            ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(widget.isPortraitPoster ? 15 : 11),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Container(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [Color(0xFF232B42), Color(0xFF10131C)],
                              ),
                            ),
                          ),
                          if (imgUrl != null && imgUrl.isNotEmpty)
                            Image.network(
                              imgUrl,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Center(
                                child: Icon(
                                  widget.item.contentType == MediaContentType.live
                                      ? Icons.live_tv_rounded
                                      : Icons.movie_creation_outlined,
                                  size: 42,
                                  color: Colors.white24,
                                ),
                              ),
                            ),
                          if (widget.isPortraitPoster || (widget.watchProgressRatio ?? 0) > 0)
                            Container(
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Colors.transparent,
                                    Colors.transparent,
                                    Color(0xCC000000),
                                  ],
                                ),
                              ),
                            ),
                          if (widget.showBadge)
                            Positioned(
                              top: 10,
                              right: 10,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                decoration: BoxDecoration(
                                  color: widget.item.contentType == MediaContentType.live
                                      ? AppleTvColors.liveRed.withOpacity(0.92)
                                      : Colors.black54,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  widget.item.contentType == MediaContentType.live
                                      ? 'AO VIVO'
                                      : (widget.item.qualityBadges.isNotEmpty
                                          ? widget.item.qualityBadges.first
                                          : 'Nexo TV'),
                                  style: const TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.4,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                          if (widget.watchProgressRatio != null && widget.watchProgressRatio! > 0)
                            Positioned(
                              left: 10,
                              right: 10,
                              bottom: 10,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(99),
                                child: LinearProgressIndicator(
                                  value: widget.watchProgressRatio,
                                  minHeight: 4,
                                  backgroundColor: Colors.white30,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          if (widget.isPortraitPoster && widget.showPortraitTitle)
                            Positioned(
                              left: 10,
                              right: 10,
                              bottom: 10,
                              child: Text(
                                widget.item.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.3,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (!widget.isPortraitPoster) ...[
                  const SizedBox(height: 9),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (widget.rankNumber != null)
                        Padding(
                          padding: const EdgeInsets.only(right: 10, top: 1),
                          child: Text(
                            '${widget.rankNumber}',
                            style: const TextStyle(
                              fontSize: 30,
                              height: 1.0,
                              fontWeight: FontWeight.w800,
                              color: Color(0x88FFFFFF),
                            ),
                          ),
                        ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    widget.item.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFFF5F5F7),
                                    ),
                                  ),
                                ),
                                if (widget.isFavorite)
                                  const Padding(
                                    padding: EdgeInsets.only(left: 4),
                                    child: Icon(
                                      Icons.favorite_rounded,
                                      size: 13,
                                      color: AppleTvColors.liveRed,
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              widget.item.groupTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0x8CFFFFFF),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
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
