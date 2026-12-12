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
  String _favoriteFilter = 'Todos';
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

  Future<void> _createFavoriteCollection() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF18181B),
        title: const Text('Nova lista'),
        content: SizedBox(
          width: 380,
          child: TextField(
            controller: controller,
            autofocus: true,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(labelText: 'Nome da lista'),
            onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('Criar')),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.trim().isEmpty || !mounted) return;
    final cleanName = name.trim();
    final existingNames = ref.read(appStateProvider).activeUser.favoriteCollections.keys;
    if (const {'todos', 'filmes', 'séries'}.contains(cleanName.toLowerCase()) ||
        existingNames.any((value) => value.toLowerCase() == cleanName.toLowerCase())) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Escolha um nome diferente para esta lista.')),
      );
      return;
    }
    await ref.read(appStateProvider.notifier).createFavoriteCollection(cleanName);
    if (mounted) setState(() => _favoriteFilter = cleanName);
  }

  Future<void> _editFavoriteCollections(String itemId) async {
    final collections = ref.read(appStateProvider).activeUser.favoriteCollections;
    if (collections.isEmpty) {
      await _createFavoriteCollection();
      final newCollection = _favoriteFilter;
      if (newCollection != 'Todos' && mounted) {
        await ref.read(appStateProvider.notifier).setFavoriteCollectionMembership(
          collection: newCollection,
          itemId: itemId,
          included: true,
        );
      }
      return;
    }
    final selected = collections.entries
        .where((entry) => entry.value.contains(itemId))
        .map((entry) => entry.key)
        .toSet();
    final result = await showDialog<Set<String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF18181B),
          title: const Text('Adicionar a listas'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final name in collections.keys)
                    CheckboxListTile(
                      value: selected.contains(name),
                      title: Text(name),
                      activeColor: const Color(0xFFB58BFF),
                      onChanged: (value) => setDialogState(() {
                        if (value == true) {
                          selected.add(name);
                        } else {
                          selected.remove(name);
                        }
                      }),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, selected), child: const Text('Salvar')),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    final notifier = ref.read(appStateProvider.notifier);
    for (final name in collections.keys) {
      await notifier.setFavoriteCollectionMembership(
        collection: name,
        itemId: itemId,
        included: result.contains(name),
      );
    }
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

    // Coleções adicionais vêm somente de grupos realmente presentes na fonte IPTV.
    // Isso permite reproduzir as prateleiras temáticas das referências sem inventar
    // provedores, gêneros ou títulos que a playlist não forneceu.
    final collectionShelves = <String, List<IptvItem>>{};
    for (final item in allMovies) {
      final label = item.groupTitle.trim();
      if (label.isEmpty || _isReleaseLabel(label, item.title) || isTopGroup(label)) continue;
      (collectionShelves[label] ??= <IptvItem>[]).add(item);
    }
    final collectionSeries = <String, List<SeriesShow>>{};
    for (final show in allSeries) {
      final label = show.groupTitle.trim();
      if (label.isEmpty || _isReleaseLabel(label, show.title) || isTopGroup(label)) continue;
      (collectionSeries[label] ??= <SeriesShow>[]).add(show);
    }
    final collectionLabels = <String>{...collectionShelves.keys, ...collectionSeries.keys}
        .where((label) => (collectionShelves[label]?.length ?? 0) + (collectionSeries[label]?.length ?? 0) >= 4)
        .toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    // Os atalhos da Home apontam para grupos reais da playlist, não para uma
    // categoria sintética de Lançamentos.
    final movieReleasesGroupKey =
        _findReleaseGroupKey(allMovies.map((movie) => movie.groupTitle));
    final seriesReleasesGroupKey =
        _findReleaseGroupKey(allSeries.map((series) => series.groupTitle));

    // 2. TOP 10 REAL: procura grupo de ranking/mais vistos na lista IPTV (ex: Top 10, Mais Assistidos, Em Alta);
    //    se não houver grupo dedicado, ranqueia pela maior nota (rating) + mais recentes!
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

        // Prateleiras por coleção/categoria da lista, com navegação para o grupo original.
        for (final label in collectionLabels.take(12)) ...[
          _ShelfHeader(
            label,
            leftPad,
            onTap: () => setState(() {
              _initialCategoryGroup = label;
              _tabIndex = (collectionShelves[label]?.isNotEmpty ?? false) ? 2 : 3;
            }),
            onMoveLeft: () => _sidebarActiveFocusNode.requestFocus(),
          ),
          SizedBox(
            height: 236,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.fromLTRB(leftPad, 8, 48, 12),
              itemCount: (collectionShelves[label]?.length ?? 0) + (collectionSeries[label]?.length ?? 0),
              separatorBuilder: (_, __) => const SizedBox(width: 16),
              itemBuilder: (_, index) {
                final movies = collectionShelves[label] ?? const <IptvItem>[];
                if (index < movies.length) {
                  final item = movies[index];
                  return AppleTvFocusCard(
                    onMoveLeft: index == 0 ? () => _sidebarActiveFocusNode.requestFocus() : null,
                    item: item,
                    width: 148,
                    height: 214,
                    isPortraitPoster: true,
                    isFavorite: appState.activeUser.favoriteIds.contains(item.id),
                    onSelect: () => _openItemSmart(item),
                  );
                }
                final show = (collectionSeries[label] ?? const <SeriesShow>[])[index - movies.length];
                return AppleTvFocusCard(
                  onMoveLeft: index == 0 ? () => _sidebarActiveFocusNode.requestFocus() : null,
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
                  width: 148,
                  height: 214,
                  isPortraitPoster: true,
                  isFavorite: appState.activeUser.favoriteIds.contains(show.id),
                  onSelect: () => _openSeries(show),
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
    final allFavoriteItems = appState.visibleItems
        .where((item) => favoriteIds.contains(item.id))
        .toList();
    final allFavoriteSeries = appState.visibleSeries
        .where((show) => favoriteIds.contains(show.id))
        .toList();
    final allIds = <String>{
      ...allFavoriteItems.map((item) => item.id),
      ...allFavoriteSeries.map((show) => show.id),
    };
    final customIds = appState.activeUser.favoriteCollections[_favoriteFilter]?.toSet();
    final filterIds = customIds ?? allIds;
    final filterIsMovie = _favoriteFilter == 'Filmes';
    final filterIsSeries = _favoriteFilter == 'Séries';
    final favoriteItems = allFavoriteItems.where((item) {
      if (filterIsSeries) return false;
      if (filterIsMovie && item.contentType == MediaContentType.live) return false;
      return filterIds.contains(item.id);
    }).toList();
    final favoriteSeries = filterIsMovie
        ? <SeriesShow>[]
        : allFavoriteSeries.where((show) => filterIds.contains(show.id)).toList();
    final filterNames = ['Todos', 'Filmes', 'Séries', ...appState.activeUser.favoriteCollections.keys];

    Widget filterChip(String name) {
      final selected = _favoriteFilter == name;
      return TvFocusable(
        borderRadius: 10,
        focusScale: 1.04,
        onActivate: () => setState(() => _favoriteFilter = name),
        builder: (_, focused) => AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
          decoration: BoxDecoration(
            color: focused || selected ? const Color(0xFF30233F) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: focused || selected ? const Color(0xFFB58BFF) : const Color(0x33222228)),
          ),
          child: Text(name, style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: focused || selected ? const Color(0xFFCAA5FF) : Colors.white70,
          )),
        ),
      );
    }

    Widget favoriteCard({
      required IptvItem item,
      required double width,
      required double height,
      required bool portrait,
      required VoidCallback onSelect,
    }) {
      return SizedBox(
        width: width,
        height: height + 10,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            AppleTvFocusCard(
              item: item,
              width: width,
              height: height,
              isPortraitPoster: portrait,
              isFavorite: true,
              onSelect: onSelect,
            ),
            Positioned(
              top: 5,
              right: 5,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _FavoriteOverlayButton(
                    icon: Icons.playlist_add_rounded,
                    tooltip: 'Adicionar a uma lista',
                    onActivate: () => _editFavoriteCollections(item.id),
                  ),
                  _FavoriteOverlayButton(
                    icon: Icons.close_rounded,
                    tooltip: 'Remover dos favoritos',
                    onActivate: () => ref.read(appStateProvider.notifier).toggleFavorite(item.id),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(26, 34, 42, 64),
      children: [
        Row(
          children: [
            const Icon(Icons.favorite_rounded, color: Color(0xFFB58BFF), size: 24),
            const SizedBox(width: 12),
            const Expanded(child: Text('Favoritos', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800, letterSpacing: -0.8))),
            Text('${favoriteItems.length + favoriteSeries.length} itens', style: const TextStyle(color: Colors.white54)),
          ],
        ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final name in filterNames) filterChip(name),
            TvFocusable(
              borderRadius: 10,
              focusScale: 1.04,
              onActivate: _createFavoriteCollection,
              builder: (_, focused) => Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                decoration: BoxDecoration(
                  color: focused ? Colors.white : const Color(0xFF111113),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: focused ? Colors.white : const Color(0x33222228)),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.add_rounded, size: 17, color: focused ? const Color(0xFF111114) : Colors.white),
                  const SizedBox(width: 5),
                  Text('Nova lista', style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: focused ? const Color(0xFF111114) : Colors.white,
                  )),
                ]),
              ),
            ),
            if (appState.activeUser.favoriteCollections.containsKey(_favoriteFilter))
              TvFocusable(
                borderRadius: 10,
                focusScale: 1.04,
                onActivate: () async {
                  final confirmed = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      backgroundColor: const Color(0xFF18181B),
                      title: const Text('Excluir lista?'),
                      content: Text('“$_favoriteFilter” será removida. Os favoritos não serão apagados.'),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
                        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Excluir')),
                      ],
                    ),
                  );
                  if (confirmed == true && mounted) {
                    await ref.read(appStateProvider.notifier).deleteFavoriteCollection(_favoriteFilter);
                    setState(() => _favoriteFilter = 'Todos');
                  }
                },
                builder: (_, focused) => Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  decoration: BoxDecoration(
                    color: focused ? const Color(0xFF4A1E24) : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0x66FF5C5C)),
                  ),
                  child: const Text('Excluir lista', style: TextStyle(fontSize: 12, color: Color(0xFFFF7777))),
                ),
              ),
          ],
        ),
        const SizedBox(height: 22),
        if (favoriteItems.isEmpty && favoriteSeries.isEmpty)
          Container(
            padding: const EdgeInsets.all(26),
            decoration: BoxDecoration(
              color: const Color(0xFF15131B),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: const Color(0x337F55C8)),
            ),
            child: Row(children: [
              const Icon(Icons.bookmark_add_outlined, color: Color(0xFFB58BFF), size: 30),
              const SizedBox(width: 14),
              Expanded(child: Text(
                _favoriteFilter == 'Todos'
                    ? 'Sua lista está vazia. Use o coração nos detalhes para salvar filmes, séries e canais.'
                    : 'Ainda não há itens nesta lista. Use o botão de lista nos cards para adicionar favoritos.',
                style: const TextStyle(color: Colors.white70, height: 1.4),
              )),
            ]),
          ),
        if (favoriteItems.isNotEmpty) ...[
          Text(filterIsMovie ? 'Filmes' : 'Filmes e canais', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 14),
          SizedBox(
            height: 244,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: favoriteItems.length,
              separatorBuilder: (_, __) => const SizedBox(width: 16),
              itemBuilder: (_, index) {
                final item = favoriteItems[index];
                final portrait = item.contentType != MediaContentType.live;
                return favoriteCard(
                  item: item,
                  width: portrait ? 148 : 238,
                  height: portrait ? 210 : 134,
                  portrait: portrait,
                  onSelect: () => _openItemSmart(item),
                );
              },
            ),
          ),
        ],
        if (favoriteSeries.isNotEmpty) ...[
          const SizedBox(height: 24),
          const Text('Séries', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 14),
          SizedBox(
            height: 244,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: favoriteSeries.length,
              separatorBuilder: (_, __) => const SizedBox(width: 16),
              itemBuilder: (_, index) {
                final show = favoriteSeries[index];
                final item = IptvItem(
                  id: show.id,
                  title: show.title,
                  streamUrl: '',
                  groupTitle: '${show.seasons.length} temporadas • ${show.groupTitle}',
                  contentType: MediaContentType.series,
                  logoUrl: show.posterUrl,
                  backdropUrl: show.backdropUrl,
                  qualityBadges: show.qualityBadges,
                );
                return favoriteCard(
                  item: item,
                  width: 148,
                  height: 214,
                  portrait: true,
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
    final sportPatterns = <String, RegExp>{
      'Futebol': RegExp(r'\b(futebol|soccer|sportv|espn|premiere|brasileir|libertadores|champions)\b', caseSensitive: false),
      'Lutas': RegExp(r'\b(luta|combate|ufc|mma|boxe|boxing)\b', caseSensitive: false),
      'Basquete': RegExp(r'\b(basquete|basketball|nba|wnba)\b', caseSensitive: false),
      'Automobilismo': RegExp(r'\b(formula ?1|f1|motogp|automobil|nascar|rally)\b', caseSensitive: false),
    };
    final selectedPatterns = appState.avSettings.preferredSports
        .map((sport) => sportPatterns[sport])
        .whereType<RegExp>()
        .toList();
    final channels = appState.visibleItems.where((item) =>
        item.contentType == MediaContentType.live &&
        selectedPatterns.any((pattern) => pattern.hasMatch('${item.title} ${item.groupTitle}'))).toList();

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

  Future<void> _manageSourceExclusions(PlaylistProfile profile) async {
    final appState = ref.read(appStateProvider);
    final onlySource = appState.profiles.length == 1;
    final groups = <String>{
      ...appState.items
          .where((item) => item.sourceProfileId == profile.id ||
              (onlySource && item.sourceProfileId == null))
          .map((item) => item.groupTitle.trim())
          .where((group) => group.isNotEmpty),
      ...appState.seriesShows
          .where((show) => show.sourceProfileId == profile.id ||
              (onlySource && show.sourceProfileId == null))
          .map((show) => show.groupTitle.trim())
          .where((group) => group.isNotEmpty),
    }.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final selected = profile.excludedCategories.toSet();
    final result = await showDialog<Set<String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, updateDialog) => AlertDialog(
          backgroundColor: const Color(0xFF18181B),
          title: Text('Categorias excluídas · ${profile.name}'),
          content: SizedBox(
            width: 440,
            height: 420,
            child: groups.isEmpty
                ? const Center(child: Text('Esta fonte ainda não tem categorias.'))
                : ListView.builder(
                    itemCount: groups.length,
                    itemBuilder: (_, index) {
                      final group = groups[index];
                      return CheckboxListTile(
                        value: selected.contains(group),
                        title: Text(group, maxLines: 1, overflow: TextOverflow.ellipsis),
                        activeColor: const Color(0xFFB58BFF),
                        onChanged: (value) => updateDialog(() {
                          if (value == true) {
                            selected.add(group);
                          } else {
                            selected.remove(group);
                          }
                        }),
                      );
                    },
                  ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, selected), child: const Text('Salvar')),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    await ref.read(appStateProvider.notifier).updatePlaylistProfile(PlaylistProfile(
      id: profile.id,
      name: profile.name,
      type: profile.type,
      url: profile.url,
      username: profile.username,
      password: profile.password,
      epgUrl: profile.epgUrl,
      lastUpdatedIso: profile.lastUpdatedIso,
      excludedCategories: result.toList()..sort(),
    ));
  }

  /// Preferências e fontes no layout vertical da referência de conta e ajustes.
  Widget _buildAppleTvSettingsView(AppState appState) {
    final settings = appState.avSettings;
    final notifier = ref.read(appStateProvider.notifier);

    Widget heading(String title, {String? subtitle}) => Padding(
          padding: const EdgeInsets.fromLTRB(2, 20, 2, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              if (subtitle != null) ...[
                const SizedBox(height: 4),
                Text(subtitle, style: const TextStyle(color: Colors.white54, fontSize: 12.5)),
              ],
            ],
          ),
        );

    Widget integerChoiceRow({
      required String title,
      required String subtitle,
      required int value,
      required List<int> values,
      required List<String> labels,
      required ValueChanged<int> onSelected,
    }) => Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF111113),
            borderRadius: BorderRadius.circular(13),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 3),
              Text(subtitle, style: const TextStyle(color: Colors.white54, fontSize: 11.5)),
              const SizedBox(height: 10),
              Row(
                children: [
                  for (var index = 0; index < values.length; index++)
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(right: index == values.length - 1 ? 0 : 4),
                        child: TvFocusable(
                          borderRadius: 9,
                          focusScale: 1.02,
                          onActivate: () => onSelected(values[index]),
                          builder: (_, focused) {
                            final active = focused || value == values[index];
                            return AnimatedContainer(
                              duration: const Duration(milliseconds: 120),
                              alignment: Alignment.center,
                              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                              decoration: BoxDecoration(
                                color: active ? const Color(0xFFB58BFF) : Colors.black,
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(color: active ? const Color(0xFFB58BFF) : Colors.white10),
                              ),
                              child: Text(labels[index], style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: active ? const Color(0xFF160E20) : Colors.white,
                              )),
                            );
                          },
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );

    Widget sourceCard(PlaylistProfile profile) {
      final onlySource = appState.profiles.length == 1;
      final sourceItems = appState.items
          .where((item) => item.sourceProfileId == profile.id ||
              (onlySource && item.sourceProfileId == null))
          .toList();
      final sourceSeries = appState.seriesShows
          .where((show) => show.sourceProfileId == profile.id ||
              (onlySource && show.sourceProfileId == null))
          .toList();
      final sourceChannels = sourceItems
          .where((item) => item.contentType == MediaContentType.live)
          .length;
      final sourceMovies = sourceItems
          .where((item) => item.contentType == MediaContentType.movie)
          .length;

      Widget stat(String label, int value) => Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Text('$value $label', style: const TextStyle(fontSize: 12.5, color: Colors.white70)),
          );

      return Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFF09090B),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0x33222228)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: const Color(0x332B1242),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.apps_rounded, color: Color(0xFFB58BFF)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(profile.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 3),
                      Text('Tipo: ${profile.type.toUpperCase()}',
                          style: const TextStyle(color: Colors.white54, fontSize: 12)),
                    ],
                  ),
                ),
                Wrap(
                  spacing: 6,
                  children: [
                    _SourceActionButton(
                      icon: Icons.refresh_rounded,
                      label: 'Atualizar',
                      onPressed: () => notifier.reloadSavedPlaylist(profile),
                    ),
                    _SourceActionButton(
                      icon: Icons.tune_rounded,
                      label: 'Gerenciar',
                      onPressed: _showManagePlaylistsDialog,
                    ),
                    _SourceActionButton(
                      icon: Icons.filter_alt_off_rounded,
                      label: 'Exclusões',
                      onPressed: () => _manageSourceExclusions(profile),
                    ),
                    if ((profile.epgUrl ?? '').trim().isNotEmpty)
                      _SourceActionButton(
                        icon: Icons.view_timeline_rounded,
                        label: 'EPG',
                        onPressed: () => notifier.loadEpgFromUrl(profile.epgUrl!.trim()),
                      ),
                    _SourceActionButton(
                      icon: Icons.delete_outline_rounded,
                      label: 'Excluir',
                      destructive: true,
                      onPressed: () async {
                        final confirmed = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            backgroundColor: const Color(0xFF18181B),
                            title: const Text('Excluir fonte?'),
                            content: Text('A fonte “${profile.name}” será removida deste aparelho.'),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
                              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Excluir')),
                            ],
                          ),
                        );
                        if (confirmed == true && mounted) {
                          await notifier.deletePlaylistProfile(profile.id);
                        }
                      },
                    ),
                  ],
                ),
              ],
            ),
            const Divider(height: 22, color: Color(0x33222228)),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Biblioteca', style: TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      stat('canais', sourceChannels),
                      stat('filmes', sourceMovies),
                      stat('séries', sourceSeries.length),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Fonte', style: TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      Text(profile.lastUpdatedIso == null
                          ? 'Ainda não atualizada'
                          : 'Última atualização: ${profile.lastUpdatedIso}',
                          style: const TextStyle(fontSize: 12, color: Colors.white70)),
                      const SizedBox(height: 4),
                      Text(profile.epgUrl?.isNotEmpty == true ? 'EPG configurado' : 'Sem EPG configurado',
                          style: const TextStyle(fontSize: 12, color: Colors.white54)),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 24, 34, 56),
      children: [
        const Text('Ajustes', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: -0.6)),
        const SizedBox(height: 4),
        const Text('Conta, reprodução e fontes de mídia.', style: TextStyle(color: Colors.white54)),
        heading('Conta e perfis'),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF111113),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0x22222228)),
          ),
          child: Row(
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: Color(appState.activeUser.colorValue),
                child: Text(appState.activeUser.name.isEmpty ? 'N' : appState.activeUser.name[0].toUpperCase()),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(appState.activeUser.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                    Text('${appState.userProfiles.length} perfil(is)', style: const TextStyle(fontSize: 12, color: Colors.white54)),
                  ],
                ),
              ),
              FilledButton.tonalIcon(
                onPressed: _openProfiles,
                icon: const Icon(Icons.people_alt_outlined, size: 18),
                label: const Text('Gerenciar perfis'),
              ),
            ],
          ),
        ),
        heading('Reprodução', subtitle: 'Ajuste o comportamento de áudio e vídeo neste aparelho.'),
        _AppleSettingSwitchRow(
          title: 'Modo TV / Big Picture',
          value: ref.watch(consoleInputProvider).bigPictureMode,
          onChanged: (value) async {
            await ref.read(consoleInputProvider.notifier).setBigPictureMode(value);
            await notifier.updateAvSettings(settings.copyWith(bigPictureMode: value));
          },
        ),
        _AppleSettingSwitchRow(
          title: 'Timeshift — pausar e voltar TV ao vivo',
          value: settings.enableLiveTimeshift,
          onChanged: (value) => notifier.updateAvSettings(settings.copyWith(enableLiveTimeshift: value)),
        ),
        _AppleSettingRow(
          title: 'Idioma preferido do áudio',
          valueText: settings.preferredAudioLanguage,
          onTap: () {
            const options = ['Automático', 'Português (BR)', 'Inglês (Original)', 'Espanhol'];
            final index = options.indexOf(settings.preferredAudioLanguage);
            notifier.updateAvSettings(settings.copyWith(
              preferredAudioLanguage: options[(index + 1) % options.length],
            ));
          },
        ),
        _AppleSettingRow(
          title: 'Idioma preferido das legendas',
          valueText: settings.preferredSubtitleLanguage,
          onTap: () {
            const options = ['Desativadas', 'Português (BR)', 'Inglês', 'Espanhol'];
            final index = options.indexOf(settings.preferredSubtitleLanguage);
            notifier.updateAvSettings(settings.copyWith(
              preferredSubtitleLanguage: options[(index + 1) % options.length],
            ));
          },
        ),
        Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: const Color(0xFF111113), borderRadius: BorderRadius.circular(13)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Esportes favoritos', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 3),
              const Text('Personalize os canais exibidos na Central esportiva.', style: TextStyle(color: Colors.white54, fontSize: 11.5)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final sport in const ['Futebol', 'Lutas', 'Basquete', 'Automobilismo'])
                    TvFocusable(
                      borderRadius: 18,
                      onActivate: () {
                        final selected = [...settings.preferredSports];
                        if (selected.contains(sport)) {
                          selected.remove(sport);
                        } else {
                          selected.add(sport);
                        }
                        notifier.updateAvSettings(settings.copyWith(preferredSports: selected));
                      },
                      builder: (_, focused) {
                        final selected = settings.preferredSports.contains(sport);
                        return AnimatedContainer(
                          duration: const Duration(milliseconds: 120),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                          decoration: BoxDecoration(
                            color: selected || focused ? const Color(0xFFB58BFF) : Colors.black,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: selected || focused ? const Color(0xFFB58BFF) : Colors.white12),
                          ),
                          child: Text(sport, style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: selected || focused ? const Color(0xFF160E20) : Colors.white,
                          )),
                        );
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
        integerChoiceRow(
          title: 'Buffer da TV ao vivo',
          subtitle: 'Buffer maior reduz interrupções; menor agiliza a troca de canal.',
          value: settings.bufferDurationMs,
          values: const [4000, 8000, 16000],
          labels: const ['Baixo', 'Equilibrado', 'Alto'],
          onSelected: (value) => notifier.updateAvSettings(settings.copyWith(bufferDurationMs: value)),
        ),
        if (Platform.isWindows)
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: Text('No Windows, a decodificação usa a GPU quando suportada e mantém fallback seguro.',
                style: TextStyle(color: Colors.white54, fontSize: 12)),
          )
        else
          _AppleSettingSwitchRow(
            title: 'Decodificação por hardware',
            value: settings.preferHardwareDecoding,
            onChanged: (value) => notifier.updateAvSettings(settings.copyWith(preferHardwareDecoding: value)),
          ),
        _AppleSettingSwitchRow(
          title: 'Áudio HDMI / SPDIF passthrough',
          value: settings.audioPassthrough,
          onChanged: (value) => notifier.updateAvSettings(settings.copyWith(audioPassthrough: value)),
        ),
        _AppleSettingSwitchRow(
          title: 'Ajustar taxa de quadros ao conteúdo',
          value: settings.matchContentFrameRate,
          onChanged: (value) => notifier.updateAvSettings(settings.copyWith(matchContentFrameRate: value)),
        ),
        _AppleSettingSwitchRow(
          title: 'Dolby Vision e HDR10+',
          value: settings.enableDolbyVision,
          onChanged: (value) => notifier.updateAvSettings(settings.copyWith(enableDolbyVision: value)),
        ),
        integerChoiceRow(
          title: 'Margem antes da gravação',
          subtitle: 'Inicie a gravação antes do horário previsto para proteger o começo do programa.',
          value: settings.recordingStartMarginMinutes,
          values: const [0, 1, 2, 3, 5, 10],
          labels: const ['0m', '1m', '2m', '3m', '5m', '10m'],
          onSelected: (value) => notifier.updateAvSettings(settings.copyWith(recordingStartMarginMinutes: value)),
        ),
        integerChoiceRow(
          title: 'Margem após a gravação',
          subtitle: 'Estenda o fim da gravação para cobrir atrasos da programação.',
          value: settings.recordingEndMarginMinutes,
          values: const [0, 1, 2, 3, 5, 10, 15, 30],
          labels: const ['0m', '1m', '2m', '3m', '5m', '10m', '15m', '30m'],
          onSelected: (value) => notifier.updateAvSettings(settings.copyWith(recordingEndMarginMinutes: value)),
        ),
        _AppleSettingRow(
          title: 'Pasta de downloads',
          valueText: settings.videoDownloadDirectory.isEmpty
              ? (Platform.isWindows ? 'Downloads do Windows (padrão)' : 'Pasta do app (padrão)')
              : settings.videoDownloadDirectory,
          onTap: () async {
            try {
              final selected = await FilePicker.platform.getDirectoryPath(
                dialogTitle: 'Escolha a pasta para downloads',
              );
              if (selected != null && selected.trim().isNotEmpty && mounted) {
                await notifier.updateAvSettings(settings.copyWith(videoDownloadDirectory: selected.trim()));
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
        heading('Fontes de mídia', subtitle: 'Gerencie playlists IPTV e dados de programação.'),
        _AppleSettingRow(
          title: 'Intervalo de atualização das listas',
          valueText: switch (settings.autoUpdateInterval) {
            'daily' => 'Diariamente',
            'weekly' => 'Semanalmente',
            'monthly' => 'Mensalmente',
            _ => 'Somente manual',
          },
          onTap: () {
            const intervals = ['manual', 'daily', 'weekly', 'monthly'];
            final currentIndex = intervals.indexOf(settings.autoUpdateInterval);
            final next = intervals[(currentIndex + 1) % intervals.length];
            notifier.updateAvSettings(settings.copyWith(autoUpdateInterval: next));
          },
        ),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.icon(
            onPressed: _showAddSourceDialog,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Adicionar fonte'),
          ),
        ),
        const SizedBox(height: 10),
        if (appState.profiles.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 18),
            child: Text('Nenhuma fonte adicionada.', style: TextStyle(color: Colors.white54)),
          )
        else
          for (final profile in appState.profiles) sourceCard(profile),
        heading('Armazenamento e backup'),
        StorageAndBackupPanel(onRestored: () => ref.invalidate(appStateProvider)),
      ],
    );
  }

}

