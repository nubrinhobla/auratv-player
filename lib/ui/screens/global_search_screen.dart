import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../core/iptv/epg_service.dart';
import '../../core/models/iptv_models.dart';
import '../../core/storage/playlist_repository.dart';
import '../../core/theme/apple_tv_theme.dart';
import '../widgets/apple_tv_focus_card.dart';

class GlobalSearchScreen extends ConsumerStatefulWidget {
  final ValueChanged<IptvItem> onPlayItem;
  final ValueChanged<SeriesShow> onOpenSeries;

  const GlobalSearchScreen({
    super.key,
    required this.onPlayItem,
    required this.onOpenSeries,
  });

  @override
  ConsumerState<GlobalSearchScreen> createState() => _GlobalSearchScreenState();
}

class _GlobalSearchScreenState extends ConsumerState<GlobalSearchScreen> {
  final TextEditingController _queryCtrl = TextEditingController();
  String _query = '';
  String _scope = 'Tudo';
  final DateFormat _timeFmt = DateFormat('HH:mm');

  @override
  void dispose() {
    _queryCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appState = ref.watch(appStateProvider);
    final q = _query.trim().toLowerCase();

    final items = appState.visibleItems;
    final series = appState.visibleSeries;

    final liveMatches = items.where((i) {
      if (i.contentType != MediaContentType.live) return false;
      if (q.isEmpty) return true;
      return i.title.toLowerCase().contains(q) || i.groupTitle.toLowerCase().contains(q);
    }).toList();

    final movieMatches = items.where((i) {
      if (i.contentType != MediaContentType.movie) return false;
      if (q.isEmpty) return true;
      return i.title.toLowerCase().contains(q) || i.groupTitle.toLowerCase().contains(q);
    }).toList();

    final seriesMatches = series.where((s) {
      if (q.isEmpty) return true;
      return s.title.toLowerCase().contains(q) || s.groupTitle.toLowerCase().contains(q);
    }).toList();

    // Busca também na programação EPG
    final epgMatches = <(IptvItem, EpgProgram)>[];
    if (q.isNotEmpty) {
      final now = DateTime.now();
      for (final ch in items.where((i) => i.contentType == MediaContentType.live)) {
        final progs = EpgService.programsForChannel(ch, appState.epgByChannel);
        for (final p in progs) {
          if (p.end.isAfter(now) &&
              (p.title.toLowerCase().contains(q) ||
                  (p.description?.toLowerCase().contains(q) ?? false))) {
            epgMatches.add((ch, p));
            if (epgMatches.length >= 20) break;
          }
        }
      }
    }

    return Scaffold(
      backgroundColor: AppleTvColors.obsidian,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(44, 24, 44, 16),
              child: Row(
                children: [
                  IconButton.filledTonal(
                    onPressed: () => Navigator.of(context).pop(),
                    style: IconButton.styleFrom(
                      backgroundColor: AppleTvColors.glassFill,
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  const SizedBox(width: 18),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                        child: TextField(
                          controller: _queryCtrl,
                          autofocus: true,
                          onChanged: (v) => setState(() => _query = v),
                          style: const TextStyle(fontSize: 18, color: Colors.white),
                          decoration: InputDecoration(
                            filled: true,
                            fillColor: AppleTvColors.glassFill,
                            prefixIcon: const Icon(Icons.search_rounded, color: Colors.white70),
                            suffixIcon: _query.isNotEmpty
                                ? IconButton(
                                    onPressed: () {
                                      _queryCtrl.clear();
                                      setState(() => _query = '');
                                    },
                                    icon: const Icon(Icons.close_rounded, color: Colors.white70),
                                  )
                                : null,
                            hintText: 'Buscar canais, filmes, séries ou programas no EPG...',
                            hintStyle: const TextStyle(color: AppleTvColors.textMuted),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(18),
                              borderSide: const BorderSide(color: AppleTvColors.glassBorder),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 44),
              child: Row(
                children: [
                  for (final s in const ['Tudo', 'Canais', 'Filmes', 'Séries', 'EPG'])
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: ChoiceChip(
                        label: Text(s),
                        selected: _scope == s,
                        onSelected: (_) => setState(() => _scope = s),
                        selectedColor: AppleTvColors.textPrimary,
                        backgroundColor: AppleTvColors.elevatedCard,
                        labelStyle: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: _scope == s
                              ? AppleTvColors.obsidian
                              : AppleTvColors.textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(44, 8, 44, 48),
                children: [
                  if ((_scope == 'Tudo' || _scope == 'Canais') && liveMatches.isNotEmpty) ...[
                    _SectionTitle('Canais ao Vivo (${liveMatches.length})'),
                    _HorizontalItemShelf(items: liveMatches, onSelect: widget.onPlayItem),
                  ],
                  if ((_scope == 'Tudo' || _scope == 'Filmes') && movieMatches.isNotEmpty) ...[
                    _SectionTitle('Filmes (${movieMatches.length})'),
                    _HorizontalItemShelf(items: movieMatches, onSelect: widget.onPlayItem),
                  ],
                  if ((_scope == 'Tudo' || _scope == 'Séries') && seriesMatches.isNotEmpty) ...[
                    _SectionTitle('Séries (${seriesMatches.length})'),
                    SizedBox(
                      height: 184,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: seriesMatches.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 20),
                        itemBuilder: (_, i) {
                          final show = seriesMatches[i];
                          return AppleTvFocusCard(
                            item: IptvItem(
                              id: show.id,
                              title: show.title,
                              streamUrl: '',
                              groupTitle: show.groupTitle,
                              contentType: MediaContentType.series,
                              logoUrl: show.posterUrl,
                              qualityBadges: show.qualityBadges,
                            ),
                            onSelect: () => widget.onOpenSeries(show),
                          );
                        },
                      ),
                    ),
                  ],
                  if ((_scope == 'Tudo' || _scope == 'EPG') && epgMatches.isNotEmpty) ...[
                    _SectionTitle('Programação EPG (${epgMatches.length})'),
                    for (final pair in epgMatches)
                      Card(
                        color: AppleTvColors.elevatedCard,
                        margin: const EdgeInsets.only(bottom: 10),
                        child: ListTile(
                          title: Text(pair.$2.title),
                          subtitle: Text(
                            '${pair.$1.title} • ${_timeFmt.format(pair.$2.start)} – ${_timeFmt.format(pair.$2.end)}',
                          ),
                          trailing: FilledButton(
                            onPressed: () => widget.onPlayItem(pair.$1),
                            child: const Text('Assistir'),
                          ),
                        ),
                      ),
                  ],
                  if (liveMatches.isEmpty &&
                      movieMatches.isEmpty &&
                      seriesMatches.isEmpty &&
                      epgMatches.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 80),
                      child: Center(
                        child: Text(
                          'Nenhum resultado encontrado para esta busca.',
                          style: TextStyle(color: AppleTvColors.textMuted, fontSize: 16),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String text;
  const _SectionTitle(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 12),
      child: Text(text, style: Theme.of(context).textTheme.headlineMedium),
    );
  }
}

class _HorizontalItemShelf extends StatelessWidget {
  final List<IptvItem> items;
  final ValueChanged<IptvItem> onSelect;

  const _HorizontalItemShelf({required this.items, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 184,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(width: 20),
        itemBuilder: (_, idx) => AppleTvFocusCard(
          item: items[idx],
          onSelect: () => onSelect(items[idx]),
        ),
      ),
    );
  }
}
