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

/// Tela de detalhes de série: hero cinematográfico, temporadas e episódios em cards
/// horizontais no mesmo enquadramento da biblioteca de filmes, operável por controle remoto.
class SeriesDetailScreen extends ConsumerStatefulWidget {
  final SeriesShow show;
  final VoidCallback? onBack;

  const SeriesDetailScreen({
    super.key,
    required this.show,
    this.onBack,
  });

  @override
  ConsumerState<SeriesDetailScreen> createState() => _SeriesDetailScreenState();
}

class _SeriesDetailScreenState extends ConsumerState<SeriesDetailScreen> {
  late SeriesShow _show;
  final FocusNode _firstSeasonFocusNode =
      FocusNode(debugLabel: 'series-first-season');
  final FocusNode _firstEpisodeFocusNode =
      FocusNode(debugLabel: 'series-first-episode');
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

  @override
  void dispose() {
    _firstSeasonFocusNode.dispose();
    _firstEpisodeFocusNode.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant SeriesDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.show.id != widget.show.id) {
      _show = widget.show;
      _selectedSeasonIdx = 0;
      _loadError = null;
      if (_show.seasons.isEmpty && _show.xtreamSeriesId != null) {
        _loadSeasons();
      } else {
        _syncSeasonToLastWatched();
      }
    }
  }

  void _goBack() {
    if (widget.onBack != null) {
      widget.onBack!();
    } else {
      Navigator.of(context).maybePop();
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
    // Keep the complete, chronologically ordered series queue in the player so
    // autoplay can continue across season boundaries, not only within this row.
    final orderedEpisodes = _show.episodesInPlaybackOrder;
    final selectedEpisode = season.episodes[episodeIdx];
    final queueIndex = orderedEpisodes.indexWhere(
      (episode) => episode.id == selectedEpisode.id,
    );
    if (queueIndex < 0) return;
    final playlist = orderedEpisodes
        .map(
          (episode) => episode.toPlayableItem(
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
          item: playlist[queueIndex],
          queueItems: playlist,
          initialQueueIndex: queueIndex,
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

  Future<void> _manageCollection() async {
    final collections = ref.read(appStateProvider).activeUser.favoriteCollections;
    final selected = collections.entries
        .where((entry) => entry.value.contains(_show.id))
        .map((entry) => entry.key)
        .toSet();
    final result = await showDialog<Set<String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xEE09090B),
          title: const Text('Adicionar a uma lista'),
          content: SizedBox(
            width: 380,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final name in collections.keys)
                    CheckboxListTile(
                      value: selected.contains(name),
                      title: Text(name),
                      activeColor: AppleTvColors.atmosPurple,
                      onChanged: (value) => setDialogState(() {
                        if (value == true) {
                          selected.add(name);
                        } else {
                          selected.remove(name);
                        }
                      }),
                    ),
                  ListTile(
                    leading: const Icon(Icons.add_rounded),
                    title: const Text('Criar nova lista'),
                    onTap: () => Navigator.pop(dialogContext, <String>{'__create__'}),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, selected),
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || result == null) return;

    Set<String> memberships = result;
    if (result.contains('__create__')) {
      final controller = TextEditingController();
      final name = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: const Color(0xEE09090B),
          title: const Text('Nova lista'),
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Nome da lista'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
              child: const Text('Criar'),
            ),
          ],
        ),
      );
      controller.dispose();
      if (name == null || name.trim().isEmpty || !mounted) return;
      await ref.read(appStateProvider.notifier).createFavoriteCollection(name.trim());
      memberships = {name.trim()};
    }

    final notifier = ref.read(appStateProvider.notifier);
    for (final name in {...collections.keys, ...memberships}) {
      await notifier.setFavoriteCollectionMembership(
        collection: name,
        itemId: _show.id,
        included: memberships.contains(name),
      );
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
        ? seasons[_selectedSeasonIdx.clamp(0, seasons.length - 1).toInt()]
        : null;
    final backdrop = _show.backdropUrl ?? _show.posterUrl;
    final poster = _show.posterUrl ?? _show.backdropUrl;
    final sourceId = _show.sourceProfileId ??
        (appState.profiles.length == 1 ? appState.profiles.first.id : null);
    final sourceName = appState.profiles
            .where((profile) => profile.id == sourceId)
            .map((profile) => profile.name)
            .firstOrNull ??
        'Biblioteca local';
    final metadata = [
      if (_show.year?.trim().isNotEmpty == true) _show.year!.trim(),
      if (_show.groupTitle.trim().isNotEmpty) _show.groupTitle.trim(),
      sourceName,
    ].join('  •  ');

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _goBack,
        const SingleActivator(LogicalKeyboardKey.goBack): _goBack,
        const SingleActivator(LogicalKeyboardKey.browserBack): _goBack,
        const SingleActivator(LogicalKeyboardKey.backspace): _goBack,
        const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): _goBack,
        const SingleActivator(LogicalKeyboardKey.gameButtonB): _goBack,
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final heroHeight =
                  (constraints.maxHeight * 0.41).clamp(320.0, 360.0).toDouble();
              final posterWidth =
                  (constraints.maxWidth * 0.071).clamp(84.0, 104.0).toDouble();
              final posterHeight = posterWidth * 1.5;
              final cardWidth =
                  ((constraints.maxWidth - 92) / 5).clamp(205.0, 262.0).toDouble();
              final cardImageHeight = cardWidth / 1.77;

              return SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: heroHeight,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          const ColoredBox(color: Colors.black),
                          if (backdrop != null && backdrop.isNotEmpty)
                            Positioned.fill(
                              child: Image.network(
                                backdrop,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) =>
                                    const ColoredBox(color: Colors.black),
                              ),
                            ),
                          const Positioned.fill(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Color(0x16000000),
                                    Color(0x08000000),
                                    Color(0xA6000000),
                                    Colors.black,
                                  ],
                                  stops: [0, 0.38, 0.76, 1],
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            left: 14,
                            top: 12,
                            child: _SeriesHeroAction(
                              icon: Icons.arrow_back_rounded,
                              compact: true,
                              onActivate: _goBack,
                            ),
                          ),
                          Positioned(
                            left: 32,
                            bottom: 0,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    width: posterWidth,
                                    height: posterHeight,
                                    color: const Color(0xFF171923),
                                    child: poster == null || poster.isEmpty
                                        ? const Icon(
                                            Icons.tv_rounded,
                                            color: Colors.white38,
                                            size: 42,
                                          )
                                        : Image.network(
                                            poster,
                                            fit: BoxFit.cover,
                                            errorBuilder: (_, __, ___) => const Icon(
                                              Icons.tv_rounded,
                                              color: Colors.white38,
                                              size: 42,
                                            ),
                                          ),
                                  ),
                                ),
                                const SizedBox(width: 16),
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: constraints.maxWidth - posterWidth - 88,
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        children: [
                                          _SeriesHeroAction(
                                            icon: Icons.play_arrow_rounded,
                                            label: 'Assistir agora',
                                            primary: true,
                                            autofocus: seasons.isNotEmpty,
                                            onActivate: () {
                                              final primary = _resolvePrimaryEpisode(
                                                appState,
                                                seasons,
                                                activeSeason,
                                              );
                                              if (primary != null) {
                                                _playEpisode(
                                                  primary.season,
                                                  primary.epIdx,
                                                  startFromBeginning: false,
                                                );
                                              }
                                            },
                                          ),
                                          _SeriesHeroAction(
                                            icon: isFav
                                                ? Icons.favorite_rounded
                                                : Icons.favorite_border_rounded,
                                            iconColor: isFav
                                                ? AppleTvColors.liveRed
                                                : null,
                                            onActivate: () => ref
                                                .read(appStateProvider.notifier)
                                                .toggleFavorite(_show.id),
                                          ),
                                          _SeriesHeroAction(
                                            icon: Icons.playlist_add_rounded,
                                            onActivate: _manageCollection,
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 10),
                                      Text(
                                        metadata,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xE6FFFFFF),
                                        ),
                                      ),
                                      if (_show.synopsis?.trim().isNotEmpty == true) ...[
                                        const SizedBox(height: 7),
                                        SizedBox(
                                          width: constraints.maxWidth - posterWidth - 88,
                                          child: Text(
                                            _show.synopsis!.trim(),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: Color(0xF2FFFFFF),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 56, 18, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Text(
                                'Temporadas:',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(width: 12),
                              if (seasons.isNotEmpty)
                                Flexible(
                                  child: SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: Row(
                                      children: [
                                        for (int i = 0; i < seasons.length; i++) ...[
                                          if (i > 0) const SizedBox(width: 8),
                                          _SeasonPill(
                                            title: seasons[i].title,
                                            selected: i == _selectedSeasonIdx,
                                            focusNode: i == 0
                                                ? _firstSeasonFocusNode
                                                : null,
                                            onMoveDown: () {
                                              if (_firstEpisodeFocusNode.context != null) {
                                                _firstEpisodeFocusNode.requestFocus();
                                              }
                                            },
                                            onTap: () => setState(
                                              () => _selectedSeasonIdx = i,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 15),
                          if (activeSeason != null)
                            _SeriesDownloadButton(
                              label: 'Baixar temporada completa',
                              onActivate: () => _downloadEpisodes(activeSeason.episodes),
                            ),
                          if (activeSeason != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              'Tamanho não informado',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.white60,
                              ),
                            ),
                          ],
                          const SizedBox(height: 13),
                          Row(
                            children: [
                              const Text(
                                'Episódios:',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(width: 9),
                              const Icon(
                                Icons.swipe_rounded,
                                size: 14,
                                color: Colors.white70,
                              ),
                              const SizedBox(width: 5),
                              const Text(
                                'Deslize para ver mais',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.white70,
                                ),
                              ),
                              const Spacer(),
                              if (_loading)
                                const SizedBox(
                                  width: 15,
                                  height: 15,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white70,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 10),
                        ],
                      ),
                    ),
                    if (activeSeason != null && activeSeason.episodes.isNotEmpty)
                      SizedBox(
                        height: cardImageHeight + 142,
                        child: ListView.separated(
                          padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
                          scrollDirection: Axis.horizontal,
                          itemCount: activeSeason.episodes.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 14),
                          itemBuilder: (context, index) {
                            final episode = activeSeason.episodes[index];
                            return _SeriesEpisodeCard(
                              width: cardWidth,
                              imageHeight: cardImageHeight,
                              episode: episode,
                              seriesTitle: _show.title,
                              focusNode: index == 0 ? _firstEpisodeFocusNode : null,
                              onMoveUp: () => _firstSeasonFocusNode.requestFocus(),
                              progress: appState.activeUser.watchHistory[episode.id],
                              fallbackImage: _show.backdropUrl ?? _show.posterUrl,
                              onPlay: () => _playEpisode(activeSeason, index),
                              onDownload: () => _downloadEpisodes([episode]),
                            );
                          },
                        ),
                      )
                    else if (!_loading)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 0, 18, 32),
                        child: Text(
                          _loadError ?? 'Nenhum episódio encontrado para esta série.',
                          style: const TextStyle(color: Colors.white70, fontSize: 13),
                        ),
                      ),
                    if (variants.length > 1)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 20, 18, 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Outras versões',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final variant in variants)
                                  _SeasonPill(
                                    title: variant.title,
                                    selected: variant.id == _show.id,
                                    onTap: () => _switchVariant(variant),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    if (_show.castNames.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 20, 18, 40),
                        child: CastCarousel(castNames: _show.castNames),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

}

class _SeriesHeroAction extends StatelessWidget {
  final IconData icon;
  final String? label;
  final VoidCallback onActivate;
  final bool primary;
  final bool compact;
  final bool autofocus;
  final Color? iconColor;

  const _SeriesHeroAction({
    required this.icon,
    required this.onActivate,
    this.label,
    this.primary = false,
    this.compact = false,
    this.autofocus = false,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    final width = compact ? 38.0 : (label == null ? 40.0 : 124.0);
    return TvFocusable(
      autofocus: autofocus,
      borderRadius: 11,
      focusScale: 1.045,
      onActivate: onActivate,
      builder: (_, focused) {
        final filled = primary || focused;
        final foreground = filled ? const Color(0xFF201A27) : Colors.white;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          width: width,
          height: 38,
          decoration: BoxDecoration(
            color: primary
                ? const Color(0xFFF7F6F8)
                : focused
                    ? const Color(0xFFF7F6F8)
                    : const Color(0x8806070A),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: focused ? Colors.white : const Color(0x66FFFFFF),
              width: focused ? 2 : 1,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: compact ? 18 : 17, color: iconColor ?? foreground),
              if (label != null) ...[
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: foreground,
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _SeasonPill extends StatelessWidget {
  final String title;
  final bool selected;
  final VoidCallback onTap;
  final FocusNode? focusNode;
  final VoidCallback? onMoveDown;

  const _SeasonPill({
    required this.title,
    required this.selected,
    required this.onTap,
    this.focusNode,
    this.onMoveDown,
  });

  @override
  Widget build(BuildContext context) => TvFocusable(
        focusNode: focusNode,
        borderRadius: 10,
        focusScale: 1.04,
        onActivate: onTap,
        onMoveDown: onMoveDown,
        prioritizeDirectionalCallbacks: onMoveDown != null,
        builder: (_, focused) => AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
          decoration: BoxDecoration(
            color: focused
                ? const Color(0xFFF5F3F8)
                : selected
                    ? const Color(0xFF261D31)
                    : const Color(0xFF111114),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected || focused
                  ? const Color(0xFF8D5DBA)
                  : const Color(0x55FFFFFF),
            ),
          ),
          child: Text(
            title,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: focused
                  ? const Color(0xFF201A27)
                  : selected
                      ? const Color(0xFFD5AEFF)
                      : Colors.white,
            ),
          ),
        ),
      );
}

class _SeriesDownloadButton extends StatelessWidget {
  final String label;
  final VoidCallback onActivate;

  const _SeriesDownloadButton({required this.label, required this.onActivate});

  @override
  Widget build(BuildContext context) => TvFocusable(
        borderRadius: 10,
        focusScale: 1.03,
        onActivate: onActivate,
        builder: (_, focused) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
          decoration: BoxDecoration(
            color: focused ? Colors.white : Colors.black,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: focused ? Colors.white : const Color(0x66FFFFFF),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.cloud_download_outlined,
                size: 15,
                color: focused ? Colors.black : Colors.white,
              ),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: focused ? Colors.black : Colors.white,
                ),
              ),
            ],
          ),
        ),
      );
}

class _SeriesEpisodeCard extends StatelessWidget {
  final double width;
  final double imageHeight;
  final SeriesEpisode episode;
  final String seriesTitle;
  final WatchProgress? progress;
  final String? fallbackImage;
  final VoidCallback onPlay;
  final VoidCallback onDownload;
  final FocusNode? focusNode;
  final VoidCallback? onMoveUp;

  const _SeriesEpisodeCard({
    required this.width,
    required this.imageHeight,
    required this.episode,
    required this.seriesTitle,
    required this.onPlay,
    required this.onDownload,
    this.focusNode,
    this.onMoveUp,
    this.progress,
    this.fallbackImage,
  });

  @override
  Widget build(BuildContext context) {
    final image = episode.thumbnailUrl?.trim().isNotEmpty == true
        ? episode.thumbnailUrl
        : fallbackImage;
    final title = episode.title.trim().isEmpty
        ? 'E${episode.episodeNumber.toString().padLeft(2, '0')}'
        : episode.title;
    final playbackTitle =
        'S${episode.seasonNumber.toString().padLeft(2, '0')}E${episode.episodeNumber.toString().padLeft(2, '0')}';
    final displayTitle = RegExp(r'S\d{1,2}E\d{1,2}', caseSensitive: false)
            .hasMatch(title)
        ? title
        : '${seriesTitle.trim()} $playbackTitle';

    return SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TvFocusable(
            focusNode: focusNode,
            borderRadius: 12,
            focusScale: 1.025,
            onActivate: onPlay,
            onMoveUp: onMoveUp,
            prioritizeDirectionalCallbacks: true,
            builder: (_, focused) => ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                width: width,
                height: imageHeight,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (image != null && image.isNotEmpty)
                      Image.network(
                        image,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const ColoredBox(
                          color: Color(0xFF171923),
                        ),
                      )
                    else
                      const ColoredBox(color: Color(0xFF171923)),
                    if (progress != null &&
                        (progress!.isCompleted || progress!.ratio > 0))
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: LinearProgressIndicator(
                          value: progress!.isCompleted ? 1 : progress!.ratio,
                          minHeight: 3,
                          backgroundColor: Colors.black54,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            progress!.isCompleted
                                ? const Color(0xFF30D158)
                                : const Color(0xFF8C59B5),
                          ),
                        ),
                      ),
                    if (focused)
                      const Center(
                        child: Icon(
                          Icons.play_circle_fill_rounded,
                          size: 40,
                          color: Colors.white,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'EPISÓDIO ${episode.episodeNumber}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
              color: Colors.white54,
            ),
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              Expanded(
                child: Text(
                  displayTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              TvFocusable(
                borderRadius: 18,
                focusScale: 1.08,
                onActivate: onDownload,
                builder: (_, focused) => Container(
                  width: 31,
                  height: 31,
                  decoration: BoxDecoration(
                    color: focused ? Colors.white : const Color(0xFF111114),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: focused ? Colors.white : const Color(0x66FFFFFF),
                    ),
                  ),
                  child: Icon(
                    Icons.cloud_download_outlined,
                    size: 16,
                    color: focused ? Colors.black : Colors.white,
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(left: 3, top: 2),
            child: Text(
              'Tamanho não informado',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: Colors.white60,
              ),
            ),
          ),
          const SizedBox(height: 7),
          Text(
            episode.synopsis?.trim().isNotEmpty == true
                ? episode.synopsis!.trim()
                : 'Nenhuma sinopse disponível',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 10.5, color: Colors.white70),
          ),
          const SizedBox(height: 4),
          Text(
            progress?.formattedPosition ?? '0 min 0 s',
            style: const TextStyle(fontSize: 10, color: Colors.white60),
          ),
        ],
      ),
    );
  }
}
