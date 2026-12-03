import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/models/iptv_models.dart';
import '../../core/theme/apple_tv_theme.dart';

/// Card estilo Apple TV (tvOS) com física de escala suave no foco, borda especular
/// luminosa, sombra ambiente, indicador de favorito, barra de progresso e suporte D-Pad/mouse.
class AppleTvFocusCard extends StatefulWidget {
  final IptvItem item;
  final VoidCallback onSelect;
  final double width;
  final double height;
  final double? watchProgressRatio;
  final bool isFavorite;

  const AppleTvFocusCard({
    super.key,
    required this.item,
    required this.onSelect,
    this.width = 276,
    this.height = 160,
    this.watchProgressRatio,
    this.isFavorite = false,
  });

  @override
  State<AppleTvFocusCard> createState() => _AppleTvFocusCardState();
}

class _AppleTvFocusCardState extends State<AppleTvFocusCard> {
  bool _focused = false;
  bool _hovered = false;

  bool get _active => _focused || _hovered;

  @override
  Widget build(BuildContext context) {
    return FocusableActionDetector(
      onShowFocusHighlight: (v) => setState(() => _focused = v),
      onShowHoverHighlight: (v) => setState(() => _hovered = v),
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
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
          scale: _active ? 1.07 : 1.0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            width: widget.width,
            height: widget.height,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              color: AppleTvColors.elevatedCard,
              border: Border.all(
                color: _active
                    ? AppleTvColors.glassBorderFocused
                    : AppleTvColors.glassBorder,
                width: _active ? 2.2 : 1.0,
              ),
              boxShadow: _active
                  ? [
                      BoxShadow(
                        color: AppleTvColors.accentBlue.withOpacity(0.28),
                        blurRadius: 28,
                        spreadRadius: 2,
                        offset: const Offset(0, 12),
                      ),
                      BoxShadow(
                        color: Colors.black.withOpacity(0.65),
                        blurRadius: 24,
                        offset: const Offset(0, 14),
                      ),
                    ]
                  : [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.35),
                        blurRadius: 12,
                        offset: const Offset(0, 6),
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
                        colors: [
                          Color(0xFF1A2236),
                          Color(0xFF0D1018),
                        ],
                      ),
                    ),
                    child: widget.item.logoUrl != null &&
                            widget.item.logoUrl!.isNotEmpty
                        ? Image.network(
                            widget.item.logoUrl!,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                          )
                        : null,
                  ),
                  Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Color(0x14000000),
                          Color(0x55000000),
                          Color(0xE8050608),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    top: 10,
                    left: 12,
                    right: 12,
                    child: Row(
                      children: [
                        if (widget.item.contentType == MediaContentType.live)
                          const _BadgePill(
                            text: 'AO VIVO',
                            color: AppleTvColors.liveRed,
                          ),
                        ...widget.item.qualityBadges.take(3).map(
                              (b) => Padding(
                                padding: const EdgeInsets.only(left: 6),
                                child: _BadgePill(
                                  text: b,
                                  color: b.contains('Vision')
                                      ? AppleTvColors.dolbyGold
                                      : b.contains('Atmos')
                                          ? AppleTvColors.atmosPurple
                                          : AppleTvColors.glassFillFocused,
                                ),
                              ),
                            ),
                      ],
                    ),
                  ),
                  Positioned(
                    left: 14,
                    right: 14,
                    bottom: 12,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          widget.item.groupTitle.toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.0,
                            color: AppleTvColors.textMuted,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                widget.item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: AppleTvColors.textPrimary,
                                ),
                              ),
                            ),
                            if (widget.isFavorite)
                              const Padding(
                                padding: EdgeInsets.only(left: 6),
                                child: Icon(
                                  Icons.favorite_rounded,
                                  size: 15,
                                  color: AppleTvColors.liveRed,
                                ),
                              ),
                          ],
                        ),
                        if (widget.watchProgressRatio != null &&
                            widget.watchProgressRatio! > 0)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(99),
                              child: LinearProgressIndicator(
                                value: widget.watchProgressRatio,
                                minHeight: 3.5,
                                backgroundColor: Colors.white24,
                                color: AppleTvColors.accentBlue,
                              ),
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

class _BadgePill extends StatelessWidget {
  final String text;
  final Color color;

  const _BadgePill({required this.text, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withOpacity(0.85),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.4,
          color: Colors.white,
        ),
      ),
    );
  }
}
