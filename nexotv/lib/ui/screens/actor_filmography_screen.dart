import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/iptv/actor_service.dart';
import '../../core/models/iptv_models.dart';
import '../../core/storage/playlist_repository.dart';
import '../../core/theme/apple_tv_theme.dart';
import '../widgets/apple_tv_focus_card.dart';
import '../widgets/tv_focusable.dart';
import 'movie_detail_screen.dart';
import 'series_detail_screen.dart';

/// Tela de Filmografia do Ator (Print 4):
/// - Foto grande + biografia resumida do ator selecionado
/// - Lista TODOS os Filmes e Séries da lista IPTV do usuário em que o ator participou
/// - 100% navegável por controle remoto (Setas, OK, Voltar/Esc)
class ActorFilmographyScreen extends ConsumerStatefulWidget {
  final String actorName;
  final String? initialPhotoUrl;

  const ActorFilmographyScreen({
    super.key,
    required this.actorName,
    this.initialPhotoUrl,
  });

  @override
  ConsumerState<ActorFilmographyScreen> createState() => _ActorFilmographyScreenState();
}

class _ActorFilmographyScreenState extends ConsumerState<ActorFilmographyScreen> {
  ActorProfileInfo? _profile;
  bool _loading = true;
  List<IptvItem> _movies = const [];
  List<SeriesShow> _series = const [];

  @override
  void initState() {
    super.initState();
    _loadFilmography();
  }

  Future<void> _loadFilmography() async {
    final appState = ref.read(appStateProvider);
    // Match imediato no catálogo local enquanto busca filmografia pública
    final initial = ActorService.matchInCatalog(
      actorName: widget.actorName,
      knownTitlesNormalized: const {},
      allItems: appState.visibleItems,
      allSeries: appState.visibleSeries,
    );
    if (mounted) {
      setState(() {
        _movies = initial.movies;
        _series = initial.series;
      });
    }

    final prof = await ActorService.fetchActorProfile(widget.actorName);
    final matched = ActorService.matchInCatalog(
      actorName: widget.actorName,
      knownTitlesNormalized: prof.knownTitlesNormalized,
      allItems: appState.visibleItems,
      allSeries: appState.visibleSeries,
    );
    if (mounted) {
      setState(() {
        _profile = prof;
        _movies = matched.movies;
        _series = matched.series;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final photo = _profile?.photoUrl ?? widget.initialPhotoUrl;
    final total = _movies.length + _series.length;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).pop(),
        const SingleActivator(LogicalKeyboardKey.goBack): () => Navigator.of(context).pop(),
        const SingleActivator(LogicalKeyboardKey.gameButtonB): () => Navigator.of(context).pop(),
      },
      child: Scaffold(
        backgroundColor: AppleTvColors.obsidian,
        body: SafeArea(
          child: FocusTraversalGroup(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(52, 24, 52, 56),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: TvFocusable(
                    borderRadius: 12,
                    focusScale: 1.05,
                    onActivate: () => Navigator.of(context).pop(),
                    builder: (_, focused) => Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: focused ? const Color(0xFFF5F5F7) : Colors.white12,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.arrow_back_rounded,
                            size: 20,
                            color: focused ? const Color(0xFF111114) : Colors.white,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Voltar',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: focused ? const Color(0xFF111114) : Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      width: 112,
                      height: 112,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white30, width: 2),
                        gradient: const LinearGradient(
                          colors: [Color(0xFF283554), Color(0xFF141824)],
                        ),
                      ),
                      child: ClipOval(
                        child: photo != null && photo.isNotEmpty
                            ? Image.network(
                                photo,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => _ActorMonogram(widget.actorName, 36),
                              )
                            : _ActorMonogram(widget.actorName, 36),
                      ),
                    ),
                    const SizedBox(width: 26),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.actorName,
                            style: const TextStyle(
                              fontSize: 38,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -1.0,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Text(
                                _loading
                                    ? 'Buscando títulos na sua lista IPTV...'
                                    : '$total título(s) disponível(is) na sua lista IPTV',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: AppleTvColors.hdrCyan,
                                ),
                              ),
                              if (_loading) ...[
                                const SizedBox(width: 10),
                                const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppleTvColors.hdrCyan,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          if (_profile?.bio != null && _profile!.bio!.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Text(
                              _profile!.bio!,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13.5,
                                height: 1.45,
                                color: Colors.white70,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 36),
                if (_movies.isNotEmpty) ...[
                  Text(
                    'Filmes na sua lista (${_movies.length})',
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFF5F5F7),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 20,
                    runSpacing: 20,
                    children: [
                      for (int i = 0; i < _movies.length; i++)
                        AppleTvFocusCard(
                          autofocus: i == 0,
                          item: _movies[i],
                          width: 205,
                          height: 295,
                          isPortraitPoster: true,
                          onSelect: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => MovieDetailScreen(movie: _movies[i]),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 34),
                ],
                if (_series.isNotEmpty) ...[
                  Text(
                    'Séries na sua lista (${_series.length})',
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFF5F5F7),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 20,
                    runSpacing: 20,
                    children: [
                      for (int i = 0; i < _series.length; i++)
                        AppleTvFocusCard(
                          autofocus: _movies.isEmpty && i == 0,
                          item: IptvItem(
                            id: _series[i].id,
                            title: _series[i].title,
                            streamUrl: '',
                            groupTitle: _series[i].groupTitle,
                            contentType: MediaContentType.series,
                            logoUrl: _series[i].posterUrl,
                            backdropUrl: _series[i].backdropUrl,
                            qualityBadges: _series[i].qualityBadges,
                          ),
                          width: 205,
                          height: 295,
                          isPortraitPoster: true,
                          onSelect: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => SeriesDetailScreen(show: _series[i]),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
                if (!_loading && _movies.isEmpty && _series.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(28),
                    decoration: BoxDecoration(
                      color: AppleTvColors.elevatedCard,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: AppleTvColors.glassBorder),
                    ),
                    child: Text(
                      'Nenhum outro filme ou série com ${widget.actorName} foi encontrado na sua lista IPTV atual.',
                      style: const TextStyle(color: Colors.white70, fontSize: 15),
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

class _ActorMonogram extends StatelessWidget {
  final String name;
  final double fontSize;

  const _ActorMonogram(this.name, this.fontSize);

  @override
  Widget build(BuildContext context) {
    final parts = name.trim().split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
    final initials = parts.length >= 2
        ? '${parts.first[0]}${parts.last[0]}'.toUpperCase()
        : (parts.isNotEmpty ? parts.first[0].toUpperCase() : '?');
    return Center(
      child: Text(
        initials,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w800,
          color: Colors.white70,
        ),
      ),
    );
  }
}
