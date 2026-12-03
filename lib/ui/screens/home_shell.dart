import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/iptv_models.dart';
import '../../core/storage/playlist_repository.dart';
import '../../core/theme/apple_tv_theme.dart';
import '../widgets/apple_tv_focus_card.dart';
import '../widgets/glass_pill_nav.dart';
import '../widgets/storage_backup_panel.dart';
import 'cinema_player_screen.dart';
import 'dvr_library_screen.dart';
import 'epg_timeline_screen.dart';
import 'multiview_screen.dart';
import 'global_search_screen.dart';
import 'profile_switcher_screen.dart';
import 'series_detail_screen.dart';

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  int _tabIndex = 0;
  static const _tabs = ['Início', 'TV ao Vivo', 'Filmes', 'Séries', 'Guia EPG', 'DVR', 'Ajustes'];

  void _openPlayer(IptvItem item) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => CinemaPlayerScreen(item: item)),
    );
  }

  void _openSearch() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => GlobalSearchScreen(
          onPlayItem: _openPlayer,
          onOpenSeries: _openSeries,
        ),
      ),
    );
  }

  void _openProfiles() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const ProfileSwitcherScreen()),
    );
  }

  void _openSeries(SeriesShow show) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => SeriesDetailScreen(show: show)),
    );
  }

  void _showAddSourceDialog() {
    final nameCtrl = TextEditingController(text: 'Minha Lista IPTV');
    final urlCtrl = TextEditingController();
    final epgCtrl = TextEditingController();
    final userCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final macCtrl = TextEditingController(text: '00:1A:79:00:00:01');
    String mode = 'm3u'; // m3u, xtream, stalker

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: AppleTvColors.cinemaSurface,
          title: const Text('Adicionar Fonte IPTV'),
          content: SizedBox(
            width: 500,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'm3u', label: Text('M3U / M3U8')),
                    ButtonSegment(value: 'xtream', label: Text('Xtream')),
                    ButtonSegment(value: 'stalker', label: Text('Stalker / MAC')),
                  ],
                  selected: {mode},
                  onSelectionChanged: (v) => setLocal(() => mode = v.first),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Nome da Fonte'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: urlCtrl,
                  decoration: InputDecoration(
                    labelText: switch (mode) {
                      'xtream' => 'URL do Servidor (ex: http://servidor.com:8080)',
                      'stalker' => 'URL do Portal Stalker (ex: http://portal.com/c/)',
                      _ => 'URL da Lista M3U8',
                    },
                  ),
                ),
                if (mode == 'm3u') ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: epgCtrl,
                    decoration: const InputDecoration(
                      labelText: 'URL XMLTV EPG (opcional, .xml ou .xml.gz)',
                    ),
                  ),
                ],
                if (mode == 'xtream') ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: userCtrl,
                    decoration: const InputDecoration(labelText: 'Usuário'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: passCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: 'Senha'),
                  ),
                ],
                if (mode == 'stalker') ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: macCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Endereço MAC (ex: 00:1A:79:XX:XX:XX)',
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.pop(ctx);
                final notifier = ref.read(appStateProvider.notifier);
                if (mode == 'xtream') {
                  notifier.addXtreamProfile(
                    name: nameCtrl.text.trim(),
                    serverUrl: urlCtrl.text.trim(),
                    username: userCtrl.text.trim(),
                    password: passCtrl.text.trim(),
                  );
                } else if (mode == 'stalker') {
                  notifier.addStalkerPortal(
                    name: nameCtrl.text.trim(),
                    portalUrl: urlCtrl.text.trim(),
                    macAddress: macCtrl.text.trim(),
                  );
                } else {
                  notifier.addM3uPlaylist(
                    nameCtrl.text.trim(),
                    urlCtrl.text.trim(),
                    epgUrl: epgCtrl.text.trim(),
                  );
                }
              },
              child: const Text('Importar'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final appState = ref.watch(appStateProvider);

    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: switch (_tabIndex) {
              3 => _buildSeriesCatalogView(appState),
              4 => EpgTimelineScreen(onPlayChannel: _openPlayer),
              5 => DvrLibraryScreen(onPlayRecording: _openPlayer),
              6 => _buildSettingsView(appState),
              _ => _buildCatalogView(appState),
            },
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: GlassPillNav(
              tabs: _tabs,
              selectedIndex: _tabIndex,
              onSelected: (i) => setState(() => _tabIndex = i),
              onAddSource: _showAddSourceDialog,
              onOpenSearch: _openSearch,
              onOpenProfiles: _openProfiles,
              activeUser: appState.activeUser,
            ),
          ),
          if (appState.isLoading)
            Positioned(
              bottom: 24,
              right: 32,
              child: Card(
                color: AppleTvColors.elevatedCard,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 12),
                      Text(appState.statusMessage ?? 'Sincronizando IPTV...'),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSeriesCatalogView(AppState appState) {
    final byGroup = <String, List<SeriesShow>>{};
    for (final s in appState.visibleSeries) {
      byGroup.putIfAbsent(s.groupTitle, () => []).add(s);
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(44, 112, 44, 64),
      children: [
        Text('Séries', style: Theme.of(context).textTheme.displayMedium),
        const SizedBox(height: 8),
        const Text(
          'Selecione uma série para escolher temporadas e episódios em 4K HDR.',
          style: TextStyle(color: AppleTvColors.textSecondary),
        ),
        const SizedBox(height: 24),
        for (final entry in byGroup.entries) ...[
          Padding(
            padding: const EdgeInsets.only(top: 16, bottom: 14),
            child: Text(entry.key, style: Theme.of(context).textTheme.headlineMedium),
          ),
          SizedBox(
            height: 184,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: entry.value.length,
              separatorBuilder: (_, __) => const SizedBox(width: 22),
              itemBuilder: (_, idx) {
                final show = entry.value[idx];
                return AppleTvFocusCard(
                  item: IptvItem(
                    id: show.id,
                    title: show.title,
                    streamUrl: '',
                    groupTitle: '${show.seasons.length} temp. • ${show.groupTitle}',
                    contentType: MediaContentType.series,
                    logoUrl: show.posterUrl,
                    qualityBadges: show.qualityBadges,
                  ),
                  onSelect: () => _openSeries(show),
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildCatalogView(AppState appState) {
    final sourceItems = appState.visibleItems;
    final filtered = switch (_tabIndex) {
      1 => sourceItems.where((i) => i.contentType == MediaContentType.live).toList(),
      2 => sourceItems.where((i) => i.contentType == MediaContentType.movie).toList(),
      _ => sourceItems,
    };

    final hero = filtered.isNotEmpty ? filtered.first : null;
    final byGroup = <String, List<IptvItem>>{};
    for (final item in filtered) {
      byGroup.putIfAbsent(item.groupTitle, () => []).add(item);
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 64),
      children: [
        if (hero != null) _buildHeroBanner(hero),
        if (_tabIndex == 0 && appState.continueWatchingItems.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(44, 24, 44, 14),
            child: Text('Continuar Assistindo', style: Theme.of(context).textTheme.headlineMedium),
          ),
          SizedBox(
            height: 184,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 44, vertical: 10),
              itemCount: appState.continueWatchingItems.length,
              separatorBuilder: (_, __) => const SizedBox(width: 22),
              itemBuilder: (_, idx) {
                final it = appState.continueWatchingItems[idx];
                return AppleTvFocusCard(
                  item: it,
                  watchProgressRatio: appState.activeUser.watchHistory[it.id]?.ratio,
                  isFavorite: appState.activeUser.favoriteIds.contains(it.id),
                  onSelect: () => _openPlayer(it),
                );
              },
            ),
          ),
        ],
        if (_tabIndex == 0 && appState.favoriteItems.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(44, 24, 44, 14),
            child: Text('Meus Favoritos', style: Theme.of(context).textTheme.headlineMedium),
          ),
          SizedBox(
            height: 184,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 44, vertical: 10),
              itemCount: appState.favoriteItems.length,
              separatorBuilder: (_, __) => const SizedBox(width: 22),
              itemBuilder: (_, idx) {
                final it = appState.favoriteItems[idx];
                return AppleTvFocusCard(
                  item: it,
                  watchProgressRatio: appState.activeUser.watchHistory[it.id]?.ratio,
                  isFavorite: true,
                  onSelect: () => _openPlayer(it),
                );
              },
            ),
          ),
        ],
        const SizedBox(height: 12),
        for (final entry in byGroup.entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(44, 24, 44, 14),
            child: Text(
              entry.key,
              style: Theme.of(context).textTheme.headlineMedium,
            ),
          ),
          SizedBox(
            height: 184,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 44, vertical: 10),
              itemCount: entry.value.length,
              separatorBuilder: (_, __) => const SizedBox(width: 22),
              itemBuilder: (_, idx) {
                final it = entry.value[idx];
                return AppleTvFocusCard(
                  item: it,
                  watchProgressRatio: appState.activeUser.watchHistory[it.id]?.ratio,
                  isFavorite: appState.activeUser.favoriteIds.contains(it.id),
                  onSelect: () => _openPlayer(it),
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildHeroBanner(IptvItem hero) {
    return Container(
      height: 440,
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0.4, -0.3),
          radius: 1.35,
          colors: [
            Color(0xFF1A2847),
            Color(0xFF0A0D16),
            AppleTvColors.obsidian,
          ],
        ),
      ),
      padding: const EdgeInsets.fromLTRB(48, 130, 48, 36),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Wrap(
            spacing: 8,
            children: [
              for (final badge in hero.qualityBadges)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppleTvColors.glassFill,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppleTvColors.glassBorder),
                  ),
                  child: Text(
                    badge,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: AppleTvColors.textPrimary,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Text(hero.title, style: Theme.of(context).textTheme.displayMedium),
          const SizedBox(height: 10),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Text(
              hero.synopsis ?? 'Reprodução nativa 4K HDR com áudio espacial 5.1 / 7.1 / Dolby Atmos.',
              style: Theme.of(context).textTheme.bodyMedium,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              FilledButton.icon(
                onPressed: () => _openPlayer(hero),
                style: FilledButton.styleFrom(
                  backgroundColor: AppleTvColors.textPrimary,
                  foregroundColor: AppleTvColors.obsidian,
                  padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: const Icon(Icons.play_arrow_rounded, size: 24),
                label: const Text(
                  'Reproduzir',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 14),
              OutlinedButton.icon(
                onPressed: () => setState(() => _tabIndex = 4),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppleTvColors.textPrimary,
                  side: const BorderSide(color: AppleTvColors.glassBorder),
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: const Icon(Icons.view_timeline_rounded),
                label: const Text('Abrir Guia EPG'),
              ),
              const SizedBox(width: 14),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const MultiViewScreen()),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppleTvColors.textPrimary,
                  side: const BorderSide(color: AppleTvColors.glassBorder),
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                icon: const Icon(Icons.grid_view_rounded),
                label: const Text('Multi-View'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSettingsView(AppState appState) {
    final s = appState.avSettings;
    final notifier = ref.read(appStateProvider.notifier);

    return ListView(
      padding: const EdgeInsets.fromLTRB(48, 112, 48, 48),
      children: [
        Text('Áudio, Vídeo e Motor Nativo', style: Theme.of(context).textTheme.displayMedium),
        const SizedBox(height: 24),
        SwitchListTile(
          title: const Text('Audio Passthrough (HDMI / WASAPI Exclusive)'),
          subtitle: const Text('Envia Dolby Atmos (E-AC-3 JOC), TrueHD, AC-3, DTS e DTS-HD MA sem perda ao receiver/soundbar.'),
          value: s.audioPassthrough,
          onChanged: (v) => notifier.updateAvSettings(s.copyWith(audioPassthrough: v)),
        ),
        SwitchListTile(
          title: const Text('Match Content Frame Rate (Android TV 14)'),
          subtitle: const Text('Alterna automaticamente a taxa de atualização da TV (23.976 / 24 / 50 / 60 Hz) via API 34.'),
          value: s.matchContentFrameRate,
          onChanged: (v) => notifier.updateAvSettings(s.copyWith(matchContentFrameRate: v)),
        ),
        SwitchListTile(
          title: const Text('Dolby Vision e HDR10 / HDR10+ / HLG'),
          subtitle: const Text('Prioriza decodificação por hardware 10-bit e metadados HDR nativos.'),
          value: s.enableDolbyVision,
          onChanged: (v) => notifier.updateAvSettings(s.copyWith(enableDolbyVision: v)),
        ),
        SwitchListTile(
          title: const Text('Usar libmpv como fallback no Android TV'),
          subtitle: const Text('Desativado por padrão para usar AndroidX Media3 nativo (melhor Dolby Vision + HDMI Atmos).'),
          value: s.useLibmpvFallbackOnAndroid,
          onChanged: (v) => notifier.updateAvSettings(s.copyWith(useLibmpvFallbackOnAndroid: v)),
        ),
        StorageAndBackupPanel(
          onRestored: () => ref.invalidate(appStateProvider),
        ),
      ],
    );
  }
}
