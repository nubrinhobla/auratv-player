import 'dart:io';
import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:file_picker/file_picker.dart';
import '../../core/models/iptv_models.dart';
import '../../core/storage/playlist_repository.dart';
import '../../core/theme/apple_tv_theme.dart';
import '../widgets/apple_tv_focus_card.dart';
import '../widgets/apple_tv_sidebar.dart';
import '../widgets/netflix_top10_card.dart';
import '../widgets/storage_backup_panel.dart';
import '../../core/input/console_input_controller.dart';
import '../../core/input/spatial_focus_helper.dart';
import '../widgets/console_prompt_bar.dart';
import '../widgets/tv_focusable.dart';
import 'category_browser_screen.dart';
import 'live_tv_hub_screen.dart';
import 'cinema_player_screen.dart';
import 'movie_detail_screen.dart';
import 'dvr_library_screen.dart';
import 'video_downloads_screen.dart';
import 'epg_timeline_screen.dart';
import 'global_search_screen.dart';
import 'multiview_screen.dart';
import 'profile_switcher_screen.dart';
import 'series_detail_screen.dart';

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  int _tabIndex = 0;
  final List<int> _tabHistory = [0];
  DateTime? _lastBackPressAt;
  Timer? _statusDismissTimer;
  String? _lastScheduledStatus;
  int _heroIndex = 0;
  bool _sidebarOpen = true;
  final FocusNode _homeFocusNode = FocusNode();
  final FocusNode _sidebarActiveFocusNode = FocusNode(debugLabel: 'sidebar_active');
  final FocusNode _homeFirstContentFocusNode = FocusNode(debugLabel: 'home_first_content');
  final FocusNode _contentPanelNode = FocusNode(debugLabel: 'main_content_panel');
  StreamSubscription<GamepadCommand>? _gpSub;

  @override
  void initState() {
    super.initState();
    _gpSub = ref.read(consoleInputProvider.notifier).commands.listen((cmd) {
      if (!mounted) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      if (cmd == GamepadCommand.nextTab) {
        setState(() => _tabIndex = (_tabIndex + 1) % _navItems.length);
      } else if (cmd == GamepadCommand.prevTab) {
        setState(() => _tabIndex = (_tabIndex - 1 + _navItems.length) % _navItems.length);
      } else if (cmd == GamepadCommand.search) {
        _openSearch();
      } else if (cmd == GamepadCommand.menu || cmd == GamepadCommand.options) {
        setState(() => _sidebarOpen = true);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) SpatialFocusHelper.focusSidebar(_sidebarActiveFocusNode, null);
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      }
    });
  }
  String _selectedCategory = 'Todas';
  String? _initialCategoryGroup;

  static const _navItems = [
    SidebarNavItem('Início', Icons.home_rounded, 0),
    SidebarNavItem('Favoritos', Icons.favorite_rounded, 9),
    SidebarNavItem('Central esportiva', Icons.sports_soccer_rounded, 10),
    SidebarNavItem('Guia', Icons.view_timeline_rounded, 4),
    SidebarNavItem('TV ao vivo', Icons.live_tv_rounded, 1),
    SidebarNavItem('Reprises', Icons.history_rounded, 5),
    SidebarNavItem('Séries', Icons.tv_rounded, 3),
    SidebarNavItem('Filmes', Icons.movie_outlined, 2),
    SidebarNavItem('Downloads', Icons.download_for_offline_outlined, 6),
    SidebarNavItem('Multi-View', Icons.grid_view_rounded, 7),
    SidebarNavItem('Ajustes', Icons.settings_outlined, 8),
    SidebarNavItem('Gravações DVR', Icons.fiber_manual_record_outlined, 11),
  ];

  @override
  void dispose() {
    _homeFocusNode.dispose();
    _sidebarActiveFocusNode.dispose();
    _homeFirstContentFocusNode.dispose();
    _gpSub?.cancel();
    _statusDismissTimer?.cancel();
    _contentPanelNode.dispose();
    super.dispose();
  }

  void _navigateToTab(int nextTab, {String? initialGroup}) {
    setState(() {
      if (_tabIndex != nextTab) {
        _tabHistory.add(nextTab);
      }
      _tabIndex = nextTab;
      _heroIndex = 0;
      _selectedCategory = 'Todas';
      _initialCategoryGroup = initialGroup;
    });
  }

  Widget _buildLiveTvView(String? initialGroupKey) {
    return LiveTvHubScreen(
      initialGroupKey: initialGroupKey,
      onOpenFullscreen: (channel, groupChannels) {
        final idx = groupChannels.indexWhere((c) => c.id == channel.id);
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => CinemaPlayerScreen(
              item: channel,
              queueItems: groupChannels,
              initialQueueIndex: idx >= 0 ? idx : 0,
            ),
          ),
        );
      },
      onBackToMainMenu: () => setState(() {
        _tabIndex = 0;
        _initialCategoryGroup = null;
        _sidebarOpen = true;
      }),
    );
  }

  void _handleSystemBack() {
    // 1. Volta página por página pelo histórico de abas até chegar na Tela Inicial
    if (_tabIndex != 0) {
      setState(() {
        if (_tabHistory.length > 1) {
          _tabHistory.removeLast();
          _tabIndex = _tabHistory.last;
        } else {
          _tabIndex = 0;
        }
        _initialCategoryGroup = null;
        _sidebarOpen = true;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) SpatialFocusHelper.focusSidebar(_sidebarActiveFocusNode, null);
      });
      WidgetsBinding.instance.ensureVisualUpdate();
      return;
    }

    // 2. Na Tela Inicial: se barra lateral estiver recolhida, abre primeiro
    if (!_sidebarOpen) {
      setState(() => _sidebarOpen = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) SpatialFocusHelper.focusSidebar(_sidebarActiveFocusNode, null);
      });
      WidgetsBinding.instance.ensureVisualUpdate();
      return;
    }

    // 3. Na Tela Inicial: exige apertar Voltar 2 vezes seguidas para fechar o aplicativo!
    final now = DateTime.now();
    if (_lastBackPressAt != null && now.difference(_lastBackPressAt!).inMilliseconds < 2500) {
      if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
        exit(0);
      } else {
        SystemNavigator.pop();
      }
      return;
    }
    _lastBackPressAt = now;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        duration: Duration(milliseconds: 2200),
        behavior: SnackBarBehavior.floating,
        content: Text('Pressione Voltar novamente para sair do Nexo TV'),
      ),
    );
  }

  void _openPlayer(IptvItem item) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => CinemaPlayerScreen(item: item)),
    );
  }

  void _openItemSmart(IptvItem item) {
    if (item.contentType == MediaContentType.movie) {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => MovieDetailScreen(movie: item)),
      );
      return;
    }
    _openPlayer(item);
  }

  void _openSeries(SeriesShow show) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => SeriesDetailScreen(show: show)),
    );
  }

  void _openSearch() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => GlobalSearchScreen(
          onPlayItem: _openItemSmart,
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

  void _showManagePlaylistsDialog() {
    showDialog(
      context: context,
      builder: (ctx) => Consumer(
        builder: (ctx, dialogRef, _) {
          final profiles = dialogRef.watch(appStateProvider).profiles;
          return AlertDialog(
            backgroundColor: const Color(0xFF1C1C1E),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
            title: Row(
              children: [
                const Expanded(child: Text('Gerenciar Listas IPTV')),
                FilledButton.tonalIcon(
                  autofocus: true,
                  onPressed: () {
                    Navigator.pop(ctx);
                    _showAddSourceDialog();
                  },
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Nova Lista'),
                ),
              ],
            ),
            content: SizedBox(
              width: 580,
              child: profiles.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 28),
                      child: Text(
                        'Nenhuma lista IPTV salva ainda. Clique em "Nova Lista" para adicionar M3U, Xtream ou Stalker/MAC.',
                        style: TextStyle(color: Colors.white70),
                      ),
                    )
                  : ListView.separated(
                      shrinkWrap: true,
                      itemCount: profiles.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (_, idx) {
                        final p = profiles[idx];
                        return Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF26262B),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: Colors.white12),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                p.type == 'xtream'
                                    ? Icons.dns_rounded
                                    : p.type == 'stalker'
                                        ? Icons.router_rounded
                                        : Icons.playlist_play_rounded,
                                color: AppleTvColors.hdrCyan,
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      p.name,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 15,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${p.type.toUpperCase()} • ${p.url}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Colors.white54,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: 'Recarregar lista',
                                onPressed: () {
                                  Navigator.pop(ctx);
                                  ref.read(appStateProvider.notifier).reloadSavedPlaylist(p);
                                },
                                icon: const Icon(Icons.refresh_rounded, color: Colors.white70),
                              ),
                              IconButton(
                                tooltip: 'Editar lista',
                                onPressed: () {
                                  Navigator.pop(ctx);
                                  _showAddSourceDialog(editing: p);
                                },
                                icon: const Icon(Icons.edit_rounded, color: AppleTvColors.accentBlue),
                              ),
                              IconButton(
                                tooltip: 'Excluir lista',
                                onPressed: () {
                                  ref.read(appStateProvider.notifier).deletePlaylistProfile(p.id);
                                },
                                icon: const Icon(Icons.delete_outline_rounded, color: AppleTvColors.liveRed),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
            actions: [
              if (profiles.isNotEmpty)
                FilledButton.tonalIcon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    for (final p in profiles) {
                      ref.read(appStateProvider.notifier).reloadSavedPlaylist(p);
                    }
                  },
                  icon: const Icon(Icons.sync_rounded, size: 18),
                  label: const Text('Atualizar Agora'),
                ),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Fechar'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showAddSourceDialog({PlaylistProfile? editing}) {
    final nameCtrl = TextEditingController(text: editing?.name ?? 'Minha Lista IPTV');
    final urlCtrl = TextEditingController(text: editing?.url ?? '');
    final epgCtrl = TextEditingController(text: editing?.epgUrl ?? '');
    final userCtrl = TextEditingController(text: editing?.type == 'xtream' ? (editing?.username ?? '') : '');
    final passCtrl = TextEditingController(text: editing?.password ?? '');
    final macCtrl = TextEditingController(text: editing?.type == 'stalker' ? (editing?.username ?? '') : '00:1A:79:00:00:01');
    String mode = editing?.type ?? 'm3u';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: const Color(0xFF1C1C1E),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          title: Text(editing != null ? 'Editar Lista IPTV' : 'Adicionar Fonte IPTV'),
          content: SizedBox(
            width: 500,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FocusTraversalGroup(
                  child: Row(
                    children: [
                      for (final opt in const [
                        ('m3u', 'M3U / M3U8'),
                        ('xtream', 'Xtream'),
                        ('stalker', 'Stalker / MAC'),
                      ])
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: TvFocusable(
                              borderRadius: 12,
                              focusScale: 1.04,
                              onActivate: () => setLocal(() => mode = opt.$1),
                              builder: (_, focused) {
                                final active = mode == opt.$1 || focused;
                                return AnimatedContainer(
                                  duration: const Duration(milliseconds: 140),
                                  padding: const EdgeInsets.symmetric(vertical: 11),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: active
                                        ? const Color(0xFFF5F5F7)
                                        : const Color(0x22FFFFFF),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    opt.$2,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: active
                                          ? const Color(0xFF111114)
                                          : Colors.white,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                    ],
                  ),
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
                      _ => 'URL M3U/M3U8 ou arquivo local (ex: C:\\lista.m3u)',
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
                if (editing != null) {
                  notifier.updatePlaylistProfile(
                    PlaylistProfile(
                      id: editing.id,
                      name: nameCtrl.text.trim(),
                      type: mode,
                      url: urlCtrl.text.trim(),
                      username: mode == 'xtream'
                          ? userCtrl.text.trim()
                          : (mode == 'stalker' ? macCtrl.text.trim().toUpperCase() : null),
                      password: mode == 'xtream' ? passCtrl.text.trim() : null,
                      epgUrl: mode == 'm3u' ? epgCtrl.text.trim() : editing.epgUrl,
                    ),
                  );
                } else if (mode == 'xtream') {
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
              child: Text(editing != null ? 'Salvar Alterações' : 'Importar'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final appState = ref.watch(appStateProvider);

    // Print 1: fecha automaticamente o balão de status (ex: EPG atualizado) após 1 segundo!
    final msg = appState.statusMessage;
    if (!appState.isLoading && msg != null && msg.isNotEmpty && msg != _lastScheduledStatus) {
      _lastScheduledStatus = msg;
      _statusDismissTimer?.cancel();
      final isErr = msg.startsWith('Erro');
      _statusDismissTimer = Timer(Duration(seconds: isErr ? 4 : 1), () {
        if (mounted) {
          _lastScheduledStatus = null;
          ref.read(appStateProvider.notifier).clearStatusMessage();
        }
      });
    } else if (msg == null || msg.isEmpty) {
      _lastScheduledStatus = null;
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleSystemBack();
      },
      child: KeyboardListener(
      focusNode: _homeFocusNode,
      onKeyEvent: (e) {
        if (e is! KeyDownEvent) return;
        final k = e.logicalKey;
        if (k == LogicalKeyboardKey.tab) {
          setState(() => _sidebarOpen = !_sidebarOpen);
        } else if (k == LogicalKeyboardKey.escape ||
            k == LogicalKeyboardKey.goBack ||
            k == LogicalKeyboardKey.gameButtonB) {
          _handleSystemBack();
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            // Full-bleed main canvas (Apple TV+ style)
            Positioned.fill(
              child: Focus(
                focusNode: _contentPanelNode,
                skipTraversal: true,
                child: FocusTraversalGroup(
                  child: AnimatedPadding(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  padding: EdgeInsets.only(left: _sidebarOpen && _tabIndex != 0 ? 186 : 0),
                  child: switch (_tabIndex) {
                  1 => _buildLiveTvView(_initialCategoryGroup),
                  5 => _buildLiveTvView('__replay__'),
                  2 => CategoryBrowserScreen(
                      contentType: MediaContentType.movie,
                      initialGroupKey: _initialCategoryGroup,
                      onSelectItem: _openItemSmart,
                      onSelectSeries: _openSeries,
                      onBackToMainMenu: () => setState(() {
                        _tabIndex = 0;
                        _initialCategoryGroup = null;
                        _sidebarOpen = true;
                      }),
                    ),
                  3 => CategoryBrowserScreen(
                      contentType: MediaContentType.series,
                      initialGroupKey: _initialCategoryGroup,
                      onSelectItem: _openItemSmart,
                      onSelectSeries: _openSeries,
                      onBackToMainMenu: () => setState(() {
                        _tabIndex = 0;
                        _initialCategoryGroup = null;
                        _sidebarOpen = true;
                      }),
                    ),
                  4 => EpgTimelineScreen(onPlayChannel: _openPlayer),
                  6 => VideoDownloadsScreen(onPlayDownload: _openPlayer),
                  7 => const MultiViewScreen(),
                  8 => _buildAppleTvSettingsView(appState),
                  9 => _buildFavoritesView(appState),
                  10 => _buildSportsCenterView(appState),
                  11 => DvrLibraryScreen(onPlayRecording: _openPlayer),
                  _ => _buildAppleTvHomeView(appState),
                },
                  ),
                ),
              ),
            ),

            // Top-left floating pill to reopen sidebar when collapsed (exact video 00:09 "← Apple TV+" pill)
            if (!_sidebarOpen)
              Positioned(
                top: 22,
                left: 26,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                    child: TvFocusable(
                      borderRadius: 999,
                      focusScale: 1.05,
                      onActivate: () => setState(() => _sidebarOpen = true),
                      builder: (_, focused) => Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                        decoration: BoxDecoration(
                          color: focused ? const Color(0xFFF5F5F7) : const Color(0x881C1C1E),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: const Color(0x33FFFFFF)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.menu_rounded,
                              size: 17,
                              color: focused ? const Color(0xFF111114) : Colors.white,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Nexo TV',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: focused ? const Color(0xFF111114) : Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),

            // Floating Frosted-Glass Left Sidebar (exact image_48199f.jpg)
            if (_sidebarOpen)
              Positioned(
                top: 0,
                bottom: 0,
                left: 0,
                child: AppleTvSidebar(
                  items: _navItems,
                  selectedIndex: _tabIndex,
                  onSelected: (i) => _navigateToTab(i),
                  activeUser: appState.activeUser,
                  playlists: appState.profiles,
                  onOpenProfiles: _openProfiles,
                  onOpenSearch: _openSearch,
                  onAddSource: () => appState.profiles.isEmpty ? _showAddSourceDialog() : _showManagePlaylistsDialog(),
                  bigPictureMode: ref.watch(consoleInputProvider).bigPictureMode,
                  onToggleBigPicture: () async {
                    final next = !ref.read(consoleInputProvider).bigPictureMode;
                    await ref.read(consoleInputProvider.notifier).setBigPictureMode(next);
                    await ref.read(appStateProvider.notifier).updateAvSettings(
                          appState.avSettings.copyWith(bigPictureMode: next),
                        );
                  },
                  onCollapse: () => setState(() => _sidebarOpen = false),
                  activeItemFocusNode: _sidebarActiveFocusNode,
                  onMoveRightToContent: () {
                    final anchor = FocusManager.instance.primaryFocus?.rect.center;
                    SpatialFocusHelper.focusBestVisibleInNode(
                      _contentPanelNode,
                      context,
                      anchorCenter: anchor,
                    );
                  },
                ),
              ),

            const ConsolePromptBar(),
            if (appState.isLoading || (appState.statusMessage != null && appState.statusMessage!.isNotEmpty))
              Positioned(
                top: 18,
                right: 26,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 520),
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                      decoration: BoxDecoration(
                        color: (appState.statusMessage ?? '').startsWith('Erro')
                            ? const Color(0xE07A1C1C)
                            : const Color(0xDD1C1C1E),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (appState.isLoading) ...[
                            const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            ),
                            const SizedBox(width: 12),
                          ] else ...[
                            Icon(
                              (appState.statusMessage ?? '').startsWith('Erro')
                                  ? Icons.error_outline_rounded
                                  : Icons.check_circle_outline_rounded,
                              size: 18,
                              color: Colors.white,
                            ),
                            const SizedBox(width: 10),
                          ],
                          Flexible(
                            child: Text(
                              appState.statusMessage ?? 'Sincronizando...',
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13.5, color: Colors.white),
                            ),
                          ),
                          if (!appState.isLoading) ...[
                            const SizedBox(width: 10),
                            IconButton(
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              onPressed: () =>
                                  ref.read(appStateProvider.notifier).clearStatusMessage(),
                              icon: const Icon(Icons.close_rounded, size: 17, color: Colors.white70),
                            ),
                          ],
                        ],
                      ),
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

  bool _isOscar2025Group(String group) =>
      group.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '').contains('oscar2025');

  bool _isReleaseLabel(String group, String title) {
    if (_isOscar2025Group(group)) return false;
    final hay = '$group $title'.toLowerCase();
    return hay.contains('lançamento') ||
        hay.contains('lancamento') ||
        hay.contains('novidade') ||
        hay.contains('estreia') ||
        hay.contains('2026') ||
        hay.contains('2025');
  }

  String? _findReleaseGroupKey(Iterable<String> groupNames) {
    final candidates = groupNames
        .toSet()
        .where((group) => _isReleaseLabel(group, ''))
        .toList();
    // If several existing playlist groups match the release heuristic, prefer
    // an explicit releases label over a year-only group (e.g. Oscar 2025).
    int priority(String group) {
      final label = group.toLowerCase();
      if (label.contains('lançamento') ||
          label.contains('lancamento') ||
          label.contains('novidade') ||
          label.contains('estreia') ||
          label.contains('releases')) {
        return 0;
      }
      return 1;
    }

    candidates.sort((a, b) => priority(a).compareTo(priority(b)));
    return candidates.firstOrNull;
  }

  Widget _buildAppleTvHomeView(AppState appState) {
    final leftPad = _sidebarOpen ? 206.0 : 38.0;

    final allMovies = appState.visibleItems
        .where((i) =>
            i.contentType == MediaContentType.movie &&
            !_isOscar2025Group(i.groupTitle))
        .toList();
    final allSeries = appState.visibleSeries
        .where((s) => !_isOscar2025Group(s.groupTitle))
        .toList();
    final sportsPattern = RegExp(
      r'\b(esporte|sports?|futebol|sportv|espn|premiere|combate|ufc|nba|nfl|formula ?1|luta)\b',
      caseSensitive: false,
    );
    final sportsChannels = appState.visibleItems.where((item) =>
        item.contentType == MediaContentType.live &&
        sportsPattern.hasMatch('${item.title} ${item.groupTitle}')).take(10).toList();

    // 1. Filtra Lançamentos de Filmes e Séries e ordena pelos MAIS NOVOS adicionados na lista IPTV!
    final releaseMovies = allMovies
        .where((m) => _isReleaseLabel(m.groupTitle, m.title))
        .toList()
      ..sort((a, b) => b.addedTimestamp.compareTo(a.addedTimestamp));
    final sortedAllMovies = [...allMovies]
      ..sort((a, b) => b.addedTimestamp.compareTo(a.addedTimestamp));
    final featuredMovies = releaseMovies.isNotEmpty ? releaseMovies : sortedAllMovies;

    final releaseSeries = allSeries
        .where((s) => _isReleaseLabel(s.groupTitle, '${s.title} ${s.year ?? ''}'))
        .toList()
      ..sort((a, b) => b.addedTimestamp.compareTo(a.addedTimestamp));
    final sortedAllSeries = [...allSeries]
      ..sort((a, b) => b.addedTimestamp.compareTo(a.addedTimestamp));
    final featuredSeries = releaseSeries.isNotEmpty ? releaseSeries : sortedAllSeries;

    // Os atalhos da Home apontam para grupos reais da playlist, não para uma
    // categoria sintética de Lançamentos.
    final movieReleasesGroupKey =
        _findReleaseGroupKey(allMovies.map((movie) => movie.groupTitle));
    final seriesReleasesGroupKey =
        _findReleaseGroupKey(allSeries.map((series) => series.groupTitle));

    // 2. TOP 10 REAL: procura grupo de ranking/mais vistos na lista IPTV (ex: Top 10, Mais Assistidos, Em Alta);
    //    se não houver grupo dedicado, ranqueia pela maior nota (rating) + mais recentes!
    bool isTopGroup(String g) {
      final l = g.toLowerCase();
      return l.contains('top 10') ||
          l.contains('top10') ||
          l.contains('mais visto') ||
          l.contains('mais assist') ||
          l.contains('em alta') ||
          l.contains('popular') ||
          l.contains('ranking') ||
          l.contains('trending');
    }

    final rankedMoviesGroup = allMovies.where((m) => isTopGroup(m.groupTitle)).toList();
    final top10Movies = rankedMoviesGroup.isNotEmpty
        ? rankedMoviesGroup.take(10).toList()
        : ([...featuredMovies]
              ..sort((a, b) {
                final r = b.rating.compareTo(a.rating);
                return r != 0 ? r : b.addedTimestamp.compareTo(a.addedTimestamp);
              }))
            .take(10)
            .toList();

    final rankedSeriesGroup = allSeries.where((s) => isTopGroup(s.groupTitle)).toList();
    final top10Series = rankedSeriesGroup.isNotEmpty
        ? rankedSeriesGroup.take(10).toList()
        : ([...featuredSeries]
              ..sort((a, b) {
                final r = b.rating.compareTo(a.rating);
                return r != 0 ? r : b.addedTimestamp.compareTo(a.addedTimestamp);
              }))
            .take(10)
            .toList();

    // 2. Monta o Carrossel Hero SUPERIOR APENAS com Lançamentos de Filmes e Séries (nunca canais ao vivo!)
    final heroPool = <_HeroShowcaseEntry>[];
    final heroMoviesWithArt = featuredMovies
        .where((m) => (m.backdropUrl ?? m.logoUrl ?? '').isNotEmpty)
        .take(4)
        .toList();
    final heroSeriesWithArt = featuredSeries
        .where((s) => (s.backdropUrl ?? s.posterUrl ?? '').isNotEmpty)
        .take(4)
        .toList();

    final maxPairs = heroMoviesWithArt.length > heroSeriesWithArt.length
        ? heroMoviesWithArt.length
        : heroSeriesWithArt.length;
    for (int i = 0; i < maxPairs && heroPool.length < 7; i++) {
      if (i < heroMoviesWithArt.length) {
        final m = heroMoviesWithArt[i];
        heroPool.add(_HeroShowcaseEntry(
          id: m.id,
          title: m.title,
          groupTitle: m.groupTitle,
          backdropUrl: m.backdropUrl ?? m.logoUrl,
          synopsis: m.synopsis,
          qualityBadges: ['FILME • LANÇAMENTO', ...m.qualityBadges.take(3)],
          isSeries: false,
          movieItem: m,
        ));
      }
      if (i < heroSeriesWithArt.length && heroPool.length < 7) {
        final s = heroSeriesWithArt[i];
        heroPool.add(_HeroShowcaseEntry(
          id: s.id,
          title: s.title,
          groupTitle: s.groupTitle,
          backdropUrl: s.backdropUrl ?? s.posterUrl,
          synopsis: s.synopsis,
          qualityBadges: [
            'SÉRIE • LANÇAMENTO',
            if (s.year != null && s.year!.isNotEmpty) s.year!,
            ...s.qualityBadges.take(2),
          ],
          isSeries: true,
          seriesShow: s,
        ));
      }
    }

    final activeHero =
        heroPool.isNotEmpty ? heroPool[_heroIndex % heroPool.length] : null;

    return ListView(
      padding: const EdgeInsets.only(bottom: 72),
      children: [
        // HERO SUPERIOR: Somente Lançamentos de Filmes e Séries
        if (activeHero != null)
          _buildFullBleedHeroCarousel(activeHero, heroPool, leftPad, appState),

        // CONTINUE ASSISTINDO — FILMES
        if (appState.continueWatchingMovies.isNotEmpty) ...[
          _ShelfHeader(
            'Continue Assistindo — Filmes',
            leftPad,
            onTap: () => setState(() {
              _initialCategoryGroup = '__continue__';
              _tabIndex = 2;
            }),
            onMoveLeft: () => _sidebarActiveFocusNode.requestFocus(),
          ),
          SizedBox(
            height: 210,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.fromLTRB(leftPad, 8, 48, 12),
              itemCount: appState.continueWatchingMovies.length,
              separatorBuilder: (_, __) => const SizedBox(width: 16),
              itemBuilder: (_, idx) {
                final entry = appState.continueWatchingMovies[idx];
                final mov = entry.movie;
                final prog = entry.progress;
                return AppleTvFocusCard(
                  onMoveLeft: idx == 0 ? () => _sidebarActiveFocusNode.requestFocus() : null,
                  item: IptvItem(
                    id: mov.id,
                    title: mov.title,
                    streamUrl: mov.streamUrl,
                    groupTitle: 'Parou em ${prog.formattedPosition} • ${prog.remainingLabel}',
                    contentType: mov.contentType,
                    logoUrl: mov.backdropUrl ?? mov.logoUrl,
                    backdropUrl: mov.backdropUrl,
                    qualityBadges: mov.qualityBadges,
                  ),
                  watchProgressRatio: prog.ratio,
                  isFavorite: appState.activeUser.favoriteIds.contains(mov.id),
                  onSelect: () => _openItemSmart(mov),
                );
              },
            ),
          ),
        ],

        // CONTINUE ASSISTINDO — SÉRIES
        if (appState.continueWatchingSeries.isNotEmpty) ...[
          _ShelfHeader(
            'Continue Assistindo — Séries',
            leftPad,
            onTap: () => setState(() {
              _initialCategoryGroup = '__continue__';
              _tabIndex = 3;
            }),
            onMoveLeft: () => _sidebarActiveFocusNode.requestFocus(),
          ),
          SizedBox(
            height: 210,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.fromLTRB(leftPad, 8, 48, 12),
              itemCount: appState.continueWatchingSeries.length,
              separatorBuilder: (_, __) => const SizedBox(width: 16),
              itemBuilder: (_, idx) {
                final entry = appState.continueWatchingSeries[idx];
                final show = entry.series;
                final prog = entry.progress;
                final subtitle = prog.episodeTag.isNotEmpty
                    ? '${prog.episodeTag} • Parou em ${prog.formattedPosition}'
                    : 'Parou em ${prog.formattedPosition}';
                return AppleTvFocusCard(
                  onMoveLeft: idx == 0 ? () => _sidebarActiveFocusNode.requestFocus() : null,
                  item: IptvItem(
                    id: show.id,
                    title: show.title,
                    streamUrl: '',
                    groupTitle: subtitle,
                    contentType: MediaContentType.series,
                    logoUrl: show.backdropUrl ?? show.posterUrl ?? prog.posterUrl,
                    backdropUrl: show.backdropUrl ?? show.posterUrl,
                    qualityBadges: show.qualityBadges,
                  ),
                  watchProgressRatio: prog.ratio,
                  isFavorite: appState.activeUser.favoriteIds.contains(show.id),
                  onSelect: () => _openSeries(show),
                );
              },
            ),
          ),
        ],

        // CANAIS ASSISTIDOS RECENTEMENTE (TV AO VIVO)
        if (appState.watchedLiveChannelsHistory.isNotEmpty) ...[
          _ShelfHeader(
            'Canais Assistidos Recentemente',
            leftPad,
            onTap: () => setState(() {
              _initialCategoryGroup = '__recent__';
              _tabIndex = 1;
            }),
            onMoveLeft: () => _sidebarActiveFocusNode.requestFocus(),
          ),
          SizedBox(
            height: 204,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.fromLTRB(leftPad, 8, 48, 12),
              itemCount: appState.watchedLiveChannelsHistory.take(20).length,
              separatorBuilder: (_, __) => const SizedBox(width: 16),
              itemBuilder: (_, idx) {
                final ch = appState.watchedLiveChannelsHistory[idx].channel;
                return AppleTvFocusCard(
                  onMoveLeft: idx == 0 ? () => _sidebarActiveFocusNode.requestFocus() : null,
                  item: ch,
                  isFavorite: appState.activeUser.favoriteIds.contains(ch.id),
                  onSelect: () => _openItemSmart(ch),
                );
              },
            ),
          ),
        ],

        // HISTÓRICO DE FILMES
        if (appState.watchedMoviesHistory.isNotEmpty) ...[
          _ShelfHeader(
            'Histórico — Filmes',
            leftPad,
            onTap: () => setState(() {
              _initialCategoryGroup = '__recent__';
              _tabIndex = 2;
            }),
            onMoveLeft: () => _sidebarActiveFocusNode.requestFocus(),
          ),
          SizedBox(
            height: 236,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.fromLTRB(leftPad, 8, 48, 12),
              itemCount: appState.watchedMoviesHistory.take(25).length,
              separatorBuilder: (_, __) => const SizedBox(width: 16),
              itemBuilder: (_, idx) {
                final entry = appState.watchedMoviesHistory[idx];
                final mov = entry.movie;
                final prog = entry.progress;
                return AppleTvFocusCard(
                  onMoveLeft: idx == 0 ? () => _sidebarActiveFocusNode.requestFocus() : null,
                  item: IptvItem(
                    id: mov.id,
                    title: mov.title,
                    streamUrl: mov.streamUrl,
                    groupTitle: prog.isCompleted
                        ? '✓ Assistido'
                        : 'Parou em ${prog.formattedPosition}',
                    contentType: mov.contentType,
                    logoUrl: mov.logoUrl,
                    backdropUrl: mov.backdropUrl,
                    qualityBadges: mov.qualityBadges,
                  ),
                  width: 148,
                  height: 214,
                  isPortraitPoster: true,
                  watchProgressRatio: prog.isCompleted ? 1.0 : prog.ratio,
                  isFavorite: appState.activeUser.favoriteIds.contains(mov.id),
                  onSelect: () => _openItemSmart(mov),
                );
              },
            ),
          ),
        ],

        // HISTÓRICO DE SÉRIES
        if (appState.watchedSeriesHistory.isNotEmpty) ...[
          _ShelfHeader(
            'Histórico — Séries',
            leftPad,
            onTap: () => setState(() {
              _initialCategoryGroup = '__recent__';
              _tabIndex = 3;
            }),
            onMoveLeft: () => _sidebarActiveFocusNode.requestFocus(),
          ),
          SizedBox(
            height: 236,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.fromLTRB(leftPad, 8, 48, 12),
              itemCount: appState.watchedSeriesHistory.take(25).length,
              separatorBuilder: (_, __) => const SizedBox(width: 16),
              itemBuilder: (_, idx) {
                final entry = appState.watchedSeriesHistory[idx];
                final show = entry.series;
                final prog = entry.progress;
                final status = prog.isCompleted
                    ? '✓ Assistido ${prog.episodeTag}'.trim()
                    : '${prog.episodeTag} • ${prog.formattedPosition}'.trim();
                return AppleTvFocusCard(
                  onMoveLeft: idx == 0 ? () => _sidebarActiveFocusNode.requestFocus() : null,
                  item: IptvItem(
                    id: show.id,
                    title: show.title,
                    streamUrl: '',
                    groupTitle: status,
                    contentType: MediaContentType.series,
                    logoUrl: show.posterUrl,
                    backdropUrl: show.backdropUrl,
                    qualityBadges: show.qualityBadges,
                  ),
                  width: 148,
                  height: 214,
                  isPortraitPoster: true,
                  watchProgressRatio: prog.isCompleted ? 1.0 : prog.ratio,
                  isFavorite: appState.activeUser.favoriteIds.contains(show.id),
                  onSelect: () => _openSeries(show),
                );
              },
            ),
          ),
        ],

        // LANÇAMENTOS DE FILMES
        if (featuredMovies.isNotEmpty) ...[
          _ShelfHeader(
            'Lançamentos — Filmes',
            leftPad,
            onTap: () => setState(() {
              _initialCategoryGroup = movieReleasesGroupKey;
              _tabIndex = 2;
            }),
            onMoveLeft: () => _sidebarActiveFocusNode.requestFocus(),
          ),
          SizedBox(
            height: 236,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.fromLTRB(leftPad, 8, 48, 12),
              itemCount: featuredMovies.take(25).length,
              separatorBuilder: (_, __) => const SizedBox(width: 16),
              itemBuilder: (_, idx) {
                final m = featuredMovies[idx];
                return AppleTvFocusCard(
                  onMoveLeft: idx == 0 ? () => _sidebarActiveFocusNode.requestFocus() : null,
                  item: m,
                  width: 148,
                  height: 214,
                  isPortraitPoster: true,
                  isFavorite: appState.activeUser.favoriteIds.contains(m.id),
                  onSelect: () => _openItemSmart(m),
                );
              },
            ),
          ),
        ],

        // LANÇAMENTOS DE SÉRIES
        if (featuredSeries.isNotEmpty) ...[
          _ShelfHeader(
            'Lançamentos — Séries',
            leftPad,
            onTap: () => setState(() {
              _initialCategoryGroup = seriesReleasesGroupKey;
              _tabIndex = 3;
            }),
            onMoveLeft: () => _sidebarActiveFocusNode.requestFocus(),
          ),
          SizedBox(
            height: 236,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.fromLTRB(leftPad, 8, 48, 12),
              itemCount: featuredSeries.take(25).length,
              separatorBuilder: (_, __) => const SizedBox(width: 16),
              itemBuilder: (_, idx) {
                final s = featuredSeries[idx];
                return AppleTvFocusCard(
                  onMoveLeft: idx == 0 ? () => _sidebarActiveFocusNode.requestFocus() : null,
                  item: IptvItem(
                    id: s.id,
                    title: s.title,
                    streamUrl: '',
                    groupTitle: s.groupTitle,
                    contentType: MediaContentType.series,
                    logoUrl: s.posterUrl,
                    backdropUrl: s.backdropUrl,
                    qualityBadges: s.qualityBadges,
                  ),
                  width: 148,
                  height: 214,
                  isPortraitPoster: true,
                  isFavorite: appState.activeUser.favoriteIds.contains(s.id),
                  onSelect: () => _openSeries(s),
                );
              },
            ),
          ),
        ],

        // Central esportiva: abre canais reais da lista, sem inventar placares ausentes no EPG.
        if (sportsChannels.isNotEmpty) ...[
          _ShelfHeader(
            'Central esportiva',
            leftPad,
            onTap: () => setState(() => _tabIndex = 10),
            onMoveLeft: () => _sidebarActiveFocusNode.requestFocus(),
          ),
          SizedBox(
            height: 142,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.fromLTRB(leftPad, 8, 48, 8),
              itemCount: sportsChannels.length,
              separatorBuilder: (_, __) => const SizedBox(width: 14),
              itemBuilder: (_, index) {
                final channel = sportsChannels[index];
                return TvFocusable(
                  borderRadius: 18,
                  focusScale: 1.035,
                  onActivate: () => _openPlayer(channel),
                  builder: (_, focused) => AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: 252,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      gradient: LinearGradient(
                        colors: focused
                            ? const [Color(0xFF69459C), Color(0xFF302044)]
                            : const [Color(0xFF2A1D38), Color(0xFF18141F)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      border: Border.all(color: focused ? Colors.white : const Color(0x447F55C8), width: focused ? 2 : 1),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Row(children: [
                          Icon(Icons.sensors_rounded, size: 15, color: Color(0xFFFF5263)),
                          SizedBox(width: 6),
                          Text('ESPORTES • AO VIVO', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 0.7)),
                        ]),
                        Text(channel.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                        Text(channel.groupTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Colors.white60)),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],

        // TOP 10 FILMES — RANKING REAL DA LISTA IPTV
        if (top10Movies.isNotEmpty) ...[
          _ShelfHeader(
            'Top 10 Filmes',
            leftPad,
            onTap: () => setState(() {
              _initialCategoryGroup = rankedMoviesGroup.isNotEmpty ? rankedMoviesGroup.first.groupTitle : null;
              _tabIndex = 2;
            }),
            onMoveLeft: () => _sidebarActiveFocusNode.requestFocus(),
          ),
          SizedBox(
            height: 282,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.fromLTRB(leftPad, 8, 48, 8),
              itemCount: top10Movies.length,
              separatorBuilder: (_, __) => const SizedBox(width: 18),
              itemBuilder: (_, idx) {
                final m = top10Movies[idx];
                return NetflixTop10Card(
                  onMoveLeft: idx == 0 ? () => _sidebarActiveFocusNode.requestFocus() : null,
                  rank: idx + 1,
                  title: m.title,
                  subtitle: m.groupTitle,
                  posterUrl: m.logoUrl ?? m.backdropUrl,
                  badges: m.qualityBadges,
                  onSelect: () => _openItemSmart(m),
                );
              },
            ),
          ),
        ],

        // TOP 10 SÉRIES — RANKING REAL DA LISTA IPTV
        if (top10Series.isNotEmpty) ...[
          _ShelfHeader(
            'Top 10 Séries',
            leftPad,
            onTap: () => setState(() {
              _initialCategoryGroup = rankedSeriesGroup.isNotEmpty ? rankedSeriesGroup.first.groupTitle : null;
              _tabIndex = 3;
            }),
            onMoveLeft: () => _sidebarActiveFocusNode.requestFocus(),
          ),
          SizedBox(
            height: 282,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.fromLTRB(leftPad, 8, 48, 8),
              itemCount: top10Series.length,
              separatorBuilder: (_, __) => const SizedBox(width: 18),
              itemBuilder: (_, idx) {
                final s = top10Series[idx];
                return NetflixTop10Card(
                  onMoveLeft: idx == 0 ? () => _sidebarActiveFocusNode.requestFocus() : null,
                  rank: idx + 1,
                  title: s.title,
                  subtitle: s.year != null && s.year!.isNotEmpty
                      ? '${s.year} • ${s.groupTitle}'
                      : s.groupTitle,
                  posterUrl: s.posterUrl ?? s.backdropUrl,
                  badges: s.qualityBadges,
                  onSelect: () => _openSeries(s),
                );
              },
            ),
          ),
        ],

        // Explore por categoria
        _ShelfHeader('Explore por categoria', leftPad),
        SizedBox(
          height: 118,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.fromLTRB(leftPad, 8, 48, 8),
            children: [
              _CategoryGradientCard(
                title: 'TV ao Vivo\nem 4K 60fps',
                colors: const [Color(0xFF0A84FF), Color(0xFF32D2FF)],
                onTap: () => setState(() => _tabIndex = 1),
              ),
              const SizedBox(width: 18),
              _CategoryGradientCard(
                title: 'Guia EPG\nTimeline 7d',
                colors: const [Color(0xFFD98A1A), Color(0xFFE5B84B)],
                onTap: () => setState(() => _tabIndex = 4),
              ),
              const SizedBox(width: 18),
              _CategoryGradientCard(
                title: 'Filmes &\nDolby Atmos',
                colors: const [Color(0xFF8E2DE2), Color(0xFFFF2D55)],
                onTap: () => setState(() => _tabIndex = 2),
              ),
              const SizedBox(width: 18),
              _CategoryGradientCard(
                title: 'Gravações\nDVR',
                colors: const [Color(0xFF1D976C), Color(0xFF38EF7D)],
                onTap: () => setState(() => _tabIndex = 5),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildFullBleedHeroCarousel(
    _HeroShowcaseEntry hero,
    List<_HeroShowcaseEntry> pool,
    double leftPad,
    AppState appState,
  ) {
    final isFav = appState.activeUser.favoriteIds.contains(hero.id);

    void openHero() {
      if (hero.isSeries && hero.seriesShow != null) {
        _openSeries(hero.seriesShow!);
      } else if (hero.movieItem != null) {
        _openItemSmart(hero.movieItem!);
      }
    }

    return SizedBox(
      height: 360,
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 500),
            child: Container(
              key: ValueKey(hero.id),
              decoration: const BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(0.3, -0.2),
                  radius: 1.2,
                  colors: [Color(0xFF283554), Color(0xFF0A0B0F)],
                ),
              ),
              child: hero.backdropUrl != null && hero.backdropUrl!.isNotEmpty
                  ? Image.network(
                      hero.backdropUrl!,
                      fit: BoxFit.cover,
                      width: double.infinity,
                      height: double.infinity,
                      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                    )
                  : null,
            ),
          ),
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [Color(0xDE000000), Color(0x5A000000), Colors.transparent],
              ),
            ),
          ),
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.transparent, Color(0x33000000), Colors.black],
                stops: [0.0, 0.56, 1.0],
              ),
            ),
          ),
          Positioned(
            left: leftPad,
            right: 56,
            bottom: 26,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  children: [
                    for (final b in hero.qualityBadges)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                        decoration: BoxDecoration(
                          color: b.contains('LANÇAMENTO')
                              ? AppleTvColors.accentBlue.withOpacity(0.9)
                              : Colors.white.withOpacity(0.18),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          b,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  hero.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 32,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1.3,
                    height: 1.05,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Text(
                    hero.synopsis ?? '${hero.groupTitle} • Disponível em máxima qualidade no Nexo TV.',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      height: 1.4,
                      color: Color(0xD8FFFFFF),
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                Row(
                  children: [
                    Focus(
                      onKeyEvent: (_, e) {
                        if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.arrowLeft) {
                          _sidebarActiveFocusNode.requestFocus();
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                      child: FilledButton.icon(
                      focusNode: _homeFirstContentFocusNode,
                      onPressed: openHero,
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFF5F5F7),
                        foregroundColor: const Color(0xFF111114),
                        padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(Icons.play_arrow_rounded, size: 24),
                      label: Text(
                        hero.isSeries ? 'Ver Episódios' : 'Ver Detalhes',
                        style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                    ),
                    const SizedBox(width: 12),
                    _HeroCircleButton(
                      icon: isFav ? Icons.check_rounded : Icons.add_rounded,
                      tooltip: isFav ? 'Nos Favoritos' : 'Adicionar aos Favoritos',
                      onTap: () => ref.read(appStateProvider.notifier).toggleFavorite(hero.id),
                    ),
                    if (pool.length > 1) ...[
                      const SizedBox(width: 10),
                      _HeroCircleButton(
                        icon: Icons.chevron_left_rounded,
                        tooltip: 'Destaque Anterior',
                        onTap: () => setState(
                          () => _heroIndex = (_heroIndex - 1 + pool.length) % pool.length,
                        ),
                      ),
                      const SizedBox(width: 10),
                      _HeroCircleButton(
                        icon: Icons.chevron_right_rounded,
                        tooltip: 'Próximo Destaque',
                        onTap: () => setState(() => _heroIndex = (_heroIndex + 1) % pool.length),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          if (pool.length > 1)
            Positioned(
              left: 0,
              right: 0,
              bottom: 16,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (int i = 0; i < pool.length; i++)
                    GestureDetector(
                      onTap: () => setState(() => _heroIndex = i),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        width: i == (_heroIndex % pool.length) ? 18 : 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: i == (_heroIndex % pool.length)
                              ? Colors.white
                              : Colors.white38,
                          borderRadius: BorderRadius.circular(99),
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

  Widget _buildFavoritesView(AppState appState) {
    final favoriteIds = appState.activeUser.favoriteIds.toSet();
    final favoriteItems = appState.visibleItems.where((item) => favoriteIds.contains(item.id)).toList();
    final favoriteSeries = appState.visibleSeries.where((show) => favoriteIds.contains(show.id)).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(26, 42, 42, 64),
      children: [
        Row(
          children: [
            const Icon(Icons.favorite_rounded, color: AppleTvColors.accentBlue, size: 24),
            const SizedBox(width: 12),
            const Expanded(child: Text('Favoritos', style: TextStyle(fontSize: 34, fontWeight: FontWeight.w800, letterSpacing: -0.8))),
            Text('${favoriteItems.length + favoriteSeries.length} itens', style: const TextStyle(color: Colors.white54)),
          ],
        ),
        const SizedBox(height: 8),
        const Text('Tudo que você guardou para assistir depois.', style: TextStyle(color: Colors.white60)),
        const SizedBox(height: 28),
        if (favoriteItems.isEmpty && favoriteSeries.isEmpty)
          Container(
            padding: const EdgeInsets.all(26),
            decoration: BoxDecoration(
              color: const Color(0xFF15131B),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0x337F55C8)),
            ),
            child: const Row(
              children: [
                Icon(Icons.bookmark_add_outlined, color: Color(0xFFB58BFF), size: 30),
                SizedBox(width: 14),
                Expanded(child: Text('Sua lista está vazia. Use o botão de coração nos detalhes para salvar filmes, séries e canais.', style: TextStyle(color: Colors.white70, height: 1.4))),
              ],
            ),
          ),
        if (favoriteItems.isNotEmpty) ...[
          const Text('Filmes e canais', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
          const SizedBox(height: 14),
          SizedBox(
            height: 230,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: favoriteItems.length,
              separatorBuilder: (_, __) => const SizedBox(width: 16),
              itemBuilder: (_, index) {
                final item = favoriteItems[index];
                final portrait = item.contentType != MediaContentType.live;
                return AppleTvFocusCard(
                  item: item,
                  width: portrait ? 148 : 238,
                  height: portrait ? 210 : 134,
                  isPortraitPoster: portrait,
                  isFavorite: true,
                  onSelect: () => _openItemSmart(item),
                );
              },
            ),
          ),
        ],
        if (favoriteSeries.isNotEmpty) ...[
          const SizedBox(height: 28),
          const Text('Séries', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
          const SizedBox(height: 14),
          SizedBox(
            height: 232,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: favoriteSeries.length,
              separatorBuilder: (_, __) => const SizedBox(width: 16),
              itemBuilder: (_, index) {
                final show = favoriteSeries[index];
                return AppleTvFocusCard(
                  item: IptvItem(
                    id: show.id,
                    title: show.title,
                    streamUrl: '',
                    groupTitle: '${show.seasons.length} temporadas • ${show.groupTitle}',
                    contentType: MediaContentType.series,
                    logoUrl: show.posterUrl,
                    backdropUrl: show.backdropUrl,
                    qualityBadges: show.qualityBadges,
                  ),
                  width: 148,
                  height: 214,
                  isPortraitPoster: true,
                  isFavorite: true,
                  onSelect: () => _openSeries(show),
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSportsCenterView(AppState appState) {
    final sportsPattern = RegExp(
      r'\b(esporte|sports?|futebol|sportv|espn|premiere|combate|ufc|nba|nfl|formula ?1|luta)\b',
      caseSensitive: false,
    );
    final channels = appState.visibleItems.where((item) =>
        item.contentType == MediaContentType.live &&
        sportsPattern.hasMatch('${item.title} ${item.groupTitle}')).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(26, 36, 42, 64),
      children: [
        Container(
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: const LinearGradient(
              colors: [Color(0xFF271A3D), Color(0xFF17131F), Color(0xFF101116)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            border: Border.all(color: const Color(0x337F55C8)),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('NEXO • ESPORTES', style: TextStyle(color: Color(0xFFB58BFF), fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1.8)),
              SizedBox(height: 10),
              Text('A emoção acontece ao vivo.', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: -0.6)),
              SizedBox(height: 6),
              Text('Acesse os canais esportivos da sua lista e confira a programação atual.', style: TextStyle(color: Colors.white60)),
            ],
          ),
        ),
        const SizedBox(height: 30),
        Row(
          children: [
            const Expanded(child: Text('Canais esportivos', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
            Text('${channels.length} encontrados', style: const TextStyle(color: Colors.white54)),
          ],
        ),
        const SizedBox(height: 14),
        if (channels.isEmpty)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(color: const Color(0xFF15131B), borderRadius: BorderRadius.circular(18)),
            child: const Text('Não encontramos canais esportivos nesta lista. Adicione uma fonte IPTV ou abra TV ao vivo para explorar todos os canais.', style: TextStyle(color: Colors.white70, height: 1.4)),
          )
        else
          SizedBox(
            height: 188,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: channels.length,
              separatorBuilder: (_, __) => const SizedBox(width: 14),
              itemBuilder: (_, index) {
                final channel = channels[index];
                return TvFocusable(
                  borderRadius: 18,
                  focusScale: 1.035,
                  onActivate: () => _openPlayer(channel),
                  builder: (_, focused) => AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: 286,
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      gradient: LinearGradient(
                        colors: focused
                            ? const [Color(0xFF633F9A), Color(0xFF33204E)]
                            : const [Color(0xFF20182B), Color(0xFF15131B)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      border: Border.all(color: focused ? Colors.white : const Color(0x337F55C8), width: focused ? 2 : 1),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          const Icon(Icons.sensors_rounded, color: Color(0xFFFF5263), size: 17),
                          const SizedBox(width: 7),
                          const Text('AO VIVO', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.0)),
                          const Spacer(),
                          Icon(Icons.sports_soccer_rounded, color: focused ? Colors.white : const Color(0xFFB58BFF)),
                        ]),
                        const Spacer(),
                        Text(channel.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 5),
                        Text(channel.groupTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white60)),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _buildSeriesCatalogView(AppState appState) {
    final leftPad = _sidebarOpen ? 206.0 : 38.0;
    final byGroup = <String, List<SeriesShow>>{};
    for (final s in appState.visibleSeries) {
      byGroup.putIfAbsent(s.groupTitle, () => []).add(s);
    }

    return ListView(
      padding: EdgeInsets.fromLTRB(leftPad, 44, 48, 64),
      children: [
        const Text(
          'Séries',
          style: TextStyle(fontSize: 40, fontWeight: FontWeight.w800, letterSpacing: -1.0),
        ),
        const SizedBox(height: 24),
        for (final entry in byGroup.entries) ...[
          Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 14),
            child: Text(entry.key, style: Theme.of(context).textTheme.headlineMedium),
          ),
          SizedBox(
            height: 184,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: entry.value.length,
              separatorBuilder: (_, __) => const SizedBox(width: 16),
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
                    backdropUrl: show.backdropUrl,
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

  /// Tela de Ajustes no layout split-screen do Apple TV+ (video 04:19 & 14:38)
  Widget _buildAppleTvSettingsView(AppState appState) {
    final s = appState.avSettings;
    final notifier = ref.read(appStateProvider.notifier);

    return Row(
      children: [
        // Coluna esquerda: marca d'água sutil de engrenagem + resumo
        Expanded(
          flex: 4,
          child: Container(
            color: const Color(0xFF0E0F12),
            padding: const EdgeInsets.all(48),
            child: const Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.settings_rounded, size: 170, color: Color(0x1CFFFFFF)),
                SizedBox(height: 24),
                Text(
                  'Ajustes do Nexo TV',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                ),
                SizedBox(height: 10),
                Text(
                  'Configure motor de vídeo 4K/HDR, passthrough de áudio 5.1/7.1/Atmos, armazenamento externo DVR e sincronização em nuvem.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Color(0x88FFFFFF), height: 1.45),
                ),
              ],
            ),
          ),
        ),
        // Coluna direita: linhas limpas estilo tvOS
        Expanded(
          flex: 6,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(36, 48, 48, 56),
            children: [
              _AppleSettingRow(
                title: 'Contas e Perfis',
                valueText: appState.activeUser.name,
                onTap: _openProfiles,
              ),
              _AppleSettingRow(
                title: 'Gerenciar Listas IPTV (Adicionar / Editar / Excluir / Atualizar)',
                valueText: '${appState.profiles.length} lista(s)',
                onTap: _showManagePlaylistsDialog,
              ),
              _AppleSettingRow(
                title: 'Atualização Automática das Listas IPTV',
                valueText: switch (s.autoUpdateInterval) {
                  'daily' => 'Diariamente',
                  'weekly' => 'Semanalmente',
                  'monthly' => 'Mensalmente',
                  _ => 'Somente Manual',
                },
                onTap: () {
                  const order = ['manual', 'daily', 'weekly', 'monthly'];
                  final next = order[(order.indexOf(s.autoUpdateInterval) + 1) % order.length];
                  notifier.updateAvSettings(s.copyWith(autoUpdateInterval: next));
                },
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(6, 22, 6, 10),
                child: Text(
                  'ÁUDIO E VÍDEO',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                    color: Color(0x80FFFFFF),
                  ),
                ),
              ),
              _AppleSettingSwitchRow(
                title: 'Modo TV / Big Picture (tela cheia, controle prioritário e mouse disponível)',
                value: ref.watch(consoleInputProvider).bigPictureMode,
                onChanged: (v) async {
                  await ref.read(consoleInputProvider.notifier).setBigPictureMode(v);
                  await notifier.updateAvSettings(s.copyWith(bigPictureMode: v));
                },
              ),
              _AppleSettingSwitchRow(
                title: 'Gravação Automática ao Vivo (Timeshift — pausar e voltar canais)',
                value: s.enableLiveTimeshift,
                onChanged: (v) => notifier.updateAvSettings(s.copyWith(enableLiveTimeshift: v)),
              ),
              if (Platform.isWindows)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Text(
                    'No Windows, a saída de vídeo usa a GPU e a decodificação D3D11 é automática, com fallback seguro para software quando necessário.',
                    style: TextStyle(color: Color(0xB3FFFFFF), fontSize: 13),
                  ),
                )
              else
                _AppleSettingSwitchRow(
                  title: 'Decodificação por Hardware (GPU 4K/HDR)',
                  value: s.preferHardwareDecoding,
                  onChanged: (v) => notifier.updateAvSettings(
                    s.copyWith(preferHardwareDecoding: v),
                  ),
                ),
              _AppleSettingSwitchRow(
                title: 'HDMI / SPDIF Audio Passthrough (Atmos / DTS-HD)',
                value: s.audioPassthrough,
                onChanged: (v) => notifier.updateAvSettings(s.copyWith(audioPassthrough: v)),
              ),
              _AppleSettingSwitchRow(
                title: 'Match Content Frame Rate (Android TV 14)',
                value: s.matchContentFrameRate,
                onChanged: (v) => notifier.updateAvSettings(s.copyWith(matchContentFrameRate: v)),
              ),
              _AppleSettingSwitchRow(
                title: 'Dolby Vision & HDR10+',
                value: s.enableDolbyVision,
                onChanged: (v) => notifier.updateAvSettings(s.copyWith(enableDolbyVision: v)),
              ),
              _AppleSettingRow(
                title: 'Pasta para downloads de filmes e séries',
                valueText: s.videoDownloadDirectory.isEmpty
                    ? (Platform.isWindows ? 'Downloads do Windows (padrão)' : 'Pasta Nexo TV (padrão)')
                    : s.videoDownloadDirectory,
                onTap: () async {
                  try {
                    final selected = await FilePicker.platform.getDirectoryPath(
                      dialogTitle: 'Escolha a pasta para downloads do Nexo TV',
                    );
                    if (selected != null && selected.trim().isNotEmpty && mounted) {
                      await notifier.updateAvSettings(
                        s.copyWith(videoDownloadDirectory: selected.trim()),
                      );
                    }
                  } catch (error) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Não foi possível selecionar a pasta: $error')),
                      );
                    }
                  }
                },
              ),
              StorageAndBackupPanel(
                onRestored: () => ref.invalidate(appStateProvider),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ShelfHeader extends StatelessWidget {
  final String title;
  final double leftPad;
  final VoidCallback? onTap;
  final VoidCallback? onMoveLeft;

  const _ShelfHeader(this.title, this.leftPad, {this.onTap, this.onMoveLeft});

  @override
  Widget build(BuildContext context) {
    if (onTap == null) {
      return Padding(
        padding: EdgeInsets.fromLTRB(leftPad, 18, 48, 6),
        child: Row(
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
                color: Color(0xFFF5F5F7),
              ),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.chevron_right_rounded, size: 19, color: Color(0x80FFFFFF)),
          ],
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(leftPad, 18, 48, 6),
      child: Align(
        alignment: Alignment.centerLeft,
        child: TvFocusable(
          borderRadius: 10,
          focusScale: 1.03,
          onActivate: onTap!,
          onMoveLeft: onMoveLeft,
          builder: (_, focused) => AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: focused ? const Color(0xFFF5F5F7) : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                    color: focused ? const Color(0xFF111114) : const Color(0xFFF5F5F7),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  'Ver todos',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: focused ? const Color(0xAA111114) : Colors.white54,
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 19,
                  color: focused ? const Color(0xFF111114) : const Color(0x80FFFFFF),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HeroCircleButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _HeroCircleButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: TvFocusable(
        borderRadius: 999,
        focusScale: 1.1,
        onActivate: onTap,
        builder: (_, focused) => ClipOval(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
            child: Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: focused ? const Color(0xFFF5F5F7) : Colors.white.withOpacity(0.18),
                shape: BoxShape.circle,
                border: Border.all(color: focused ? Colors.white : Colors.white24),
              ),
              child: Icon(
                icon,
                color: focused ? const Color(0xFF111114) : Colors.white,
                size: 22,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CategoryGradientCard extends StatelessWidget {
  final String title;
  final List<Color> colors;
  final VoidCallback onTap;

  const _CategoryGradientCard({
    required this.title,
    required this.colors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      borderRadius: 18,
      focusScale: 1.05,
      onActivate: onTap,
      builder: (_, focused) => Container(
        width: 196,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: colors,
          ),
        ),
        alignment: Alignment.bottomLeft,
        child: Text(
          title,
          style: const TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w800,
            height: 1.15,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}

class _AppleSettingRow extends StatelessWidget {
  final String title;
  final String valueText;
  final VoidCallback onTap;

  const _AppleSettingRow({
    required this.title,
    required this.valueText,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TvFocusable(
        borderRadius: 13,
        focusScale: 1.02,
        onActivate: onTap,
        builder: (_, focused) => AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
          decoration: BoxDecoration(
            color: focused ? const Color(0xFFF5F5F7) : const Color(0xFF1C1C1E),
            borderRadius: BorderRadius.circular(13),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: focused ? const Color(0xFF111114) : Colors.white,
                  ),
                ),
              ),
              SizedBox(
                width: 220,
                child: Text(
                  valueText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    color: focused ? const Color(0x99111114) : const Color(0x99FFFFFF),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                Icons.chevron_right_rounded,
                color: focused ? const Color(0xFF111114) : const Color(0x66FFFFFF),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AppleSettingSwitchRow extends StatelessWidget {
  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _AppleSettingSwitchRow({
    required this.title,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TvFocusable(
        borderRadius: 13,
        focusScale: 1.02,
        onActivate: () => onChanged(!value),
        builder: (_, focused) => AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          decoration: BoxDecoration(
            color: focused ? const Color(0xFFF5F5F7) : const Color(0xFF1C1C1E),
            borderRadius: BorderRadius.circular(13),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: focused ? const Color(0xFF111114) : Colors.white,
                  ),
                ),
              ),
              IgnorePointer(
                child: Switch(value: value, onChanged: (_) {}),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


class _HeroShowcaseEntry {
  final String id;
  final String title;
  final String groupTitle;
  final String? backdropUrl;
  final String? synopsis;
  final List<String> qualityBadges;
  final bool isSeries;
  final IptvItem? movieItem;
  final SeriesShow? seriesShow;

  const _HeroShowcaseEntry({
    required this.id,
    required this.title,
    required this.groupTitle,
    required this.isSeries,
    this.backdropUrl,
    this.synopsis,
    this.qualityBadges = const [],
    this.movieItem,
    this.seriesShow,
  });
}
