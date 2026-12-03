import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme/apple_tv_theme.dart';

/// Card Top 10 estilo Netflix com capa vertical grande (2:3) e número gigante
/// estilizado com contorno metálico sobreposto à esquerda, otimizado para D-Pad e mouse.
class NetflixTop10Card extends StatefulWidget {
  final int rank;
  final String title;
  final String subtitle;
  final String? posterUrl;
  final List<String> badges;
  final VoidCallback onSelect;

  const NetflixTop10Card({
    super.key,
    required this.rank,
    required this.title,
    required this.subtitle,
    required this.onSelect,
    this.posterUrl,
    this.badges = const [],
  });

  @override
  State<NetflixTop10Card> createState() => _NetflixTop10CardState();
}

class _NetflixTop10CardState extends State<NetflixTop10Card> {
  bool _focused = false;
  bool _hovered = false;

  bool get _active => _focused || _hovered;

  @override
  Widget build(BuildContext context) {
    final isDoubleDigit = widget.rank >= 10;
    final totalWidth = isDoubleDigit ? 308.0 : 284.0;
    const posterWidth = 212.0;
    const posterHeight = 310.0;

    return FocusableActionDetector(
      onShowFocusHighlight: (v) {
        setState(() => _focused = v);
        if (v) {
          Scrollable.ensureVisible(
            context,
            alignment: 0.35,
            duration: const Duration(milliseconds: 190),
            curve: Curves.easeOutCubic,
          );
        }
      },
      onShowHoverHighlight: (v) => setState(() => _hovered = v),
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onSelect();
            return null;
          },
        ),
      },
      child: GestureDetector(
        onTap: widget.onSelect,
        child: AnimatedScale(
          scale: _active ? 1.055 : 1.0,
          duration: const Duration(milliseconds: 210),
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
                      // Número gigante estilo Netflix à esquerda (contorno prateado + preenchimento escuro)
                      Positioned(
                        left: isDoubleDigit ? -8 : 0,
                        bottom: -14,
                        child: Stack(
                          children: [
                            Text(
                              '${widget.rank}',
                              style: TextStyle(
                                fontSize: isDoubleDigit ? 156 : 182,
                                height: 0.88,
                                fontWeight: FontWeight.w900,
                                letterSpacing: -10,
                                foreground: Paint()
                                  ..style = PaintingStyle.stroke
                                  ..strokeWidth = 5.5
                                  ..color = _active
                                      ? Colors.white
                                      : const Color(0xCC9EA4B3),
                              ),
                            ),
                            Text(
                              '${widget.rank}',
                              style: TextStyle(
                                fontSize: isDoubleDigit ? 156 : 182,
                                height: 0.88,
                                fontWeight: FontWeight.w900,
                                letterSpacing: -10,
                                color: const Color(0xFF0A0B0F),
                              ),
                            ),
                          ],
                        ),
                      ),
                      // Capa vertical grande em destaque sobrepondo a borda do número
                      Positioned(
                        right: 0,
                        top: 0,
                        width: posterWidth,
                        height: posterHeight,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(18),
                            color: const Color(0xFF1A1C24),
                            border: Border.all(
                              color: _active ? Colors.white : const Color(0x28FFFFFF),
                              width: _active ? 2.6 : 1.0,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: _active
                                    ? Colors.black.withOpacity(0.85)
                                    : Colors.black.withOpacity(0.55),
                                blurRadius: _active ? 28 : 16,
                                offset: const Offset(-6, 12),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(16),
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
                                // Vinheta sutil na base do pôster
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
                                // Badge TOP 10 / 4K no topo direito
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
                                          : Colors.black64,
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
                          fontSize: 14.5,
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
    );
  }
}
