import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/iptv_models.dart';
import '../../core/storage/playlist_repository.dart';
import '../../core/theme/apple_tv_theme.dart';
import '../widgets/apple_tv_focus_card.dart';
import '../../core/input/spatial_focus_helper.dart';
import '../widgets/tv_focusable.dart';

enum _CatalogSortMode {
  addedDesc('Mais novos primeiro'),
  addedAsc('Mais antigos primeiro'),
  alphaAsc('Alfabética (A → Z)'),
  alphaDesc('Alfabética (Z → A)');

  final String label;
  const _CatalogSortMode(this.label);
}

class _CategoryGroupEntry {
  final String key;
  final String label;
  final IconData icon;
  final int count;

  const _CategoryGroupEntry({
    required this.key,
    required this.label,
    required this.icon,
    required this.count,
  });
}

/// Tela exclusiva de categoria (TV ao Vivo, Filmes ou Séries) com navegação
/// D-Pad 100% DETERMINÍSTICA entre Barra de Grupos, Busca e Grade de Conteúdos:
/// - ▶ em qualquer grupo -> foca imediatamente o 1º item da grade à direita
/// - ◀ na coluna 0 da grade -> retorna imediatamente ao grupo ativo na barra esquerda
/// - ▲ na linha 0 da grade -> foca a barra de busca no topo
/// - ▼ na barra de busca -> foca o 1º item da grade
/// - Voltar/Esc na grade -> retorna para a barra de grupos; na barra -> volta ao Menu Principal
class CategoryBrowserScreen extends ConsumerStatefulWidget {
  static const releasesGroupKey = '__releases__';

  final MediaContentType contentType;
  final ValueChanged<IptvItem> onSelectItem;
  final ValueChanged<SeriesShow> onSelectSeries;
  final VoidCallback onBackToMainMenu;
  final String? initialGroupKey;

  const CategoryBrowserScreen({
    super.key,
    required this.contentType,
    required this.onSelectItem,
    required this.onSelectSeries,
    required this.onBackToMainMenu,
    this.initialGroupKey,
  });

  @override
  ConsumerState<CategoryBrowserScreen> createState() => _CategoryBrowserScreenState();
}

class _CategoryBrowserScreenState extends ConsumerState<CategoryBrowserScreen> {
  static const _kFavorites = '__favorites__';
  static const _kContinue = '__continue__';
  static const _kRecent = '__recent__';
  static const _kAll = '__all__';
  static const _kRecentlyAdded = '__recently_added__';
  static const _kReleases = CategoryBrowserScreen.releasesGroupKey;

  String _selectedGroupKey = _kAll;
  String _searchText = '';
  _CatalogSortMode _sortMode = _CatalogSortMode.addedDesc;
  final TextEditingController _searchCtrl = TextEditingController();

  final FocusNode _activeGroupFocusNode = FocusNode(debugLabel: 'cat_active_group');
  final FocusNode _firstGridItemFocusNode = FocusNode(debugLabel: 'cat_first_grid_item');
  final FocusNode _searchFocusNode = FocusNode(debugLabel: 'cat_search');
  final FocusNode _sidebarScopeNode = FocusNode(debugLabel: 'cat_sidebar_scope');
  final FocusNode _gridPanelNode = FocusNode(debugLabel: 'cat_grid_panel');

