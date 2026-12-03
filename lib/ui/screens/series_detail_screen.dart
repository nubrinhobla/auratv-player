import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/iptv_models.dart';
import '../../core/storage/playlist_repository.dart';
import '../../core/theme/apple_tv_theme.dart';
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

    return Scaffold(
      backgroundColor: AppleTvColors.obsidian,
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: SizedBox(
              height: 420,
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
                        IconButton.filledTonal(
                          onPressed: () => Navigator.of(context).pop(),
                          style: IconButton.styleFrom(
                            backgroundColor: Colors.white12,
                            foregroundColor: Colors.white,
                          ),
                          icon: const Icon(Icons.arrow_back_rounded),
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
                          constraints: const BoxConstraints(maxWidth: 700),
                          child: Text(
                            _show.synopsis ??
                                'Assista em máxima qualidade 4K HDR com áudio espacial.',
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyMedium,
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
              child: Padding(
                padding: const EdgeInsets.fromLTRB(48, 8, 48, 20),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    for (int i = 0; i < seasons.length; i++)
                      ChoiceChip(
                        label: Text('${seasons[i].title} (${seasons[i].episodes.length})'),
                        selected: i == _selectedSeasonIdx,
                        onSelected: (_) => setState(() => _selectedSeasonIdx = i),
                        selectedColor: const Color(0xFFF5F5F7),
                        backgroundColor: AppleTvColors.elevatedCard,
                        labelStyle: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: i == _selectedSeasonIdx
                              ? const Color(0xFF111114)
                              : AppleTvColors.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(48, 0, 48, 56),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 360,
                  mainAxisExtent: 196,
                  crossAxisSpacing: 22,
                  mainAxisSpacing: 22,
                ),
                delegate: SliverChildBuilderDelegate(
                  (ctx, idx) {
                    final ep = activeSeason!.episodes[idx];
                    return _EpisodeCard(
                      episode: ep,
                      onTap: () => _playEpisode(activeSeason, idx),
                    );
                  },
                  childCount: activeSeason?.episodes.length ?? 0,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _EpisodeCard extends StatefulWidget {
  final SeriesEpisode episode;
  final VoidCallback onTap;

  const _EpisodeCard({required this.episode, required this.onTap});

  @override
  State<_EpisodeCard> createState() => _EpisodeCardState();
}

class _EpisodeCardState extends State<_EpisodeCard> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      onFocusChange: (v) => setState(() => _focused = v),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _focused ? 1.05 : 1.0,
          duration: const Duration(milliseconds: 180),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: _focused
                      ? AppleTvColors.glassFillFocused
                      : AppleTvColors.elevatedCard,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: _focused
                        ? AppleTvColors.glassBorderFocused
                        : AppleTvColors.glassBorder,
                    width: _focused ? 2 : 1,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: AppleTvColors.accentBlue.withOpacity(0.85),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'EPISÓDIO ${widget.episode.episodeNumber}',
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        const Spacer(),
                        if (widget.episode.durationLabel != null)
                          Text(
                            widget.episode.durationLabel!,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppleTvColors.textMuted,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      widget.episode.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppleTvColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: Text(
                        widget.episode.synopsis ?? 'Pressione para reproduzir este episódio.',
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppleTvColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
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
