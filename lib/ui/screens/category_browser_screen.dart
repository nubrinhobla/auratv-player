import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/iptv_models.dart';
import '../../core/storage/playlist_repository.dart';
import '../../core/theme/apple_tv_theme.dart';
import '../widgets/apple_tv_focus_card.dart';
import '../widgets/tv_focusable.dart';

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

/// Tela exclusiva de categoria (TV ao Vivo, Filmes ou Séries) com barra lateral esquerda
/// em vidro fosco idêntica à aba principal, contendo os grupos ordenados:
/// 1. Favoritos -> 2. Assistidos Recentemente -> 3. Lançamentos -> 4. Ordem exata da lista IPTV.
class CategoryBrowserScreen extends ConsumerStatefulWidget {
  final MediaContentType contentType;
  final ValueChanged<IptvItem> onSelectItem;
  final ValueChanged<SeriesShow> onSelectSeries;
  final VoidCallback onBackToMainMenu;

  const CategoryBrowserScreen({
    super.key,
    required this.contentType,
    required this.onSelectItem,
    required this.onSelectSeries,
    required this.onBackToMainMenu,
  });

  @override
  ConsumerState<CategoryBrowserScreen> createState() => _CategoryBrowserScreenState();
}

class _CategoryBrowserScreenState extends ConsumerState<CategoryBrowserScreen> {
  static const _kFavorites = '__favorites__';
  static const _kRecent = '__recent__';
  static const _kAll = '__all__';