  @override
  void initState() {
    super.initState();
    if (widget.initialGroupKey != null) {
      _selectedGroupKey = widget.initialGroupKey!;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _activeGroupFocusNode.requestFocus();
    });
  }

  @override
  void didUpdateWidget(covariant CategoryBrowserScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.contentType != widget.contentType ||
        oldWidget.initialGroupKey != widget.initialGroupKey) {
      _selectedGroupKey = widget.initialGroupKey ?? _kAll;
      _searchText = '';
      _searchCtrl.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _activeGroupFocusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _activeGroupFocusNode.dispose();
    _firstGridItemFocusNode.dispose();
    _searchFocusNode.dispose();
    _sidebarScopeNode.dispose();
    _gridPanelNode.dispose();
    super.dispose();
  }

  void _focusFirstGridItem({bool waitForRebuild = false}) {
    final anchor = FocusManager.instance.primaryFocus?.rect.center;
    void moveNow() {
      if (!mounted) return;
      SpatialFocusHelper.focusBestVisibleInNode(
        _gridPanelNode,
        context,
        anchorCenter: anchor,
        minRightX: 230.0,
      );
    }

    if (!waitForRebuild) {
      moveNow();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => moveNow());
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  List<IptvItem> _applyMovieSort(List<IptvItem> list) {
    final copy = [...list];
    switch (_sortMode) {
      case _CatalogSortMode.addedDesc:
        copy.sort((a, b) => b.addedTimestamp.compareTo(a.addedTimestamp));
      case _CatalogSortMode.addedAsc:
        copy.sort((a, b) => a.addedTimestamp.compareTo(b.addedTimestamp));
      case _CatalogSortMode.alphaAsc:
        copy.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      case _CatalogSortMode.alphaDesc:
        copy.sort((a, b) => b.title.toLowerCase().compareTo(a.title.toLowerCase()));
    }
    return copy;
  }

  List<SeriesShow> _applySeriesSort(List<SeriesShow> list) {
    final copy = [...list];
    switch (_sortMode) {
      case _CatalogSortMode.addedDesc:
        copy.sort((a, b) => b.addedTimestamp.compareTo(a.addedTimestamp));
      case _CatalogSortMode.addedAsc:
        copy.sort((a, b) => a.addedTimestamp.compareTo(b.addedTimestamp));
      case _CatalogSortMode.alphaAsc:
        copy.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      case _CatalogSortMode.alphaDesc:
        copy.sort((a, b) => b.title.toLowerCase().compareTo(a.title.toLowerCase()));
    }
    return copy;
  }

  Future<void> _showSortDialog() async {
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF181A22),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: const Text('Ordenar Catálogo'),
        content: SizedBox(
          width: 390,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final mode in _CatalogSortMode.values)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: TvFocusable(
                    autofocus: mode == _sortMode,
                    borderRadius: 12,
                    focusScale: 1.03,
                    onActivate: () {
                      setState(() => _sortMode = mode);
                      Navigator.pop(ctx);
                    },
                    builder: (_, focused) => Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                      decoration: BoxDecoration(
                        color: focused
                            ? const Color(0xFFF5F5F7)
                            : (mode == _sortMode
                                ? const Color(0x330A84FF)
                                : const Color(0x18FFFFFF)),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              mode.label,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                color: focused ? const Color(0xFF111114) : Colors.white,
                              ),
                            ),
                          ),
                          if (mode == _sortMode)
                            Icon(
                              Icons.check_circle_rounded,
                              size: 19,
                              color: focused ? AppleTvColors.accentBlue : AppleTvColors.hdrCyan,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _focusActiveGroup() {
    if (!mounted) return;
    SpatialFocusHelper.focusSidebar(_activeGroupFocusNode, _sidebarScopeNode);
  }

  void _selectGroupAndEnterGrid(String key) {
    final changed = _selectedGroupKey != key;
    if (changed) {
      setState(() => _selectedGroupKey = key);
    }
    _focusFirstGridItem(waitForRebuild: changed);
  }

  bool _isOscar2025Group(String name) =>
      name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '').contains('oscar2025');

  bool _isReleasesGroup(String name) {
    if (_isOscar2025Group(name)) return false;
    final l = name.toLowerCase();
    return l.contains('lançamento') ||
        l.contains('lancamento') ||
        l.contains('novidade') ||
        l.contains('releases') ||
        l.contains('2026') ||
        l.contains('2025');
  }

  List<String> _orderPlaylistGroups(List<String> rawOrder) {
    final seen = <String>{};
    final unique = <String>[];
    for (final g in rawOrder) {
      if (seen.add(g)) unique.add(g);
    }
    if (widget.contentType == MediaContentType.live) {
      return unique;
    }
    final releases = unique.where(_isReleasesGroup).toList();
    final others = unique.where((g) => !_isReleasesGroup(g)).toList();
    return [...releases, ...others];
  }

  KeyEventResult _handleScreenBack(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final k = event.logicalKey;
    if (k == LogicalKeyboardKey.escape ||
        k == LogicalKeyboardKey.goBack ||
        k == LogicalKeyboardKey.gameButtonB) {
      if (_sidebarScopeNode.hasFocus) {
        widget.onBackToMainMenu();
      } else {
        _focusActiveGroup();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final appState = ref.watch(appStateProvider);
    final user = appState.activeUser;
    final favSet = user.favoriteIds.toSet();
    final hist = user.watchHistory;
    final q = _searchText.trim().toLowerCase();

    final categoryTitle = switch (widget.contentType) {
      MediaContentType.live => 'TV ao Vivo',
      MediaContentType.movie => 'Filmes',
      MediaContentType.series => 'Séries',
    };

    if (widget.contentType == MediaContentType.series) {
      return Focus(
        onKeyEvent: _handleScreenBack,
        child: _buildSeriesLayout(
          appState: appState,
          categoryTitle: categoryTitle,
          favSet: favSet,
          hist: hist,
          query: q,
        ),
      );
    }

    final allItems = appState.visibleItems
        .where((i) => i.contentType == widget.contentType)
        .toList();

    final favItems = allItems.where((i) => favSet.contains(i.id)).toList();
    final continueItems = allItems
        .where((i) => hist[i.id]?.isResumable == true)
        .toList()
      ..sort((a, b) => hist[b.id]!.updatedAt.compareTo(hist[a.id]!.updatedAt));
    final recentItems = allItems.where((i) => hist.containsKey(i.id)).toList()
      ..sort((a, b) => hist[b.id]!.updatedAt.compareTo(hist[a.id]!.updatedAt));
    final releaseMovies = allItems
        .where((i) => _isReleasesGroup('${i.groupTitle} ${i.title}'))
        .toList();

    final orderedGroupNames = _orderPlaylistGroups(
      allItems
          .map((i) => i.groupTitle)
          .where((group) => !_isOscar2025Group(group))
          .toList(),
    );

    final countsByGroup = <String, int>{};
    for (final item in allItems) {
      countsByGroup[item.groupTitle] = (countsByGroup[item.groupTitle] ?? 0) + 1;
    }

    final sidebarEntries = <_CategoryGroupEntry>[
      _CategoryGroupEntry(
        key: _kFavorites,
        label: 'Favoritos',
        icon: Icons.favorite_rounded,
        count: favItems.length,
      ),
      if (widget.contentType == MediaContentType.movie)
        _CategoryGroupEntry(
          key: _kContinue,
          label: 'Continue Assistindo',
          icon: Icons.play_circle_outline_rounded,
          count: continueItems.length,
        ),
      _CategoryGroupEntry(
        key: _kRecent,
        label: 'Histórico de Visualização',
        icon: Icons.history_rounded,
        count: recentItems.length,
      ),
      if (widget.contentType == MediaContentType.movie)
        _CategoryGroupEntry(
          key: _kReleases,
          label: 'Lançamentos',
          icon: Icons.auto_awesome_rounded,
          count: releaseMovies.length,
        ),
      _CategoryGroupEntry(
        key: _kAll,
        label: widget.contentType == MediaContentType.live ? 'Todos os Canais' : 'Todos os Filmes',
        icon: widget.contentType == MediaContentType.live
            ? Icons.live_tv_rounded
            : Icons.movie_outlined,
        count: allItems.length,
      ),
      for (final g in orderedGroupNames)
        _CategoryGroupEntry(
          key: g,
          label: g,
          icon: _isReleasesGroup(g)
              ? Icons.auto_awesome_rounded
              : (widget.contentType == MediaContentType.live
                  ? Icons.tv_rounded
                  : Icons.folder_outlined),
          count: countsByGroup[g] ?? 0,
        ),
    ];

    if (!sidebarEntries.any((e) => e.key == _selectedGroupKey)) {
      _selectedGroupKey = _kAll;
    }

    List<IptvItem> activeList;
    if (_selectedGroupKey == _kFavorites) {
      activeList = favItems;
    } else if (_selectedGroupKey == _kContinue) {
      activeList = continueItems;
    } else if (_selectedGroupKey == _kRecent) {
      activeList = recentItems;
    } else if (_selectedGroupKey == _kReleases && widget.contentType == MediaContentType.movie) {
      activeList = releaseMovies;
    } else if (_selectedGroupKey == _kAll) {
      activeList = allItems;
    } else {
      activeList = allItems.where((i) => i.groupTitle == _selectedGroupKey).toList();
    }

    if (q.isNotEmpty) {
      activeList = activeList
          .where((i) =>
              i.title.toLowerCase().contains(q) ||
              i.groupTitle.toLowerCase().contains(q))
          .toList();
    }
    if (widget.contentType == MediaContentType.movie && _selectedGroupKey != _kRecent && _selectedGroupKey != _kContinue) {
      activeList = _applyMovieSort(activeList);
    }

    final activeLabel = sidebarEntries
        .firstWhere((e) => e.key == _selectedGroupKey)
        .label;
    final isMovie = widget.contentType == MediaContentType.movie;

    return Focus(
      onKeyEvent: _handleScreenBack,
      child: Row(
        children: [
          Focus(
            focusNode: _sidebarScopeNode,
            skipTraversal: true,
            child: _buildCategoryGroupsSidebar(
              categoryTitle: categoryTitle,
              entries: sidebarEntries,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildRightHeader(
                  title: activeLabel,
                  countText: '${activeList.length} ${isMovie ? 'filme(s)' : 'canal(is)'}',
                  hint: 'Buscar em $activeLabel...',
                ),
                Expanded(
                  child: activeList.isEmpty
                      ? Center(
                          child: Text(
                            _selectedGroupKey == _kFavorites
                                ? 'Você ainda não marcou nenhum favorito nesta categoria.'
                                : _selectedGroupKey == _kRecent
                                    ? 'Nenhum conteúdo assistido recentemente nesta categoria.'
                                    : 'Nenhum item encontrado.',
                            style: const TextStyle(color: Colors.white54, fontSize: 15.5),
                          ),
                        )
                      : Focus(
                          focusNode: _gridPanelNode,
                          skipTraversal: true,
                          child: LayoutBuilder(
                          builder: (ctx, box) {
                            const padH = 64.0;
                            const spacing = 20.0;
                            final maxExtent = isMovie ? 168.0 : 240.0;
                            final usable = (box.maxWidth - padH).clamp(220.0, 4000.0);
                            final cols = ((usable + spacing) / (maxExtent + spacing)).ceil().clamp(1, 12);

                            return GridView.builder(
                              padding: const EdgeInsets.fromLTRB(28, 8, 36, 48),
                              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: cols,
                                mainAxisExtent: isMovie ? 236 : 184,
                                crossAxisSpacing: spacing,
                                mainAxisSpacing: spacing,
                              ),
                              itemCount: activeList.length,
                              itemBuilder: (_, idx) {
                                final it = activeList[idx];
                                return AppleTvFocusCard(
                                  focusNode: idx == 0 ? _firstGridItemFocusNode : null,
                                  item: it,
                                  width: isMovie ? 152 : 224,
                                  height: isMovie ? 220 : 128,
                                  isPortraitPoster: isMovie,
                                  watchProgressRatio: hist[it.id] != null ? (hist[it.id]!.isCompleted ? 1.0 : hist[it.id]!.ratio) : null,
                                  isFavorite: favSet.contains(it.id),
                                  onMoveLeft: idx % cols == 0 ? _focusActiveGroup : null,
                                  onMoveUp: idx < cols ? () => _searchFocusNode.requestFocus() : null,
                                  onSelect: () => widget.onSelectItem(it),
                                );
                              },
                            );
                          },
                        ),
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSeriesLayout({
    required AppState appState,
    required String categoryTitle,
    required Set<String> favSet,
    required Map<String, dynamic> hist,
    required String query,
  }) {
    final allSeries = appState.visibleSeries;
    final favSeries = allSeries.where((s) => favSet.contains(s.id)).toList();
    final recentlyAddedSeries = ([...allSeries]
          ..sort((a, b) => b.addedTimestamp.compareTo(a.addedTimestamp)))
        .take(150)
        .toList();
    final releaseSeriesList = allSeries
        .where((s) => _isReleasesGroup('${s.groupTitle} ${s.title} ${s.year ?? ''}'))
        .toList()
      ..sort((a, b) => b.addedTimestamp.compareTo(a.addedTimestamp));
    final continueSeries = allSeries
        .where((s) => appState.latestProgressForSeries(s)?.isResumable == true)
        .toList()
      ..sort((a, b) {
        final pa = appState.latestProgressForSeries(a)!.updatedAt;
        final pb = appState.latestProgressForSeries(b)!.updatedAt;
        return pb.compareTo(pa);
      });
    final recentSeries = allSeries
        .where((s) => appState.latestProgressForSeries(s) != null)
        .toList()
      ..sort((a, b) {
        final pa = appState.latestProgressForSeries(a)!.updatedAt;
        final pb = appState.latestProgressForSeries(b)!.updatedAt;
        return pb.compareTo(pa);
      });

    final orderedGroupNames = _orderPlaylistGroups(
      allSeries
          .map((s) => s.groupTitle)
          .where((group) => !_isOscar2025Group(group))
          .toList(),
    );

    final countsByGroup = <String, int>{};
    for (final s in allSeries) {
      countsByGroup[s.groupTitle] = (countsByGroup[s.groupTitle] ?? 0) + 1;
    }

    final sidebarEntries = <_CategoryGroupEntry>[
      _CategoryGroupEntry(
        key: _kFavorites,
        label: 'Favoritos',
        icon: Icons.favorite_rounded,
        count: favSeries.length,
      ),
      _CategoryGroupEntry(
        key: _kContinue,
        label: 'Continue Assistindo',
        icon: Icons.play_circle_outline_rounded,
        count: continueSeries.length,
      ),
      _CategoryGroupEntry(
        key: _kRecent,
        label: 'Histórico de Visualização',
        icon: Icons.history_rounded,
        count: recentSeries.length,
      ),
      _CategoryGroupEntry(
        key: _kRecentlyAdded,
        label: 'Adicionadas Recentemente',
        icon: Icons.new_releases_rounded,
        count: recentlyAddedSeries.length,
      ),
      _CategoryGroupEntry(
        key: _kReleases,
        label: 'Lançamentos',
        icon: Icons.auto_awesome_rounded,
        count: releaseSeriesList.length,
      ),
      _CategoryGroupEntry(
        key: _kAll,
        label: 'Todas as Séries',
        icon: Icons.tv_rounded,
        count: allSeries.length,
      ),
      for (final g in orderedGroupNames)
        _CategoryGroupEntry(
          key: g,
          label: g,
          icon: _isReleasesGroup(g) ? Icons.auto_awesome_rounded : Icons.folder_outlined,
          count: countsByGroup[g] ?? 0,
        ),
    ];

    if (!sidebarEntries.any((e) => e.key == _selectedGroupKey)) {
      _selectedGroupKey = _kAll;
    }

    List<SeriesShow> activeList;
    if (_selectedGroupKey == _kFavorites) {
      activeList = favSeries;
    } else if (_selectedGroupKey == _kContinue) {
      activeList = continueSeries;
    } else if (_selectedGroupKey == _kRecent) {
      activeList = recentSeries;
    } else if (_selectedGroupKey == _kRecentlyAdded) {
      activeList = recentlyAddedSeries;
    } else if (_selectedGroupKey == _kReleases) {
      activeList = releaseSeriesList;
    } else if (_selectedGroupKey == _kAll) {
      activeList = allSeries;
    } else {
      activeList = allSeries.where((s) => s.groupTitle == _selectedGroupKey).toList();
    }

    if (query.isNotEmpty) {
      activeList = activeList
          .where((s) =>
              s.title.toLowerCase().contains(query) ||
              s.groupTitle.toLowerCase().contains(query))
          .toList();
    }
    if (_selectedGroupKey != _kRecent && _selectedGroupKey != _kContinue) {
      activeList = _applySeriesSort(activeList);
    }

    final activeLabel = sidebarEntries
        .firstWhere((e) => e.key == _selectedGroupKey)
        .label;

    return Row(
      children: [
        Focus(
          focusNode: _sidebarScopeNode,
          skipTraversal: true,
          child: _buildCategoryGroupsSidebar(
            categoryTitle: categoryTitle,
            entries: sidebarEntries,
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildRightHeader(
                title: activeLabel,
                countText: '${activeList.length} série(s)',
                hint: 'Buscar em $activeLabel...',
              ),
              Expanded(
                child: activeList.isEmpty
                    ? const Center(
                        child: Text(
                          'Nenhuma série encontrada neste grupo.',
                          style: TextStyle(color: Colors.white54, fontSize: 15.5),
                        ),
                      )
                    : Focus(
                        focusNode: _gridPanelNode,
                        skipTraversal: true,
                        child: LayoutBuilder(
                        builder: (ctx, box) {
                          const padH = 64.0;
                          const spacing = 20.0;
                          final usable = (box.maxWidth - padH).clamp(220.0, 4000.0);
                          final cols = ((usable + spacing) / (168.0 + spacing)).ceil().clamp(1, 12);

                          return GridView.builder(
                            padding: const EdgeInsets.fromLTRB(28, 8, 36, 48),
                            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: cols,
                              mainAxisExtent: 236,
                              crossAxisSpacing: spacing,
                              mainAxisSpacing: spacing,
                            ),
                            itemCount: activeList.length,
                            itemBuilder: (_, idx) {
                              final show = activeList[idx];
                              final latestProg = appState.latestProgressForSeries(show);
                              return AppleTvFocusCard(
                                focusNode: idx == 0 ? _firstGridItemFocusNode : null,
                                item: IptvItem(
                                  id: show.id,
                                  title: show.title,
                                  streamUrl: '',
                                  groupTitle: latestProg != null
                                      ? (latestProg.isCompleted
                                          ? '✓ Assistido • ${latestProg.episodeTag}'
                                          : '${latestProg.episodeTag} • ${latestProg.formattedPosition}')
                                      : show.groupTitle,
                                  contentType: MediaContentType.series,
                                  logoUrl: show.posterUrl,
                                  backdropUrl: show.backdropUrl,
                                  qualityBadges: show.qualityBadges,
                                ),
                                width: 152,
                                height: 220,
                                isPortraitPoster: true,
                                watchProgressRatio: latestProg != null
                                    ? (latestProg.isCompleted ? 1.0 : latestProg.ratio)
                                    : null,
                                isFavorite: favSet.contains(show.id),
                                onMoveLeft: idx % cols == 0 ? _focusActiveGroup : null,
                                onMoveUp: idx < cols ? () => _searchFocusNode.requestFocus() : null,
                                onSelect: () => widget.onSelectSeries(show),
                              );
                            },
                          );
                        },
                      ),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCategoryGroupsSidebar({
    required String categoryTitle,
    required List<_CategoryGroupEntry> entries,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 18, 0, 18),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(26),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 36, sigmaY: 36),
          child: Container(
            width: 224,
            decoration: BoxDecoration(
              color: const Color(0xC81A1A1E),
              borderRadius: BorderRadius.circular(26),
              border: Border.all(color: const Color(0x26FFFFFF)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.5),
                  blurRadius: 28,
                  offset: const Offset(6, 10),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 14, 12, 8),
                  child: TvFocusable(
                    borderRadius: 14,
                    focusScale: 1.03,
                    onActivate: widget.onBackToMainMenu,
                    onMoveRight: _focusFirstGridItem,
                    builder: (_, isFocused) => Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: isFocused ? const Color(0xFFF5F5F7) : const Color(0x1EFFFFFF),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.arrow_back_ios_new_rounded,
                            size: 15,
                            color: isFocused ? const Color(0xFF111114) : Colors.white,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Menu • $categoryTitle',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: isFocused ? const Color(0xFF111114) : Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(18, 4, 18, 8),
                  child: Text(
                    'GRUPOS  (▶ entrar na grade)',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.7,
                      color: Color(0x80FFFFFF),
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 14),
                    itemCount: entries.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 3),
                    itemBuilder: (_, idx) {
                      final entry = entries[idx];
                      final isSelected = entry.key == _selectedGroupKey;
                      return TvFocusable(
                        focusNode: isSelected ? _activeGroupFocusNode : null,
                        autofocus: isSelected,
                        borderRadius: 13,
                        focusScale: 1.025,
                        onActivate: () => _selectGroupAndEnterGrid(entry.key),
                        onMoveRight: () => _selectGroupAndEnterGrid(entry.key),
                        builder: (_, isFocused) {
                          final active = isSelected || isFocused;
                          return AnimatedContainer(
                            duration: const Duration(milliseconds: 140),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: active ? const Color(0xFFF5F5F7) : Colors.transparent,
                              borderRadius: BorderRadius.circular(13),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  entry.icon,
                                  size: 18,
                                  color: active
                                      ? const Color(0xFF111114)
                                      : (entry.key == _kFavorites
                                          ? AppleTvColors.liveRed
                                          : const Color(0xC8FFFFFF)),
                                ),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: Text(
                                    entry.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                                      color: active
                                          ? const Color(0xFF111114)
                                          : const Color(0xEBFFFFFF),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '${entry.count}',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: active
                                        ? const Color(0x99111114)
                                        : const Color(0x66FFFFFF),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRightHeader({
    required String title,
    required String countText,
    required String hint,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 26, 36, 14),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.7,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0x1EFFFFFF),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    countText,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Colors.white70,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (widget.contentType != MediaContentType.live) ...[
            const SizedBox(width: 12),
            TvFocusable(
              borderRadius: 12,
              focusScale: 1.04,
              onActivate: _showSortDialog,
              onMoveDown: _focusFirstGridItem,
              builder: (_, focused) => Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: focused ? const Color(0xFFF5F5F7) : const Color(0x1EFFFFFF),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: focused ? Colors.white : const Color(0x26FFFFFF),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.swap_vert_rounded,
                      size: 18,
                      color: focused ? const Color(0xFF111114) : AppleTvColors.hdrCyan,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _sortMode.label,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: focused ? const Color(0xFF111114) : Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(width: 12),
          SizedBox(
            width: 280,
            child: Focus(
              onKeyEvent: (_, event) {
                if (event is! KeyDownEvent) return KeyEventResult.ignored;
                if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                  _focusFirstGridItem();
                  return KeyEventResult.handled;
                }
                if (event.logicalKey == LogicalKeyboardKey.arrowLeft &&
                    _searchCtrl.selection.baseOffset <= 0) {
                  _focusActiveGroup();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: TextField(
                focusNode: _searchFocusNode,
                controller: _searchCtrl,
                onChanged: (v) => setState(() => _searchText = v),
                style: const TextStyle(fontSize: 13.5, color: Colors.white),
                decoration: InputDecoration(
                  isDense: true,
                  filled: true,
                  fillColor: const Color(0x1EFFFFFF),
                  prefixIcon: const Icon(Icons.search_rounded, size: 19, color: Colors.white60),
                  suffixIcon: _searchText.isNotEmpty
                      ? IconButton(
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _searchText = '');
                          },
                          icon: const Icon(Icons.close_rounded, size: 17, color: Colors.white60),
                        )
                      : null,
                  hintText: hint,
                  hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: Color(0x26FFFFFF)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: Color(0x26FFFFFF)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: Colors.white, width: 2.5),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
