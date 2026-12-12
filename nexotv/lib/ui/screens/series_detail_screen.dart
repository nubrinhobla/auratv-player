import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/download/download_manager.dart';
import '../../core/download/video_download_service.dart';
import '../../core/models/iptv_models.dart';
import '../../core/models/user_profile_models.dart';
import '../../core/storage/playlist_repository.dart';
import '../../core/theme/apple_tv_theme.dart';
import '../widgets/cast_carousel.dart';
import '../widgets/tv_focusable.dart';
import 'cinema_player_screen.dart';

/// Tela de Detalhes de Séries (Print 2):
/// - Botão Favoritar / Nos Favoritos
/// - Seletor de outras versões da mesma série presentes na lista IPTV (ex: Dublado, Legendado, 4K)
/// - Episódios em LISTA HORIZONTAL (Thumb 16:9 à esquerda + Título, Duração e Sinopse à direita)
/// - Carrossel clicável de fotos dos atores no rodapé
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
    } else {
      _syncSeasonToLastWatched();
    }
  }

  void _syncSeasonToLastWatched() {
    if (_show.seasons.isEmpty) return;
    final latest = ref.read(appStateProvider).latestProgressForSeries(_show);
    if (latest == null) return;
    for (int i = 0; i < _show.seasons.length; i++) {
      final se = _show.seasons[i];
      if ((latest.seasonNumber != null && se.seasonNumber == latest.seasonNumber) ||
          se.episodes.any((ep) => ep.id == latest.itemId)) {
        _selectedSeasonIdx = i;
        break;
      }
    }
  }

  Future<void> _switchVariant(SeriesShow variant) async {
    if (variant.id == _show.id) return;
    setState(() {
      _show = variant;
      _selectedSeasonIdx = 0;
      _loadError = null;
    });
    if (_show.seasons.isEmpty && _show.xtreamSeriesId != null) {
      await _loadSeasons();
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
          _syncSeasonToLastWatched();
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

  void _playEpisode(
    SeriesSeason season,
    int episodeIdx, {
    bool startFromBeginning = false,
  }) {
    final playlist = season.episodes
        .map(
          (ep) => ep.toPlayableItem(
            _show.title,
            _show.groupTitle,
            seriesId: _show.id,
            seriesPosterUrl: _show.posterUrl ?? _show.backdropUrl,
          ),
        )
        .toList();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CinemaPlayerScreen(
          item: playlist[episodeIdx],
          queueItems: playlist,
          initialQueueIndex: episodeIdx,
          startFromBeginning: startFromBeginning,
        ),
      ),
    );
  }

  Future<void> _downloadEpisodes(Iterable<SeriesEpisode> episodes) async {
    final episodeList = episodes.toList();
    if (episodeList.isEmpty) return;
    try {
      final settings = ref.read(appStateProvider).avSettings;
      final directory = await VideoDownloadService.resolveDirectory(
        settings.videoDownloadDirectory,
      );
      final manager = ref.read(downloadManagerProvider.notifier);
      for (final episode in episodeList) {
        await manager.enqueue(
          episode.toPlayableItem(
            _show.title,
            _show.groupTitle,
            seriesId: _show.id,
            seriesPosterUrl: _show.posterUrl ?? _show.backdropUrl,
          ),
          directory: directory.path,
        );
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              episodeList.length == 1
                  ? 'Episódio adicionado à fila de downloads.'
                  : '${episodeList.length} episódios adicionados à fila de downloads.',
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Não foi possível iniciar o download: $error')),
        );
      }
    }
  }

  /// Resolve qual episódio deve aparecer no botão principal (Retomar, Próximo ou T1 E1).
  ({SeriesSeason season, int epIdx, String label, bool isResume})? _resolvePrimaryEpisode(
    AppState appState,
    List<SeriesSeason> seasons,
    SeriesSeason? activeSeason,
  ) {
    if (seasons.isEmpty) return null;
    final latest = appState.latestProgressForSeries(_show);
    if (latest != null) {
      for (int sIdx = 0; sIdx < seasons.length; sIdx++) {
        final se = seasons[sIdx];
        final eIdx = se.episodes.indexWhere(
          (e) =>
              e.id == latest.itemId ||
              (latest.seasonNumber == se.seasonNumber &&
                  latest.episodeNumber == e.episodeNumber),
        );
        if (eIdx >= 0) {
          final ep = se.episodes[eIdx];
          if (latest.isResumable) {
            return (
              season: se,
              epIdx: eIdx,
              label: 'Retomar T${se.seasonNumber} E${ep.episodeNumber} (${latest.formattedPosition})',
              isResume: true,
            );
          }
          if (eIdx + 1 < se.episodes.length) {
            final nextEp = se.episodes[eIdx + 1];
            return (
              season: se,
              epIdx: eIdx + 1,
              label: 'Próximo: T${se.seasonNumber} E${nextEp.episodeNumber}',
              isResume: false,
            );
          }
          if (sIdx + 1 < seasons.length && seasons[sIdx + 1].episodes.isNotEmpty) {
            final nextSe = seasons[sIdx + 1];
            final nextEp = nextSe.episodes.first;
            return (
              season: nextSe,
              epIdx: 0,
              label: 'Próximo: T${nextSe.seasonNumber} E${nextEp.episodeNumber}',
              isResume: false,
            );
          }
        }
      }
    }
    if (activeSeason != null && activeSeason.episodes.isNotEmpty) {
      return (
        season: activeSeason,
        epIdx: 0,
        label: 'Assistir T${activeSeason.seasonNumber} E${activeSeason.episodes.first.episodeNumber}',
        isResume: false,
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final appState = ref.watch(appStateProvider);
    final variants = ref.read(appStateProvider.notifier).findSeriesVariants(widget.show);
    final isFav = appState.activeUser.favoriteIds.contains(_show.id);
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
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 410),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: bgUrl != null && bgUrl.isNotEmpty
                          ? Image.network(
                              bgUrl,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                            )
                          : const SizedBox.shrink(),
                    ),
                    const Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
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
                    ),

                    Padding(
                      padding: const EdgeInsets.fromLTRB(44, 24, 44, 22),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TvFocusable(
                            borderRadius: 12,
                            focusScale: 1.05,
                            onActivate: () => Navigator.of(context).pop(),
                            builder: (_, focused) => Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                              decoration: BoxDecoration(
                                color: focused ? const Color(0xFFF5F5F7) : Colors.white12,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.arrow_back_rounded,
                                    size: 19,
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
                          const SizedBox(height: 28),
                          Wrap(
                            spacing: 8,
                            children: [
                              _MetaPill(_show.groupTitle),
                              if (_show.year != null && _show.year!.isNotEmpty)
                                _MetaPill(_show.year!),
                              _MetaPill('${seasons.length} Temporada(s)'),
                              ..._show.qualityBadges.map(_MetaPill.new),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            _show.title,
                            style: const TextStyle(
                              fontSize: 34,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.9,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 10),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 780),
                            child: Container(
                              padding: const EdgeInsets.all(13),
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
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.9,
                                      color: AppleTvColors.hdrCyan,
                                    ),
                                  ),
                                  const SizedBox(height: 5),
                                  Text(
                                    (_show.synopsis != null && _show.synopsis!.trim().isNotEmpty)
                                        ? _show.synopsis!
                                        : 'Sinopse não informada pelo provedor IPTV para esta série.',
                                    maxLines: 4,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      height: 1.42,
                                      color: Color(0xE6FFFFFF),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          // Ações principais 100% TvFocusable (mouse + controle remoto + DualSense/Xbox)
                          Builder(
                            builder: (_) {
                              final primary = _resolvePrimaryEpisode(appState, seasons, activeSeason);
                              return Wrap(
                                spacing: 12,
                                runSpacing: 10,
                                children: [
                                  if (primary != null) ...[
                                    TvFocusable(
                                      autofocus: true,
                                      borderRadius: 12,
                                      focusScale: 1.04,
                                      onActivate: () => _playEpisode(
                                        primary.season,
                                        primary.epIdx,
                                        startFromBeginning: false,
                                      ),
                                      builder: (_, focused) => AnimatedContainer(
                                        duration: const Duration(milliseconds: 130),
                                        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 13),
                                        decoration: BoxDecoration(
                                          color: focused ? Colors.white : const Color(0xFFEBEBF0),
                                          borderRadius: BorderRadius.circular(12),
                                          border: Border.all(
                                            color: focused ? AppleTvColors.accentBlue : Colors.transparent,
                                            width: 2,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(Icons.play_arrow_rounded, size: 22, color: Color(0xFF111114)),
                                            const SizedBox(width: 8),
                                            Text(
                                              primary.label,
                                              style: const TextStyle(
                                                fontSize: 14.5,
                                                fontWeight: FontWeight.w800,
                                                color: Color(0xFF111114),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    if (primary.isResume)
                                      TvFocusable(
                                        borderRadius: 12,
                                        focusScale: 1.04,
                                        onActivate: () => _playEpisode(
                                          primary.season,
                                          primary.epIdx,
                                          startFromBeginning: true,
                                        ),
                                        builder: (_, focused) => AnimatedContainer(
                                          duration: const Duration(milliseconds: 130),
                                          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                                          decoration: BoxDecoration(
                                            color: focused ? const Color(0xFFF5F5F7) : const Color(0x22FFFFFF),
                                            borderRadius: BorderRadius.circular(12),
                                            border: Border.all(
                                              color: focused ? Colors.white : Colors.white30,
                                              width: focused ? 2 : 1,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.replay_rounded,
                                                size: 19,
                                                color: focused ? const Color(0xFF111114) : Colors.white,
                                              ),
                                              const SizedBox(width: 8),
                                              Text(
                                                'Do Início',
                                                style: TextStyle(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.w700,
                                                  color: focused ? const Color(0xFF111114) : Colors.white,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                  ],
                                  TvFocusable(
                                    borderRadius: 12,
                                    focusScale: 1.04,
                                    onActivate: () => ref
                                        .read(appStateProvider.notifier)
                                        .toggleFavorite(_show.id),
                                    builder: (_, focused) => AnimatedContainer(
                                      duration: const Duration(milliseconds: 130),
                                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
                                      decoration: BoxDecoration(
                                        color: focused
                                            ? const Color(0xFFF5F5F7)
                                            : (isFav
                                                ? const Color(0x38FF3B30)
                                                : const Color(0x22FFFFFF)),
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                          color: focused
                                              ? Colors.white
                                              : (isFav ? AppleTvColors.liveRed : Colors.white30),
                                          width: focused ? 2 : 1.2,
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                            size: 20,
                                            color: isFav
                                                ? AppleTvColors.liveRed
                                                : (focused ? const Color(0xFF111114) : Colors.white),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            isFav ? 'Nos Favoritos' : 'Favoritar',
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w700,
                                              color: focused ? const Color(0xFF111114) : Colors.white,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // OUTRAS VERSÕES DA MESMA SÉRIE NA LISTA IPTV (Dublado / Legendado / 4K)
            if (variants.length > 1)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(44, 6, 44, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Outras versões disponíveis na sua lista (${variants.length})',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFF5F5F7),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          for (final v in variants)
                            TvFocusable(
                              borderRadius: 12,
                              focusScale: 1.04,
                              onActivate: () => _switchVariant(v),
                              builder: (_, focused) {
                                final active = v.id == _show.id || focused;
                                return AnimatedContainer(
                                  duration: const Duration(milliseconds: 140),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: active
                                        ? const Color(0xFFF5F5F7)
                                        : const Color(0xFF1A1C24),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: active ? Colors.white : const Color(0x26FFFFFF),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        v.title,
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: active
                                              ? const Color(0xFF111114)
                                              : Colors.white,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        v.groupTitle,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: active
                                              ? const Color(0x99111114)
                                              : Colors.white60,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                        ],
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
              // Seletor de Temporadas
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(44, 4, 44, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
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
                                  duration: const Duration(milliseconds: 140),
                                  padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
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
                                      fontSize: 13,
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
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: activeSeason == null
                            ? null
                            : () => _downloadEpisodes(activeSeason.episodes),
                        icon: const Icon(Icons.download_for_offline_outlined, size: 18),
                        label: Text(
                          activeSeason == null
                              ? 'Baixar temporada completa'
                              : 'Baixar temporada completa • ${activeSeason.episodes.length} episódios',
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white30),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // EPISÓDIOS EM FORMA DE LISTA (Thumb à esquerda + Dados e Sinopse à direita!)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(44, 0, 44, 36),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (ctx, idx) {
                      final ep = activeSeason!.episodes[idx];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: _EpisodeListTile(
                          episode: ep,
                          progress: appState.activeUser.watchHistory[ep.id],
                          fallbackThumbUrl: _show.backdropUrl ?? _show.posterUrl,
                          fallbackSynopsis: _show.synopsis,
                          onTap: () => _playEpisode(activeSeason, idx),
                          onDownload: () => _downloadEpisodes([ep]),
                        ),
                      );
                    },
                    childCount: activeSeason?.episodes.length ?? 0,
                  ),
                ),
              ),

              if (_show.castNames.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(44, 0, 44, 56),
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

/// Linha de episódio estilo Apple TV+ / Netflix:
/// Thumb 16:9 à esquerda + Número, Título, Duração e Sinopse à direita!
class _EpisodeListTile extends StatelessWidget {
  final SeriesEpisode episode;
  final WatchProgress? progress;
  final String? fallbackThumbUrl;
  final String? fallbackSynopsis;
  final VoidCallback onTap;
  final VoidCallback onDownload;

  const _EpisodeListTile({
    required this.episode,
    required this.onTap,
    required this.onDownload,
    this.progress,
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
      borderRadius: 16,
      focusScale: 1.018,
      onActivate: onTap,
      builder: (_, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: focused ? const Color(0xFF232735) : AppleTvColors.elevatedCard,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: focused ? Colors.white : AppleTvColors.glassBorder,
            width: focused ? 2.0 : 1.0,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // THUMB 16:9 À ESQUERDA
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                width: 214,
                height: 120,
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
                          child: Icon(
                            Icons.play_circle_outline_rounded,
                            size: 38,
                            color: Colors.white24,
                          ),
                        ),
                      ),
                    Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0x44000000), Colors.transparent, Color(0x88000000)],
                        ),
                      ),
                    ),
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: AppleTvColors.accentBlue.withOpacity(0.92),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'EP ${episode.episodeNumber}',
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
                        bottom: 8,
                        right: 8,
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
                    if (progress != null && (progress!.isCompleted || progress!.ratio > 0))
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: LinearProgressIndicator(
                          value: progress!.isCompleted ? 1.0 : progress!.ratio,
                          minHeight: 4,
                          backgroundColor: Colors.black54,
                          valueColor: AlwaysStoppedAnimation(
                            progress!.isCompleted
                                ? const Color(0xFF30D158)
                                : AppleTvColors.accentBlue,
                          ),
                        ),
                      ),
                    if (focused)
                      Center(
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: const BoxDecoration(
                            color: Color(0xE6FFFFFF),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.play_arrow_rounded,
                            size: 24,
                            color: Color(0xFF111114),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 18),
            // DADOS DO EPISÓDIO + SINOPSE À DIREITA
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'Temporada ${episode.seasonNumber} • Episódio ${episode.episodeNumber}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: AppleTvColors.hdrCyan,
                        ),
                      ),
                      if (episode.durationLabel != null) ...[
                        const SizedBox(width: 10),
                        Text(
                          '•  ${episode.durationLabel!}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppleTvColors.textMuted,
                          ),
                        ),
                      ],
                      if (progress != null && (progress!.isCompleted || progress!.isResumable)) ...[
                        const SizedBox(width: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                          decoration: BoxDecoration(
                            color: progress!.isCompleted
                                ? const Color(0x3330D158)
                                : const Color(0x330A84FF),
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(
                              color: progress!.isCompleted
                                  ? const Color(0x8830D158)
                                  : const Color(0x880A84FF),
                            ),
                          ),
                          child: Text(
                            progress!.isCompleted
                                ? '✓ Assistido'
                                : 'Parou em ${progress!.formattedPosition}',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: progress!.isCompleted
                                  ? const Color(0xFF30D158)
                                  : AppleTvColors.hdrCyan,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    episode.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: AppleTvColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    plot,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      height: 1.4,
                      color: AppleTvColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            TvFocusable(
              borderRadius: 10,
              focusScale: 1.08,
              onActivate: onDownload,
              builder: (_, downloadFocused) => Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: downloadFocused ? Colors.white : Colors.white10,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: downloadFocused ? Colors.white : Colors.white24,
                  ),
                ),
                child: Icon(
                  Icons.download_for_offline_outlined,
                  size: 21,
                  color: downloadFocused ? const Color(0xFF111114) : Colors.white70,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Icon(
              Icons.play_circle_fill_rounded,
              size: 32,
              color: focused ? Colors.white : Colors.white24,
            ),
          ],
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