class _FavoriteOverlayButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onActivate;

  const _FavoriteOverlayButton({
    required this.icon,
    required this.tooltip,
    required this.onActivate,
  });

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 5),
        child: Tooltip(
          message: tooltip,
          child: TvFocusable(
            borderRadius: 99,
            focusScale: 1.12,
            onActivate: onActivate,
            builder: (_, focused) => GestureDetector(
              onTap: onActivate,
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: focused ? Colors.white : Colors.black.withOpacity(0.72),
                  shape: BoxShape.circle,
                  border: Border.all(color: focused ? Colors.white : Colors.white38),
                ),
                child: Icon(icon, size: 16, color: focused ? Colors.black : Colors.white),
              ),
            ),
          ),
        ),
      );
}

class _SourceActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool destructive;

  const _SourceActionButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.destructive = false,
  });

  @override
  Widget build(BuildContext context) => TvFocusable(
        borderRadius: 9,
        focusScale: 1.04,
        onActivate: onPressed,
        builder: (_, focused) => GestureDetector(
          onTap: onPressed,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: focused ? Colors.white : Colors.transparent,
              border: Border.all(color: focused ? Colors.white : const Color(0x33222228)),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: focused
                    ? const Color(0xFF111114)
                    : (destructive ? const Color(0xFFFF5C5C) : Colors.white70)),
                const SizedBox(width: 5),
                Text(label, style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: focused ? const Color(0xFF111114) : Colors.white,
                )),
              ],
            ),
          ),
        ),
      );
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
