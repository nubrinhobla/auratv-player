import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/iptv_models.dart';
import '../../core/storage/playlist_repository.dart';
import '../../core/theme/apple_tv_theme.dart';
import '../widgets/apple_tv_focus_card.dart';
import '../../core/input/spatial_focus_helper.dart';
import '../../core/input/tv_device_layout.dart';
import '../widgets/tv_focusable.dart';

enum _CatalogSortMode {
  addedDesc('Adicionados recentemente'),
  addedAsc('Adicionados há mais tempo'),
  releaseDesc('Lançamentos mais recentes'),
  releaseAsc('Lançamentos mais antigos'),
  alphaAsc('Nome (A–Z)');

  final String label;
  const _CatalogSortMode(this.label);
}

int _yearIn(String? value) {
  final match = RegExp(r'\b(?:19|20)\d{2}\b').firstMatch(value ?? '');
  return int.tryParse(match?.group(0) ?? '') ?? 0;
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
  final MediaContentType contentType;
  final ValueChanged<IptvItem> onSelectItem;
  final ValueChanged<SeriesShow> onSelectSeries;
  final VoidCallback onBackToMainMenu;
  final String? initialGroupKey;
  final String? initialSearchQuery;

  const CategoryBrowserScreen({
    super.key,
    required this.contentType,
    required this.onSelectItem,
    required this.onSelectSeries,
    required this.onBackToMainMenu,
    this.initialGroupKey,
    this.initialSearchQuery,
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
  static const _kReleases = '__releases__';

  String _selectedGroupKey = _kAll;
  String _searchText = '';
  _CatalogSortMode _sortMode = _CatalogSortMode.addedDesc;
  bool _listLayout = false;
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
    _searchText = widget.initialSearchQuery?.trim() ?? '';
    _searchCtrl.text = _searchText;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _activeGroupFocusNode.requestFocus();
    });
  }

  @override
  void didUpdateWidget(covariant CategoryBrowserScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.contentType != widget.contentType ||
        oldWidget.initialGroupKey != widget.initialGroupKey ||
        oldWidget.initialSearchQuery != widget.initialSearchQuery) {
      _selectedGroupKey = widget.initialGroupKey ?? _kAll;
      _searchText = widget.initialSearchQuery?.trim() ?? '';
      _searchCtrl.text = _searchText;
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
      case _CatalogSortMode.releaseDesc:
        copy.sort((a, b) {
          final yearOrder = _yearIn(a.title).compareTo(_yearIn(b.title));
          return yearOrder != 0 ? -yearOrder : b.addedTimestamp.compareTo(a.addedTimestamp);
        });
      case _CatalogSortMode.releaseAsc:
        copy.sort((a, b) {
          final yearOrder = _yearIn(a.title).compareTo(_yearIn(b.title));
          return yearOrder != 0 ? yearOrder : a.addedTimestamp.compareTo(b.addedTimestamp);
        });
      case _CatalogSortMode.alphaAsc:
        copy.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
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
      case _CatalogSortMode.releaseDesc:
        copy.sort((a, b) {
          final yearOrder = _yearIn(a.year ?? a.title).compareTo(_yearIn(b.year ?? b.title));
          return yearOrder != 0 ? -yearOrder : b.addedTimestamp.compareTo(a.addedTimestamp);
        });
      case _CatalogSortMode.releaseAsc:
        copy.sort((a, b) {
          final yearOrder = _yearIn(a.year ?? a.title).compareTo(_yearIn(b.year ?? b.title));
          return yearOrder != 0 ? yearOrder : a.addedTimestamp.compareTo(b.addedTimestamp);
        });
      case _CatalogSortMode.alphaAsc:
        copy.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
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
                                ? const Color(0x339B6DFF)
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
                              color: focused ? AppleTvColors.accentPurple : AppleTvColors.hdrCyan,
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
    if (k == LogicalKeyboardKey.backspace &&
        FocusManager.instance.primaryFocus?.context?.widget is EditableText) {
      return KeyEventResult.ignored;
    }
    if (k == LogicalKeyboardKey.escape ||
        k == LogicalKeyboardKey.browserBack ||
        k == LogicalKeyboardKey.backspace ||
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
    final recentlyAddedItems = [...allItems]
      ..sort((a, b) => b.addedTimestamp.compareTo(a.addedTimestamp));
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
          key: _kRecentlyAdded,
          label: 'Adicionados Recentemente',
          icon: Icons.new_releases_rounded,
          count: recentlyAddedItems.length,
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
    } else if (_selectedGroupKey == _kRecentlyAdded) {
      activeList = recentlyAddedItems;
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
    if (widget.contentType == MediaContentType.movie &&
        _selectedGroupKey != _kRecent &&
        _selectedGroupKey != _kContinue &&
        _selectedGroupKey != _kRecentlyAdded) {
      activeList = _applyMovieSort(activeList);
    }

    final activeLabel = sidebarEntries
        .firstWhere((e) => e.key == _selectedGroupKey)
        .label;
    final displayLabel = _searchText.trim().isNotEmpty
        ? 'Resultados: ${_searchText.trim()}'
        : activeLabel;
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
                  title: displayLabel,
                  countText: '${activeList.length} ${isMovie ? 'filme(s)' : 'canal(is)'}',
                  hint: 'Buscar em $displayLabel...',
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

                            if (_listLayout) {
                              return ListView.separated(
                                padding: const EdgeInsets.fromLTRB(28, 8, 36, 48),
                                itemCount: activeList.length,
                                separatorBuilder: (_, __) => const SizedBox(height: 10),
                                itemBuilder: (_, idx) {
                                  final item = activeList[idx];
                                  final itemProgress = hist[item.id];
                                  return _buildCatalogListTile(
                                    title: item.title,
                                    subtitle: item.groupTitle,
                                    imageUrl: item.backdropUrl ?? item.logoUrl,
                                    progress: itemProgress == null
                                        ? null
                                        : itemProgress.isCompleted ? 1.0 : itemProgress.ratio,
                                    autofocus: idx == 0,
                                    onMoveLeft: _focusActiveGroup,
                                    onMoveUp: idx == 0 ? () => _searchFocusNode.requestFocus() : null,
                                    onSelect: () => widget.onSelectItem(item),
                                  );
                                },
                              );
                            }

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
    final displayLabel = _searchText.trim().isNotEmpty
        ? 'Resultados: ${_searchText.trim()}'
        : activeLabel;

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
                title: displayLabel,
                countText: '${activeList.length} série(s)',
                hint: 'Buscar em $displayLabel...',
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

                          if (_listLayout) {
                            return ListView.separated(
                              padding: const EdgeInsets.fromLTRB(28, 8, 36, 48),
                              itemCount: activeList.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 10),
                              itemBuilder: (_, idx) {
                                final show = activeList[idx];
                                final latestProg = appState.latestProgressForSeries(show);
                                return _buildCatalogListTile(
                                  title: show.title,
                                  subtitle: '${show.year == null || show.year!.isEmpty ? '' : '${show.year} • '}${show.groupTitle}',
                                  imageUrl: show.backdropUrl ?? show.posterUrl,
                                  progress: latestProg == null
                                      ? null
                                      : latestProg.isCompleted ? 1.0 : latestProg.ratio,
                                  autofocus: idx == 0,
                                  onMoveLeft: _focusActiveGroup,
                                  onMoveUp: idx == 0 ? () => _searchFocusNode.requestFocus() : null,
                                  onSelect: () => widget.onSelectSeries(show),
                                );
                              },
                            );
                          }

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
          filter: ImageFilter.blur(sigmaX: TvDeviceLayout.isAndroidTv ? 0 : 36, sigmaY: TvDeviceLayout.isAndroidTv ? 0 : 36),
          child: Container(
            width: TvDeviceLayout.fixedSidebar ? 178 : 224,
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
                          return AnimatedContainer(
                            duration: const Duration(milliseconds: 140),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: isFocused
                                  ? const Color(0xFFF5F5F7)
                                  : isSelected
                                      ? const Color(0x2AB58BFF)
                                      : Colors.transparent,
                              borderRadius: BorderRadius.circular(13),
                              border: isSelected && !isFocused
                                  ? Border.all(color: const Color(0x55B58BFF))
                                  : null,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  entry.icon,
                                  size: 18,
                                  color: isFocused
                                      ? const Color(0xFF111114)
                                      : (entry.key == _kFavorites
                                          ? AppleTvColors.liveRed
                                          : (isSelected
                                              ? const Color(0xFFCAA5FF)
                                              : const Color(0xC8FFFFFF))),
                                ),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: Text(
                                    entry.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: isFocused || isSelected
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: isFocused
                                          ? const Color(0xFF111114)
                                          : (isSelected
                                              ? const Color(0xFFCAA5FF)
                                              : const Color(0xEBFFFFFF)),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '${entry.count}',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: isFocused
                                        ? const Color(0x99111114)
                                        : (isSelected
                                            ? const Color(0x99CAA5FF)
                                            : const Color(0x66FFFFFF)),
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

  Widget _buildCatalogListTile({
    required String title,
    required String subtitle,
    required String? imageUrl,
    required VoidCallback onSelect,
    required VoidCallback? onMoveLeft,
    required VoidCallback? onMoveUp,
    required bool autofocus,
    double? progress,
  }) {
    return TvFocusable(
      autofocus: autofocus,
      borderRadius: 14,
      focusScale: 1.01,
      onActivate: onSelect,
      onMoveLeft: onMoveLeft,
      onMoveUp: onMoveUp,
      builder: (_, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 130),
        height: 96,
        padding: const EdgeInsets.all(9),
        decoration: BoxDecoration(
          color: focused ? const Color(0xFF28222F) : const Color(0xFF141416),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: focused ? Colors.white : const Color(0x25FFFFFF),
            width: focused ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: SizedBox(
                width: 124,
                height: 76,
                child: imageUrl != null && imageUrl.isNotEmpty
                    ? Image.network(
                        imageUrl,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const ColoredBox(
                          color: Color(0xFF24232A),
                          child: Icon(Icons.movie_outlined, color: Colors.white38),
                        ),
                      )
                    : const ColoredBox(
                        color: Color(0xFF24232A),
                        child: Icon(Icons.movie_outlined, color: Colors.white38),
                      ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 5),
                  Text(subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: Colors.white60)),
                  if (progress != null && progress > 0) ...[
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(
                        value: progress.clamp(0.0, 1.0).toDouble(),
                        minHeight: 3,
                        backgroundColor: Colors.white12,
                        valueColor: const AlwaysStoppedAnimation(AppleTvColors.atmosPurple),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            Icon(Icons.chevron_right_rounded,
                color: focused ? Colors.white : Colors.white38, size: 22),
          ],
        ),
      ),
    );
  }

  Widget _buildLayoutButton({required bool listMode}) {
    final selected = _listLayout == listMode;
    return TvFocusable(
      borderRadius: 10,
      focusScale: 1.06,
      onActivate: () => setState(() => _listLayout = listMode),
      builder: (_, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 130),
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: focused || selected
              ? const Color(0xFF30233F)
              : const Color(0x1EFFFFFF),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: focused ? Colors.white : (selected ? AppleTvColors.atmosPurple : const Color(0x26FFFFFF)),
            width: selected || focused ? 1.5 : 1,
          ),
        ),
        child: Icon(
          listMode ? Icons.view_list_rounded : Icons.grid_view_rounded,
          size: 18,
          color: focused || selected ? AppleTvColors.atmosPurple : Colors.white70,
        ),
      ),
    );
  }

  Widget _buildRightHeader({
    required String title,
    required String countText,
    required String hint,
  }) {
    final titleArea = Expanded(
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
          );
    final actions = <Widget>[
      if (widget.contentType != MediaContentType.live) ...[
            _buildLayoutButton(listMode: false),
            const SizedBox(width: 6),
            _buildLayoutButton(listMode: true),
            const SizedBox(width: 10),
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
    ];
    Widget searchBox(double width) => SizedBox(
            width: width,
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
          );
    return Padding(
      padding: TvDeviceLayout.fixedSidebar
          ? const EdgeInsets.fromLTRB(12, 12, 12, 8)
          : const EdgeInsets.fromLTRB(28, 26, 36, 14),
      child: LayoutBuilder(builder: (context, box) {
        if (TvDeviceLayout.fixedSidebar && box.maxWidth < 740) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [titleArea]),
              const SizedBox(height: 6),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ...actions,
                  searchBox((box.maxWidth * 0.5).clamp(110.0, 220.0).toDouble()),
                ],
              ),
            ],
          );
        }
        return Row(children: [
          titleArea,
          ...actions,
          const SizedBox(width: 12),
          searchBox(280),
        ]);
      }),
    );
  }
}
