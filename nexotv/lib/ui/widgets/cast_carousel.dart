import 'package:flutter/material.dart';
import '../../core/iptv/actor_service.dart';
import '../screens/actor_filmography_screen.dart';
import 'tv_focusable.dart';

/// Carrossel horizontal de fotos clicáveis dos atores (estilo Apple TV+)
/// exibido na parte inferior das telas de Detalhes de Filmes e Séries.
class CastCarousel extends StatelessWidget {
  final List<String> castNames;

  const CastCarousel({super.key, required this.castNames});

  @override
  Widget build(BuildContext context) {
    if (castNames.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Elenco (clique em um ator para ver outros filmes e séries na sua lista)',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: Color(0xFFF5F5F7),
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: 152,
          child: FocusTraversalGroup(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: castNames.take(18).length,
              separatorBuilder: (_, __) => const SizedBox(width: 16),
              itemBuilder: (_, idx) => _ActorAvatarCard(name: castNames[idx]),
            ),
          ),
        ),
      ],
    );
  }
}

class _ActorAvatarCard extends StatefulWidget {
  final String name;

  const _ActorAvatarCard({required this.name});

  @override
  State<_ActorAvatarCard> createState() => _ActorAvatarCardState();
}

class _ActorAvatarCardState extends State<_ActorAvatarCard> {
  String? _photoUrl;

  @override
  void initState() {
    super.initState();
    _loadPhoto();
  }

  Future<void> _loadPhoto() async {
    final url = await ActorService.fetchActorPhoto(widget.name);
    if (mounted && url != null) {
      setState(() => _photoUrl = url);
    }
  }

  String _initials(String raw) {
    final parts = raw.trim().split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
    if (parts.length >= 2) return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
    return parts.isNotEmpty ? parts.first[0].toUpperCase() : '?';
  }

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      borderRadius: 18,
      focusScale: 1.07,
      onActivate: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ActorFilmographyScreen(
            actorName: widget.name,
            initialPhotoUrl: _photoUrl,
          ),
        ),
      ),
      builder: (_, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: 112,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        decoration: BoxDecoration(
          color: focused ? const Color(0x38FFFFFF) : const Color(0x18FFFFFF),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: focused ? Colors.white : const Color(0x22FFFFFF),
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 78,
              height: 78,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF2B3A61), Color(0xFF141824)],
                ),
                border: Border.all(
                  color: focused ? Colors.white : Colors.white24,
                  width: focused ? 2 : 1,
                ),
              ),
              child: ClipOval(
                child: _photoUrl != null && _photoUrl!.isNotEmpty
                    ? Image.network(
                        _photoUrl!,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Center(
                          child: Text(
                            _initials(widget.name),
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: Colors.white70,
                            ),
                          ),
                        ),
                      )
                    : Center(
                        child: Text(
                          _initials(widget.name),
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: Colors.white70,
                          ),
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              widget.name,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                height: 1.15,
                fontWeight: focused ? FontWeight.w800 : FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
