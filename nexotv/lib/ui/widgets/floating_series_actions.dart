import 'package:flutter/material.dart';
import '../../core/models/iptv_models.dart';
import 'tv_focusable.dart';

class FloatingSeriesAction extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onActivate;
  final String? hint;

  const FloatingSeriesAction({
    super.key,
    required this.label,
    required this.icon,
    required this.onActivate,
    this.hint,
  });

  @override
  Widget build(BuildContext context) => TvFocusable(
        borderRadius: 24,
        focusScale: 1.04,
        onActivate: onActivate,
        builder: (_, focused) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          decoration: BoxDecoration(
            color: focused ? Colors.white : const Color(0xE6111114),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: focused ? Colors.white : Colors.white70),
            boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 18)],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 20, color: focused ? Colors.black : Colors.white),
                  const SizedBox(width: 8),
                  Text(
                    label,
                    style: TextStyle(
                      color: focused ? Colors.black : Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              if (hint != null) ...[
                const SizedBox(height: 4),
                Text(
                  hint!,
                  style: TextStyle(
                    color: focused ? Colors.black87 : Colors.white70,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      );
}

class NextEpisodePreview extends StatelessWidget {
  final IptvItem item;
  final VoidCallback onActivate;

  const NextEpisodePreview({
    super.key,
    required this.item,
    required this.onActivate,
  });

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(maxWidth: 360),
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        decoration: BoxDecoration(
          color: const Color(0xE6111114),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white24),
          boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 18)],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.live_tv_rounded, color: Colors.white70, size: 24),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'A SEGUIR',
                    style: TextStyle(
                      color: Colors.white60,
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            TvFocusable(
              borderRadius: 20,
              onActivate: onActivate,
              builder: (_, focused) => Container(
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
                decoration: BoxDecoration(
                  color: focused ? Colors.white : const Color(0xFF303036),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  'Assistir',
                  style: TextStyle(
                    color: focused ? Colors.black : Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
}
