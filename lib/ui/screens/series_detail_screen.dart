import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/iptv_models.dart';
import '../../core/storage/playlist_repository.dart';
import '../../core/theme/apple_tv_theme.dart';
import '../widgets/cast_carousel.dart';
import '../widgets/tv_focusable.dart';
import 'cinema_player_screen.dart';

class SeriesDetailScreen extends ConsumerStatefulWidget {
  final SeriesShow show;

  const SeriesDetailScreen({super.key, required this.show});

  @override
  ConsumerState<SeriesDetailScreen> createState() => _SeriesDetailScreenState();
}

class _SeriesDetailScreenState extends ConsumerState<SeriesDetailScreen> {
  late SeriesShow _show;
  int _selectedSeasonIdx = 0;
  bool _loading = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _show = widget.show;
    if (_show.seasons.isEmpty && _show.xtreamSeriesId != null) {
      _loadSeasons();
    }
  }

  Future<void> _loadSeasons() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final updated = await ref
          .read(appStateProvider.notifier)
          .loadSeriesSeasonsIfNeeded(_show);
      if (mounted) {
        setState(() {
          _show = updated;
          if (updated.seasons.isEmpty) {
            _loadError = 'O servidor não retornou episódios para esta série.';
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadError = 'Não foi possível carregar os episódios: $e';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  void _playEpisode(SeriesSeason season, int episodeIdx) {
    final playlist = season.episodes
        .map((ep) => ep.toPlayableItem(_show.title, _show.groupTitle))
        .toList();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CinemaPlayerScreen(
          item: playlist[episodeIdx],
          queueItems: playlist,
          initialQueueIndex: episodeIdx,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final seasons = _show.seasons;
    final activeSeason = seasons.isNotEmpty
        ? seasons[_selectedSeasonIdx.clamp(0, seasons.length - 1)]
        : null;
    final bgUrl = _show.backdropUrl ?? _show.posterUrl;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).pop(),
        const SingleActivator(LogicalKeyboardKey.goBack): () => Navigator.of(context).pop(),
        const SingleActivator(LogicalKeyboardKey.gameButtonB): () => Navigator.of(context).pop(),
      },
      child: Scaffold(
        backgroundColor: AppleTvColors.obsidian,
        body: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: SizedBox(
                height: 470,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (bgUrl != null && bgUrl.isNotEmpty)
                      Image.network(
                        bgUrl,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                      ),
                    Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Color(0x70000000),
                            Color(0xB8080A10),
                            AppleTvColors.obsidian,
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(48, 32, 48, 30),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TvFocusable(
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
                          const Spacer(),
                          Wrap(
                            spacing: 8,
                            children: [
                              if (_show.year != null && _show.year!.isNotEmpty)
                                _MetaPill(_show.year!),
                              _MetaPill('${seasons.length} Temporada(s)'),
                              ..._show.qualityBadges.map(_MetaPill.new),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text(_show.title, style: Theme.of(context).textTheme.displayMedium),
                          const SizedBox(height: 10),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 780),
                            child: Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: const Color(0x22FFFFFF),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: const Color(0x24FFFFFF)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'SINOPSE',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.9,
                                      color: AppleTvColors.hdrCyan,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    (_show.synopsis != null && _show.synopsis!.trim().isNotEmpty)
                                        ? _show.synopsis!
                                        : 'Sinopse não informada pelo provedor IPTV para esta série.',
                                    maxLines: 5,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      height: 1.45,
                                      color: Color(0xE6FFFFFF),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 22),
                          if (activeSeason != null && activeSeason.episodes.isNotEmpty)
                            FilledButton.icon(
                              autofocus: true,
                              onPressed: () => _playEpisode(activeSeason, 0),
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFFF5F5F7),
                                foregroundColor: const Color(0xFF111114),
                                padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(13),
                                ),
                              ),
                              icon: const Icon(Icons.play_arrow_rounded, size: 24),
                              label: Text(
                                'Assistir T${activeSeason.seasonNumber} E${activeSeason.episodes.first.episodeNumber}',
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_loading)
              const SliverFillRemaining(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(color: Colors.white),
                      SizedBox(height: 14),
                      Text('Carregando temporadas e episódios...'),
                    ],
                  ),
                ),
              )
            else if (seasons.isEmpty)
              SliverFillRemaining(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _loadError ?? 'Nenhum episódio encontrado para esta série.',
                        style: const TextStyle(color: Colors.white70, fontSize: 15),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      if (_show.xtreamSeriesId != null)
                        FilledButton.icon(
                          autofocus: true,
                          onPressed: _loadSeasons,
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Tentar novamente'),
                        ),
                    ],
                  ),
                ),
              )
            else ...[
              SliverToBoxAdapter(
                child: FocusTraversalGroup(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(48, 8, 48, 20),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (int i = 0; i < seasons.length; i++)
                          TvFocusable(
                            borderRadius: 12,
                            focusScale: 1.05,
                            onActivate: () => setState(() => _selectedSeasonIdx = i),
                            builder: (_, focused) {
                              final active = i == _selectedSeasonIdx || focused;
                              return AnimatedContainer(
                                duration: const Duration(milliseconds: 150),
                                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                                decoration: BoxDecoration(
                                  color: active
                                      ? const Color(0xFFF5F5F7)
                                      : AppleTvColors.elevatedCard,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: active ? Colors.white : AppleTvColors.glassBorder,
                                  ),
                                ),
                                child: Text(
                                  '${seasons[i].title} (${seasons[i].episodes.length})',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: active
                                        ? const Color(0xFF111114)
                                        : AppleTvColors.textSecondary,
                                  ),
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(48, 0, 48, 56),
                sliver: SliverGrid(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 360,
                    mainAxisExtent: 284,
                    crossAxisSpacing: 22,
                    mainAxisSpacing: 22,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (ctx, idx) {
                      final ep = activeSeason!.episodes[idx];
                      return _EpisodeCard(
                        episode: ep,
                        fallbackThumbUrl: _show.backdropUrl ?? _show.posterUrl,
                        fallbackSynopsis: _show.synopsis,
                        onTap: () => _playEpisode(activeSeason, idx),
                      );
                    },
                    childCount: activeSeason?.episodes.length ?? 0,
                  ),
                ),
              ),
              if (_show.castNames.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(48, 0, 48, 56),
                    child: CastCarousel(castNames: _show.castNames),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EpisodeCard extends StatelessWidget {
  final SeriesEpisode episode;
  final String? fallbackThumbUrl;
  final String? fallbackSynopsis;
  final VoidCallback onTap;

  const _EpisodeCard({
    required this.episode,
    required this.onTap,
    this.fallbackThumbUrl,
    this.fallbackSynopsis,
  });

  @override
  Widget build(BuildContext context) {
    final thumb = (episode.thumbnailUrl != null && episode.thumbnailUrl!.isNotEmpty)
        ? episode.thumbnailUrl
        : fallbackThumbUrl;
    final plot = (episode.synopsis != null && episode.synopsis!.trim().isNotEmpty)
        ? episode.synopsis!.trim()
        : (fallbackSynopsis != null && fallbackSynopsis!.trim().isNotEmpty
            ? fallbackSynopsis!.trim()
            : 'Sinopse do episódio não informada pelo provedor IPTV.');

    return TvFocusable(
      borderRadius: 18,
      focusScale: 1.045,
      onActivate: onTap,
      builder: (_, focused) => ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Container(
          decoration: BoxDecoration(
            color: focused ? const Color(0xFF232735) : AppleTvColors.elevatedCard,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: focused ? Colors.white : AppleTvColors.glassBorder,
              width: focused ? 2.0 : 1.0,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Thumbnail 16:9 do episódio com badge EPISÓDIO + duração + botão Play no foco
              SizedBox(
                height: 150,
                width: double.infinity,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF25304A), Color(0xFF10131C)],
                        ),
                      ),
                    ),
                    if (thumb != null && thumb.isNotEmpty)
                      Image.network(
                        thumb,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const Center(
                          child: Icon(Icons.play_circle_outline_rounded,
                              size: 42, color: Colors.white24),
                        ),
                      ),
                    Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Color(0x66000000),
                            Colors.transparent,
                            Color(0xB8000000),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      top: 10,
                      left: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                        decoration: BoxDecoration(
                          color: AppleTvColors.accentBlue.withOpacity(0.92),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'EPISÓDIO ${episode.episodeNumber}',
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                    if (episode.durationLabel != null)
                      Positioned(
                        top: 10,
                        right: 10,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            episode.durationLabel!,
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    if (focused)
                      Center(
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: const BoxDecoration(
                            color: Color(0xE6FFFFFF),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.play_arrow_rounded,
                            size: 28,
                            color: Color(0xFF111114),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        episode.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppleTvColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Expanded(
                        child: Text(
                          plot,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            height: 1.35,
                            color: AppleTvColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  final String text;
  const _MetaPill(this.text);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: AppleTvColors.glassFill,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppleTvColors.glassBorder),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: AppleTvColors.textPrimary,
        ),
      ),
    );
  }
}