  String _selectedGroupKey = _kAll;
  String _searchText = '';
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void didUpdateWidget(covariant CategoryBrowserScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.contentType != widget.contentType) {
      _selectedGroupKey = _kAll;
      _searchText = '';
      _searchCtrl.clear();
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  bool _isReleasesGroup(String name) {
    final l = name.toLowerCase();
    return l.contains('lançamento') ||
        l.contains('lancamento') ||
        l.contains('novidade') ||
        l.contains('releases') ||
        l.contains('2026') ||
        l.contains('2025');
  }

  /// Preserva a ordem exata da lista IPTV, apenas elevando grupos de "Lançamentos"
  /// para logo abaixo de Favoritos e Assistidos Recentemente.
  List<String> _orderPlaylistGroups(List<String> rawOrder) {
    final seen = <String>{};
    final unique = <String>[];
    for (final g in rawOrder) {
      if (seen.add(g)) unique.add(g);
    }
    if (widget.contentType == MediaContentType.live) {
      // Na TV ao Vivo, segue rigorosamente a ordem original da lista IPTV
      return unique;
    }
    final releases = unique.where(_isReleasesGroup).toList();
    final others = unique.where((g) => !_isReleasesGroup(g)).toList();
    return [...releases, ...others];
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
      return _buildSeriesLayout(
        appState: appState,
        categoryTitle: categoryTitle,
        favSet: favSet,
        hist: hist,
        query: q,
      );
    }

    // Canais ao Vivo ou Filmes (na ordem exata da lista IPTV!)
    final allItems = appState.visibleItems
        .where((i) => i.contentType == widget.contentType)
        .toList();

    final favItems = allItems.where((i) => favSet.contains(i.id)).toList();
    final recentItems = allItems.where((i) => hist.containsKey(i.id)).toList()
      ..sort((a, b) => hist[b.id]!.updatedAt.compareTo(hist[a.id]!.updatedAt));

    final orderedGroupNames = _orderPlaylistGroups(
      allItems.map((i) => i.groupTitle).toList(),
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
      _CategoryGroupEntry(
        key: _kRecent,
        label: 'Assistidos Recentemente',
        icon: Icons.history_rounded,
        count: recentItems.length,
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
    } else if (_selectedGroupKey == _kRecent) {
      activeList = recentItems;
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

    final activeLabel = sidebarEntries
        .firstWhere((e) => e.key == _selectedGroupKey)
        .label;
    final isMovie = widget.contentType == MediaContentType.movie;

    return Row(
      children: [
        FocusTraversalGroup(
          child: _buildCategoryGroupsSidebar(
            categoryTitle: categoryTitle,
            entries: sidebarEntries,
          ),
        ),
        Expanded(
          child: FocusTraversalGroup(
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
                      : GridView.builder(
                          padding: const EdgeInsets.fromLTRB(28, 8, 36, 48),
                          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: isMovie ? 225 : 300,
                            mainAxisExtent: isMovie ? 315 : 220,
                            crossAxisSpacing: 20,
                            mainAxisSpacing: 20,
                          ),
                          itemCount: activeList.length,
                          itemBuilder: (_, idx) {
                            final it = activeList[idx];
                            return AppleTvFocusCard(
                              item: it,
                              width: isMovie ? 205 : 284,
                              height: isMovie ? 295 : 160,
                              isPortraitPoster: isMovie,
                              watchProgressRatio: hist[it.id]?.ratio,
                              isFavorite: favSet.contains(it.id),
                              onSelect: () => widget.onSelectItem(it),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ],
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
    final recentSeries = allSeries.where((s) {
      if (hist.containsKey(s.id)) return true;
      return s.seasons.any((se) => se.episodes.any((ep) => hist.containsKey(ep.id)));
    }).toList();

    final orderedGroupNames = _orderPlaylistGroups(
      allSeries.map((s) => s.groupTitle).toList(),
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
        key: _kRecent,
        label: 'Assistidos Recentemente',
        icon: Icons.history_rounded,
        count: recentSeries.length,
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
    } else if (_selectedGroupKey == _kRecent) {
      activeList = recentSeries;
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

    final activeLabel = sidebarEntries
        .firstWhere((e) => e.key == _selectedGroupKey)
        .label;

    return Row(
      children: [
        FocusTraversalGroup(
          child: _buildCategoryGroupsSidebar(
            categoryTitle: categoryTitle,
            entries: sidebarEntries,
          ),
        ),
        Expanded(
          child: FocusTraversalGroup(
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
                      : GridView.builder(
                          padding: const EdgeInsets.fromLTRB(28, 8, 36, 48),
                          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 225,
                            mainAxisExtent: 315,
                            crossAxisSpacing: 20,
                            mainAxisSpacing: 20,
                          ),
                          itemCount: activeList.length,
                          itemBuilder: (_, idx) {
                            final show = activeList[idx];
                            return AppleTvFocusCard(
                              item: IptvItem(
                                id: show.id,
                                title: show.title,
                                streamUrl: '',
                                groupTitle: show.groupTitle,
                                contentType: MediaContentType.series,
                                logoUrl: show.posterUrl,
                                backdropUrl: show.backdropUrl,
                                qualityBadges: show.qualityBadges,
                              ),
                              width: 205,
                              height: 295,
                              isPortraitPoster: true,
                              isFavorite: favSet.contains(show.id),
                              onSelect: () => widget.onSelectSeries(show),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Barra lateral flutuante em vidro fosco idêntica à aba principal do Apple TV+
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
            width: 274,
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
                // Botão Voltar ao Menu Principal + Título da Categoria
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 14, 12, 8),
                  child: TvFocusable(
                    borderRadius: 14,
                    focusScale: 1.03,
                    onActivate: widget.onBackToMainMenu,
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
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Menu • $categoryTitle',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14.5,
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
                  padding: EdgeInsets.fromLTRB(18, 8, 18, 6),
                  child: Text(
                    'GRUPOS',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.9,
                      color: Color(0x80FFFFFF),
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(10, 2, 10, 14),
                    itemCount: entries.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 3),
                    itemBuilder: (_, idx) {
                      final entry = entries[idx];
                      final selected = entry.key == _selectedGroupKey;
                      return TvFocusable(
                        autofocus: idx == 2, // Foco inicial limpo em "Todos"
                        borderRadius: 13,
                        focusScale: 1.03,
                        onActivate: () => setState(() => _selectedGroupKey = entry.key),
                        builder: (_, isFocused) {
                          final highlight = selected || isFocused;
                          return AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: highlight
                                  ? const Color(0xFFF5F5F7)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(13),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  entry.icon,
                                  size: 18,
                                  color: highlight
                                      ? const Color(0xFF111114)
                                      : (entry.key == _kFavorites
                                          ? AppleTvColors.liveRed
                                          : const Color(0xCCFFFFFF)),
                                ),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: Text(
                                    entry.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: highlight ? FontWeight.w700 : FontWeight.w500,
                                      color: highlight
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
                                    color: highlight
                                        ? const Color(0x99111114)
                                        : const Color(0x73FFFFFF),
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
      padding: const EdgeInsets.fromLTRB(28, 26, 36, 12),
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
                      fontSize: 30,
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
                    color: Colors.white12,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    countText,
                    style: const TextStyle(fontSize: 12.5, color: Colors.white70),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 280,
            child: TextField(
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _searchText = v),
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: const Color(0xFF1C1C1E),
                prefixIcon: const Icon(Icons.search_rounded, size: 19),
                hintText: hint,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: Colors.white12),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
