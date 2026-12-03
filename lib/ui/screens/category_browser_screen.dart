import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/iptv_models.dart';
import '../../core/storage/playlist_repository.dart';
import '../widgets/apple_tv_focus_card.dart';

/// Tela dedicada exclusiva da categoria selecionada na barra lateral
/// (TV ao Vivo, Filmes ou Séries), exibindo apenas grupos e conteúdos daquela categoria.
class CategoryBrowserScreen extends ConsumerStatefulWidget {
  final MediaContentType contentType;
  final ValueChanged<IptvItem> onSelectItem;
  final ValueChanged<SeriesShow> onSelectSeries;

  const CategoryBrowserScreen({
    super.key,
    required this.contentType,
    required this.onSelectItem,
    required this.onSelectSeries,
  });

  @override
  ConsumerState<CategoryBrowserScreen> createState() => _CategoryBrowserScreenState();
}

class _CategoryBrowserScreenState extends ConsumerState<CategoryBrowserScreen> {
  String _selectedGroup = 'Todos';
  String _searchText = '';
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void didUpdateWidget(covariant CategoryBrowserScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.contentType != widget.contentType) {
      _selectedGroup = 'Todos';
      _searchText = '';
      _searchCtrl.clear();
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appState = ref.watch(appStateProvider);
    final q = _searchText.trim().toLowerCase();

    final title = switch (widget.contentType) {
      MediaContentType.live => 'TV ao Vivo',
      MediaContentType.movie => 'Filmes',
      MediaContentType.series => 'Séries',
    };

    if (widget.contentType == MediaContentType.series) {
      final allSeries = appState.visibleSeries;
      final groups = <String>{'Todos', ...allSeries.map((s) => s.groupTitle)}.toList();
      if (!groups.contains(_selectedGroup)) _selectedGroup = 'Todos';

      final visible = allSeries.where((s) {
        final matchGroup = _selectedGroup == 'Todos' || s.groupTitle == _selectedGroup;
        final matchQuery = q.isEmpty ||
            s.title.toLowerCase().contains(q) ||
            s.groupTitle.toLowerCase().contains(q);
        return matchGroup && matchQuery;
      }).toList();

      return _buildShell(
        title: title,
        countLabel: '${visible.length} série(s)',
        groups: groups,
        child: visible.isEmpty
            ? const Center(
                child: Text(
                  'Nenhuma série encontrada nesta categoria.',
                  style: TextStyle(color: Colors.white54, fontSize: 16),
                ),
              )
            : GridView.builder(
                padding: const EdgeInsets.fromLTRB(32, 12, 36, 48),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 230,
                  mainAxisExtent: 315,
                  crossAxisSpacing: 20,
                  mainAxisSpacing: 20,
                ),
                itemCount: visible.length,
                itemBuilder: (_, idx) {
                  final show = visible[idx];
                  return AppleTvFocusCard(
                    item: IptvItem(
                      id: show.id,
                      title: show.title,
                      streamUrl: '',
                      groupTitle: '${show.seasons.length} temp. • ${show.groupTitle}',
                      contentType: MediaContentType.series,
                      logoUrl: show.posterUrl,
                      backdropUrl: show.backdropUrl,
                      qualityBadges: show.qualityBadges,
                    ),
                    width: 210,
                    height: 295,
                    isPortraitPoster: true,
                    onSelect: () => widget.onSelectSeries(show),
                  );
                },
              ),
      );
    }

    final allItems = appState.visibleItems
        .where((i) => i.contentType == widget.contentType)
        .toList();
    final groups = <String>{'Todos', ...allItems.map((i) => i.groupTitle)}.toList();
    if (!groups.contains(_selectedGroup)) _selectedGroup = 'Todos';

    final visible = allItems.where((i) {
      final matchGroup = _selectedGroup == 'Todos' || i.groupTitle == _selectedGroup;
      final matchQuery = q.isEmpty ||
          i.title.toLowerCase().contains(q) ||
          i.groupTitle.toLowerCase().contains(q);
      return matchGroup && matchQuery;
    }).toList();

    final isMovie = widget.contentType == MediaContentType.movie;

    return _buildShell(
      title: title,
      countLabel: '${visible.length} ${isMovie ? 'filme(s)' : 'canal(is)'}',
      groups: groups,
      child: visible.isEmpty
          ? Center(
              child: Text(
                'Nenhum item encontrado em $title.',
                style: const TextStyle(color: Colors.white54, fontSize: 16),
              ),
            )
          : GridView.builder(
              padding: const EdgeInsets.fromLTRB(32, 12, 36, 48),
              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: isMovie ? 225 : 300,
                mainAxisExtent: isMovie ? 315 : 220,
                crossAxisSpacing: 20,
                mainAxisSpacing: 20,
              ),
              itemCount: visible.length,
              itemBuilder: (_, idx) {
                final it = visible[idx];
                return AppleTvFocusCard(
                  item: it,
                  width: isMovie ? 205 : 284,
                  height: isMovie ? 295 : 160,
                  isPortraitPoster: isMovie,
                  watchProgressRatio: appState.activeUser.watchHistory[it.id]?.ratio,
                  isFavorite: appState.activeUser.favoriteIds.contains(it.id),
                  onSelect: () => widget.onSelectItem(it),
                );
              },
            ),
    );
  }

  Widget _buildShell({
    required String title,
    required String countLabel,
    required List<String> groups,
    required Widget child,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 28, 36, 14),
          child: Row(
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 34,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.9,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 14),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white12,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  countLabel,
                  style: const TextStyle(fontSize: 12.5, color: Colors.white70),
                ),
              ),
              const Spacer(),
              SizedBox(
                width: 300,
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _searchText = v),
                  decoration: InputDecoration(
                    isDense: true,
                    filled: true,
                    fillColor: const Color(0xFF1C1C1E),
                    prefixIcon: const Icon(Icons.search_rounded, size: 19),
                    hintText: 'Filtrar em $title...',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Colors.white12),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        // Barra horizontal de subcategorias (grupos) desta categoria
        SizedBox(
          height: 44,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 32),
            itemCount: groups.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, idx) {
              final g = groups[idx];
              final selected = g == _selectedGroup;
              return ChoiceChip(
                label: Text(g),
                selected: selected,
                onSelected: (_) => setState(() => _selectedGroup = g),
                selectedColor: const Color(0xFFF5F5F7),
                backgroundColor: const Color(0xFF1C1C1E),
                labelStyle: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: selected ? const Color(0xFF111114) : Colors.white70,
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        Expanded(child: child),
      ],
    );
  }
}
