import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../core/iptv/epg_service.dart';
import '../../core/models/iptv_models.dart';
import '../../core/storage/playlist_repository.dart';
import '../../core/theme/apple_tv_theme.dart';
import '../widgets/apple_tv_focus_card.dart';
import '../widgets/tv_focusable.dart';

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

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).pop(),
        const SingleActivator(LogicalKeyboardKey.goBack): () => Navigator.of(context).pop(),
        const SingleActivator(LogicalKeyboardKey.browserBack): () => Navigator.of(context).pop(),
        const SingleActivator(LogicalKeyboardKey.gameButtonB): () => Navigator.of(context).pop(),
      },
      child: Scaffold(
        backgroundColor: AppleTvColors.obsidian,
        body: SafeArea(
          child: Column(
            children: [
              FocusTraversalGroup(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(44, 24, 44, 16),
                  child: Row(
                    children: [
                      TvFocusable(
                        borderRadius: 12,
                        focusScale: 1.05,
                        onActivate: () => Navigator.of(context).pop(),
                        builder: (_, focused) => Container(
                          padding: const EdgeInsets.all(11),
                          decoration: BoxDecoration(
                            color: focused ? const Color(0xFFF5F5F7) : AppleTvColors.glassFill,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            Icons.arrow_back_rounded,
                            color: focused ? const Color(0xFF111114) : Colors.white,
                          ),
                        ),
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
              ),
              FocusTraversalGroup(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 44),
                  child: Row(
                    children: [
                      for (final s in const ['Tudo', 'Canais', 'Filmes', 'Séries', 'EPG'])
                        Padding(
                          padding: const EdgeInsets.only(right: 10),
                          child: TvFocusable(
                            borderRadius: 12,
                            focusScale: 1.05,
                            onActivate: () => setState(() => _scope = s),
                            builder: (_, focused) {
                              final active = _scope == s || focused;
                              return AnimatedContainer(
                                duration: const Duration(milliseconds: 140),
                                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                                decoration: BoxDecoration(
                                  color: active
                                      ? AppleTvColors.textPrimary
                                      : AppleTvColors.elevatedCard,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  s,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: active
                                        ? AppleTvColors.obsidian
                                        : AppleTvColors.textSecondary,
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: FocusTraversalGroup(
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
                                onSelect: () {
                                  Navigator.of(context).pop();
                                  widget.onOpenSeries(show);
                                },
                              );
                            },
                          ),
                        ),
                      ],
                      if ((_scope == 'Tudo' || _scope == 'EPG') && epgMatches.isNotEmpty) ...[
                        _SectionTitle('Programação EPG (${epgMatches.length})'),
                        for (final pair in epgMatches)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: TvFocusable(
                              borderRadius: 14,
                              focusScale: 1.02,
                              onActivate: () => widget.onPlayItem(pair.$1),
                              builder: (_, focused) => Container(
                                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                                decoration: BoxDecoration(
                                  color: focused
                                      ? const Color(0xFFF5F5F7)
                                      : AppleTvColors.elevatedCard,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            pair.$2.title,
                                            style: TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w700,
                                              color: focused
                                                  ? const Color(0xFF111114)
                                                  : Colors.white,
                                            ),
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            '${pair.$1.title} • ${_timeFmt.format(pair.$2.start)} – ${_timeFmt.format(pair.$2.end)}',
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              color: focused
                                                  ? const Color(0x99111114)
                                                  : Colors.white60,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Icon(
                                      Icons.play_arrow_rounded,
                                      color: focused
                                          ? const Color(0xFF111114)
                                          : AppleTvColors.hdrCyan,
                                    ),
                                  ],
                                ),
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
              ),
            ],
          ),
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
