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
import '../widgets/nexo_nav_rail.dart';
import '../widgets/netflix_top10_card.dart';
import '../widgets/storage_backup_panel.dart';
import '../../core/input/console_input_controller.dart';
import '../../core/input/spatial_focus_helper.dart';
import '../../core/input/tv_device_layout.dart';
import '../widgets/tv_focusable.dart';
import 'category_browser_screen.dart';
import 'live_tv_hub_screen.dart';
import 'cinema_player_screen.dart';
import 'movie_detail_screen.dart';
import 'dvr_library_screen.dart';
import 'video_downloads_screen.dart';
import 'epg_timeline_screen.dart';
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
  Timer? _statusDismissTimer;
  Timer? _heroTimer;
  String? _lastScheduledStatus;
  int _heroIndex = 0;
  int _heroPoolLength = 0;
  bool _heroHasFocus = false;
  bool _railExpanded = false;
  String _favoriteFilter = 'Todos';
  bool _sidebarOpen = true;
  bool _isPhoneLayout = false;
  final FocusNode _homeFocusNode = FocusNode();
  final FocusNode _reopenPillFocusNode = FocusNode(debugLabel: 'reopen_pill');
  final FocusScopeNode _railScopeNode = FocusScopeNode(debugLabel: 'rail_scope');
  final Map<int, FocusNode> _sidebarItemFocusNodes = {
    for (final item in _navItems)
      item.index: FocusNode(debugLabel: 'sidebar_${item.index}'),
  };
  FocusNode get _sidebarActiveFocusNode =>
      _sidebarItemFocusNodes[_tabIndex] ?? _sidebarItemFocusNodes[0]!;
  final FocusNode _homeFirstContentFocusNode = FocusNode(debugLabel: 'home_first_content');
  final FocusNode _contentPanelNode = FocusNode(debugLabel: 'main_content_panel');
  StreamSubscription<GamepadCommand>? _gpSub;

  @override
  void initState() {
    super.initState();
    _gpSub = ref.read(consoleInputProvider.notifier).commands.listen((cmd) {
      if (!mounted) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      if (cmd == GamepadCommand.nextTab || cmd == GamepadCommand.prevTab) {
        final currentIndex = _navItems.indexWhere((item) => item.index == _tabIndex);
        final baseIndex = currentIndex < 0 ? 0 : currentIndex;
        final delta = cmd == GamepadCommand.nextTab ? 1 : -1;
        final nextIndex = (baseIndex + delta + _navItems.length) % _navItems.length;
        setState(() {
          _tabIndex = _navItems[nextIndex].index;
          _selectedMovieDetail = null;
          _selectedSeriesDetail = null;
          _sidebarOpen = true;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _sidebarActiveFocusNode.requestFocus();
        });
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

    // Foco inicial previsível: o app abre com a seção "Início" da barra em foco
    // (menu aberto), na TV e no celular.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sidebarActiveFocusNode.requestFocus();
    });
    _startHeroAutoAdvance();
  }

  /// Abre a barra global e coloca o foco na seção atual.
  void _focusRail() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) SpatialFocusHelper.focusSidebar(_sidebarActiveFocusNode, null);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Coloca o foco no conteúdo da seção atual (a barra recolhe em seguida).
  /// Abre ou recolhe o menu por completo, deixando o foco sempre em um lugar útil.
  void _setSidebarOpen(bool open) {
    if (TvDeviceLayout.fixedSidebar) {
      _focusRail();
      return;
    }
    if (_sidebarOpen == open) return;
    setState(() => _sidebarOpen = open);
    if (open) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _sidebarOpen) _sidebarActiveFocusNode.requestFocus();
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    } else {
      _focusReopenPill();
    }
  }

  void _focusContent({bool fromRail = false}) {
    if (!mounted) return;
    // Na tela Inicial o foco cai no botão principal do destaque (Assistir).
    if (_tabIndex == 0 &&
        _homeFirstContentFocusNode.context != null &&
        _homeFirstContentFocusNode.canRequestFocus) {
      _homeFirstContentFocusNode.requestFocus();
      return;
    }
    final anchor =
        fromRail ? FocusManager.instance.primaryFocus?.rect.center : null;
    SpatialFocusHelper.focusBestVisibleInNode(
      _contentPanelNode,
      context,
      anchorCenter: anchor,
      minRightX: 0,
    );
  }

  /// Depois de recolher o menu por completo, o foco vai para o botão que o reabre.
  void _focusReopenPill() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_sidebarOpen) _reopenPillFocusNode.requestFocus();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// O destaque do topo troca sozinho a cada 9 segundos (estilo Prime Video).
  /// Pausa quando o foco está nos botões dele, quando há outra tela por cima
  /// ou quando o app não está na tela Inicial.
  void _startHeroAutoAdvance() {
    _heroTimer?.cancel();
    _heroTimer = Timer.periodic(const Duration(seconds: 9), (_) {
      if (!mounted || _tabIndex != 0 || _heroHasFocus) return;
      if (_selectedMovieDetail != null || _selectedSeriesDetail != null) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      if (_heroPoolLength <= 1) return;
      setState(() => _heroIndex = (_heroIndex + 1) % _heroPoolLength);
    });
  }

  String _selectedCategory = 'Todas';
  String? _initialCategoryGroup;
  String? _initialCategorySearch;
  IptvItem? _selectedMovieDetail;
  SeriesShow? _selectedSeriesDetail;

  static const _navItems = [
    SidebarNavItem('Início', Icons.home_rounded, 0),
    SidebarNavItem('Favoritos', Icons.favorite_rounded, 9),
    SidebarNavItem('Guia', Icons.view_timeline_rounded, 4),
    SidebarNavItem('TV ao vivo', Icons.live_tv_rounded, 1),
    SidebarNavItem('Reprises', Icons.history_rounded, 5),
    SidebarNavItem('Séries', Icons.tv_rounded, 3),
    SidebarNavItem('Filmes', Icons.movie_outlined, 2),
    SidebarNavItem('Downloads', Icons.download_for_offline_outlined, 6),
    SidebarNavItem('Gravações DVR', Icons.fiber_manual_record_outlined, 10),
    SidebarNavItem('Ajustes', Icons.settings_outlined, 8),
  ];

  /// Cor de cada seção: usada no brilho de fundo ("aura") e no destaque da barra.
  static const Map<int, Color> _sectionColors = {
    0: Color(0xFF9B6DFF), // Início
    9: Color(0xFFFF5C8A), // Favoritos
    4: Color(0xFFFFB547), // Guia
    1: Color(0xFFFF453A), // TV ao vivo
    5: Color(0xFFFF9F0A), // Reprises
    3: Color(0xFF30D5C8), // Séries
    2: Color(0xFF0A84FF), // Filmes
    6: Color(0xFF30D158), // Downloads
    10: Color(0xFFFF375F), // Gravações DVR
    8: Color(0xFF8E8E93), // Ajustes
  };

  Color get _sectionColor => _sectionColors[_tabIndex] ?? const Color(0xFF9B6DFF);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // O menu lateral começa SEMPRE aberto, na TV e no celular.
    _isPhoneLayout = TvDeviceLayout.isPhoneLayout(
      MediaQuery.sizeOf(context).shortestSide,
      androidTv: TvDeviceLayout.fixedSidebar,
    );
  }

  @override
  void dispose() {
    _homeFocusNode.dispose();
    _reopenPillFocusNode.dispose();
    _railScopeNode.dispose();
    for (final node in _sidebarItemFocusNodes.values) {
      node.dispose();
    }
    _homeFirstContentFocusNode.dispose();
    _gpSub?.cancel();
    _statusDismissTimer?.cancel();
    _heroTimer?.cancel();
    _contentPanelNode.dispose();
    super.dispose();
  }

  void _navigateToTab(
    int nextTab, {
    String? initialGroup,
    String? initialSearch,
  }) {
    setState(() {
      _tabIndex = nextTab;
      _heroIndex = 0;
      _selectedCategory = 'Todas';
      _initialCategoryGroup = initialGroup;
      _initialCategorySearch = initialSearch;
      _selectedMovieDetail = null;
      _selectedSeriesDetail = null;
      // No celular, escolher uma seção fecha o menu (como em qualquer app).
      if (_isPhoneLayout) _sidebarOpen = false;
    });
    // Como na Netflix: ao escolher uma seção, o foco vai para o conteúdo dela.
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusContent());
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Widget _buildLiveTvView(String? initialGroupKey) {
    return LiveTvHubScreen(
      initialGroupKey: initialGroupKey,
      onOpenFullscreen: (channel, groupChannels) {
        final idx = groupChannels.indexWhere((c) => c.id == channel.id);
        _pushAndRestoreFocus(
          CinemaPlayerScreen(
            item: channel,
            queueItems: groupChannels,
            initialQueueIndex: idx >= 0 ? idx : 0,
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
    if (_selectedMovieDetail != null || _selectedSeriesDetail != null) {
      setState(() {
        _selectedMovieDetail = null;
        _selectedSeriesDetail = null;
      });
      // Devolve o foco ao conteúdo: sem isso o controle fica "solto" ao fechar
      // um detalhe em Android TV, e nenhuma opção aparece marcada.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _restoreContentFocus();
      });
      return;
    }
    final sidebarHasFocus = _sidebarItemFocusNodes.values.any((node) => node.hasFocus);

    // On a TV with a persistent left rail, Back from content reveals the rail
    // and restores focus to the active destination.
    if (!_sidebarOpen || !sidebarHasFocus) {
      setState(() => _sidebarOpen = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) SpatialFocusHelper.focusSidebar(_sidebarActiveFocusNode, null);
      });
      WidgetsBinding.instance.ensureVisualUpdate();
      return;
    }

    // Back from an active top-level destination returns to the fixed Home root.
    if (_tabIndex != 0) {
      setState(() {
        _tabIndex = 0;
        _initialCategoryGroup = null;
        _initialCategorySearch = null;
        _selectedMovieDetail = null;
        _selectedSeriesDetail = null;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) SpatialFocusHelper.focusSidebar(_sidebarActiveFocusNode, null);
      });
      WidgetsBinding.instance.ensureVisualUpdate();
      return;
    }

    // At the app root, Back exits directly; don't add an exit-confirmation loop.
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      exit(0);
    } else {
      SystemNavigator.pop();
    }
  }

  /// Devolve o foco ao painel de conteúdo da aba atual.
  /// Usamos ao voltar do player, da busca, dos perfis e ao fechar um detalhe:
  /// sem isso o controle fica "solto" e nenhuma opção aparece marcada na TV.
  void _restoreContentFocus() {
    if (!mounted) return;
    SpatialFocusHelper.focusBestVisibleInNode(_contentPanelNode, context,
      minRightX: TvDeviceLayout.fixedSidebar ? 0 : 250,
    );
  }

  /// Abre uma tela em cima da atual e, quando ela fecha, devolve o foco ao
  /// conteúdo da aba onde o usuário estava antes.
  Future<void> _pushAndRestoreFocus(Widget screen) async {
    final navigator = Navigator.of(context);
    await navigator.push(MaterialPageRoute(builder: (_) => screen));
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _restoreContentFocus();
    });
  }

  void _openPlayer(IptvItem item) {
    _pushAndRestoreFocus(CinemaPlayerScreen(item: item));
  }

  void _openItemSmart(IptvItem item) {
    if (item.contentType == MediaContentType.movie) {
      setState(() {
        _tabIndex = 2;
        _sidebarOpen = true;
        _initialCategoryGroup = null;
        _initialCategorySearch = null;
        _selectedMovieDetail = item;
        _selectedSeriesDetail = null;
      });
      return;
    }
    _openPlayer(item);
  }

  void _openSeries(SeriesShow show) {
    setState(() {
      _tabIndex = 3;
      _sidebarOpen = true;
      _initialCategoryGroup = null;
      _initialCategorySearch = null;
      _selectedMovieDetail = null;
      _selectedSeriesDetail = show;
    });
  }

  void _openSearch() {
    _pushAndRestoreFocus(
      GlobalSearchScreen(
        onPlayItem: _openItemSmart,
        onOpenSeries: _openSeries,
      ),
    );
  }

  void _openProfiles() {
    _pushAndRestoreFocus(const ProfileSwitcherScreen());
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
                                icon: const Icon(Icons.edit_rounded, color: AppleTvColors.accentPurple),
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
      child: Focus(
      focusNode: _homeFocusNode,
      autofocus: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final isKeyDown = event is KeyDownEvent;
        final k = event.logicalKey;
        if (isKeyDown && k == LogicalKeyboardKey.tab) {
          _setSidebarOpen(!_sidebarOpen);
          return KeyEventResult.handled;
        }
        final editingText =
            FocusManager.instance.primaryFocus?.context?.widget is EditableText;
        final keyLabel = k.keyLabel.toLowerCase().replaceAll(' ', '');
        if (isKeyDown &&
            !editingText &&
            (keyLabel == 'search' || keyLabel == 'browsersearch')) {
          _openSearch();
          return KeyEventResult.handled;
        }
        if (isKeyDown &&
            (k == LogicalKeyboardKey.escape ||
                k == LogicalKeyboardKey.browserBack ||
                k == LogicalKeyboardKey.goBack ||
                k == LogicalKeyboardKey.gameButtonB ||
                (k == LogicalKeyboardKey.backspace && !editingText))) {
          _handleSystemBack();
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.arrowUp ||
            k == LogicalKeyboardKey.arrowDown ||
            k == LogicalKeyboardKey.arrowLeft ||
            k == LogicalKeyboardKey.arrowRight) {
          final moved = SpatialFocusHelper.moveFocusInDirection(k, context);
          // Borda esquerda do conteúdo: abre a barra global. Dentro da própria
          // barra, a seta ◀ não faz nada (nada de pular para a seção atual).
          final inRail = FocusManager.instance.primaryFocus?.ancestors
                  .contains(_railScopeNode) ??
              false;
          if (!moved && k == LogicalKeyboardKey.arrowLeft && _sidebarOpen && !inRail) {
            _sidebarActiveFocusNode.requestFocus();
          }
          // Consume even at the edge so Flutter's default traversal cannot
          // unexpectedly choose a different, non-spatial target afterward.
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            // Full-bleed main canvas (Apple TV+ style)
            Positioned.fill(
              child: FocusScope(
                child: Focus(
                  focusNode: _contentPanelNode,
                  skipTraversal: true,
                  child: FocusTraversalGroup(
                    child: AnimatedPadding(
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeOutCubic,
                      padding: EdgeInsets.only(
                        left: TvDeviceLayout.fixedSidebar
                            ? NexoNavRail.pinnedWidth
                            : !_sidebarOpen
                            ? 0
                            : (_isPhoneLayout
                                ? (_tabIndex != 0 ? 180 : 0)
                                : NexoNavRail.collapsedWidth),
                      ),
                      // Troca de seção com um fade curto: sem "piscar" a tela.
                      child: TweenAnimationBuilder<double>(
                        key: ValueKey<int>(_tabIndex),
                        tween: Tween<double>(begin: 0, end: 1),
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOut,
                        builder: (_, t, built) => Opacity(opacity: t, child: built),
                        child: switch (_tabIndex) {
                  1 => _buildLiveTvView(_initialCategoryGroup),
                  5 => _buildLiveTvView('__replay__'),
                  2 => Stack(
                      fit: StackFit.expand,
                      children: [
                        ExcludeFocus(
                          excluding: _selectedMovieDetail != null,
                          child: Offstage(
                            offstage: _selectedMovieDetail != null,
                            child: CategoryBrowserScreen(
                              contentType: MediaContentType.movie,
                              initialGroupKey: _initialCategoryGroup,
                              initialSearchQuery: _initialCategorySearch,
                              onSelectItem: _openItemSmart,
                              onSelectSeries: _openSeries,
                              onBackToMainMenu: () => setState(() {
                                _tabIndex = 0;
                                _initialCategoryGroup = null;
                                _sidebarOpen = true;
                              }),
                            ),
                          ),
                        ),
                        if (_selectedMovieDetail != null)
                          MovieDetailScreen(
                            movie: _selectedMovieDetail!,
                            onBack: () => setState(() => _selectedMovieDetail = null),
                            onSelectMovie: _openItemSmart,
                          ),
                      ],
                    ),
                  3 => Stack(
                      fit: StackFit.expand,
                      children: [
                        ExcludeFocus(
                          excluding: _selectedSeriesDetail != null,
                          child: Offstage(
                            offstage: _selectedSeriesDetail != null,
                            child: CategoryBrowserScreen(
                              contentType: MediaContentType.series,
                              initialGroupKey: _initialCategoryGroup,
                              initialSearchQuery: _initialCategorySearch,
                              onSelectItem: _openItemSmart,
                              onSelectSeries: _openSeries,
                              onBackToMainMenu: () => setState(() {
                                _tabIndex = 0;
                                _initialCategoryGroup = null;
                                _sidebarOpen = true;
                              }),
                            ),
                          ),
                        ),
                        if (_selectedSeriesDetail != null)
                          SeriesDetailScreen(
                            show: _selectedSeriesDetail!,
                            onBack: () => setState(
                              () => _selectedSeriesDetail = null,
                            ),
                          ),
                      ],
                    ),
                  4 => EpgTimelineScreen(
                      onPlayChannel: _openPlayer,
                      onRequestSidebarFocus: () {
                        if (!_sidebarOpen) setState(() => _sidebarOpen = true);
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted) {
                            SpatialFocusHelper.focusSidebar(_sidebarActiveFocusNode, null);
                          }
                        });
                      },
                      onMoveFocusGlobally: (direction) =>
                          SpatialFocusHelper.moveFocusInDirection(direction, context),
                    ),
                  6 => VideoDownloadsScreen(onPlayDownload: _openPlayer),
                  8 => _buildAppleTvSettingsView(appState),
                  9 => _buildFavoritesView(appState),
                  10 => DvrLibraryScreen(onPlayRecording: _openPlayer),
                  _ => _buildAppleTvHomeView(appState),
                    },
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // "Aura" do Nexo: um brilho suave no canto que muda de cor conforme a seção.
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 700),
                  curve: Curves.easeOutCubic,
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(-0.75, -0.95),
                      radius: 1.25,
                      colors: [
                        _sectionColor.withValues(alpha: 0.16),
                        _sectionColor.withValues(alpha: 0.05),
                        Colors.transparent,
                      ],
                      stops: const [0.0, 0.45, 1.0],
                    ),
                  ),
                ),
              ),
            ),

            // Escurece o conteúdo enquanto a barra global está aberta.
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: !TvDeviceLayout.fixedSidebar && _sidebarOpen && (_isPhoneLayout || _railExpanded) ? 1 : 0,
                  duration: const Duration(milliseconds: 220),
                  child: const ColoredBox(color: Color(0x99000000)),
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
                      focusNode: _reopenPillFocusNode,
                      borderRadius: 999,
                      focusScale: 1.05,
                      onActivate: () => _setSidebarOpen(true),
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
                              _isPhoneLayout ? 'Menu' : 'Nexo TV',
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
                child: FocusScope(
                  node: _railScopeNode,
                  child: NexoNavRail(
                    items: _navItems,
                    selectedIndex: _tabIndex,
                    itemFocusNodes: _sidebarItemFocusNodes,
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
                    onCollapse: TvDeviceLayout.fixedSidebar ? null : () => _setSidebarOpen(false),
                    activeItemFocusNode: _sidebarActiveFocusNode,
                    onMoveRightToContent: () => _focusContent(fromRail: true),
                    alwaysExpanded: _isPhoneLayout,
                    pinned: TvDeviceLayout.fixedSidebar,
                    accentColor: _sectionColor,
                    onExpandedChanged: (v) {
                      if (mounted && _railExpanded != v) {
                        setState(() => _railExpanded = v);
                      }
                    },
                  ),
                ),
              ),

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

  Widget _buildAppleTvHomeView(AppState appState) {
    // Na TV a barra já ocupa a faixa esquerda; no celular o menu é sobreposto.
    final leftPad = TvDeviceLayout.fixedSidebar ? 24.0 : (!_sidebarOpen ? 38.0 : (_isPhoneLayout ? 206.0 : 40.0));
    final allMovies = appState.visibleItems
        .where((item) => item.contentType == MediaContentType.movie)
        .toList();
    final allSeries = appState.visibleSeries;
    final allLive = appState.visibleItems
        .where((item) => item.contentType == MediaContentType.live)
        .toList();

    _HomeShelfEntry movieEntry(IptvItem movie) => _HomeShelfEntry(
          id: movie.id,
          movie: movie,
        );
    _HomeShelfEntry seriesEntry(SeriesShow show) => _HomeShelfEntry(
          id: show.id,
          series: show,
        );
    int preferredTabForEntries(List<_HomeShelfEntry> entries) {
      final seriesCount = entries.where((entry) => entry.series != null).length;
      final movieCount = entries.where((entry) => entry.movie != null).length;
      return seriesCount > movieCount ? 3 : 2;
    }

    final recentlyAddedMovies = [...allMovies]
      ..sort((a, b) => b.addedTimestamp.compareTo(a.addedTimestamp));
    final recentlyAddedSeries = [...allSeries]
      ..sort((a, b) => b.addedTimestamp.compareTo(a.addedTimestamp));
    final featuredMovies = allMovies
        .where((movie) => _isReleaseLabel(movie.groupTitle, movie.title))
        .toList()
      ..sort((a, b) => b.addedTimestamp.compareTo(a.addedTimestamp));
    if (featuredMovies.isEmpty) featuredMovies.addAll(recentlyAddedMovies);
    final featuredSeries = allSeries
        .where((show) => _isReleaseLabel(show.groupTitle, '${show.title} ${show.year ?? ''}'))
        .toList()
      ..sort((a, b) => b.addedTimestamp.compareTo(a.addedTimestamp));
    if (featuredSeries.isEmpty) featuredSeries.addAll(recentlyAddedSeries);

    bool isTopGroup(String group) {
      final value = group.toLowerCase();
      return value.contains('top 10') || value.contains('top10') ||
          value.contains('mais visto') || value.contains('mais assist') ||
          value.contains('em alta') || value.contains('popular') ||
          value.contains('ranking') || value.contains('trending');
    }

    final topMovies = allMovies.where((item) => isTopGroup(item.groupTitle)).toList();
    if (topMovies.isEmpty) {
      topMovies.addAll([...allMovies]
        ..sort((a, b) {
          final rating = b.rating.compareTo(a.rating);
          return rating != 0 ? rating : b.addedTimestamp.compareTo(a.addedTimestamp);
        }));
    }
    final topSeries = allSeries.where((show) => isTopGroup(show.groupTitle)).toList();
    if (topSeries.isEmpty) {
      topSeries.addAll([...allSeries]
        ..sort((a, b) {
          final rating = b.rating.compareTo(a.rating);
          return rating != 0 ? rating : b.addedTimestamp.compareTo(a.addedTimestamp);
        }));
    }

    final favoriteIds = appState.activeUser.favoriteIds.toSet();
    final favorites = <_HomeShelfEntry>[
      ...allMovies.where((item) => favoriteIds.contains(item.id)).map(movieEntry),
      ...allSeries.where((show) => favoriteIds.contains(show.id)).map(seriesEntry),
      ...allLive.where((item) => favoriteIds.contains(item.id)).map(movieEntry),
    ];
    final favoriteOrder = <String, int>{
      for (var index = 0; index < appState.activeUser.favoriteIds.length; index++)
        appState.activeUser.favoriteIds[index]: index,
    };
    favorites.sort((a, b) =>
        (favoriteOrder[a.id] ?? 1 << 30).compareTo(favoriteOrder[b.id] ?? 1 << 30));

    final continueCards = <({
      IptvItem item,
      DateTime updatedAt,
      double progress,
      VoidCallback onSelect,
    })>[];
    for (final entry in appState.continueWatchingMovies) {
      continueCards.add((
        item: entry.movie,
        updatedAt: entry.progress.updatedAt,
        progress: entry.progress.ratio,
        onSelect: () => _openItemSmart(entry.movie),
      ));
    }
    for (final entry in appState.continueWatchingSeries) {
      final show = entry.series;
      continueCards.add((
        item: IptvItem(
          id: show.id,
          title: show.title,
          streamUrl: '',
          groupTitle: show.groupTitle,
          contentType: MediaContentType.series,
          logoUrl: show.backdropUrl ?? show.posterUrl,
          backdropUrl: show.backdropUrl,
          qualityBadges: show.qualityBadges,
        ),
        updatedAt: entry.progress.updatedAt,
        progress: entry.progress.ratio,
        onSelect: () => _openSeries(show),
      ));
    }
    continueCards.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

    final sportsPattern = RegExp(
      r'\b(esporte|sports?|futebol|sportv|espn|premiere|combate|ufc|nba|nfl|formula ?1|luta)\b',
      caseSensitive: false,
    );
    final sportsChannels = allLive
        .where((item) => sportsPattern.hasMatch('${item.title} ${item.groupTitle}'))
        .take(10)
        .toList();
    final tvChannelsWithArt = allLive
        .where((item) => (item.logoUrl ?? item.backdropUrl ?? '').trim().isNotEmpty)
        .take(24)
        .toList();

    final heroPool = <_HeroShowcaseEntry>[];
    final heroMovies = featuredMovies
        .where((movie) => (movie.backdropUrl ?? movie.logoUrl ?? '').isNotEmpty)
        .take(4);
    final heroSeries = featuredSeries
        .where((show) => (show.backdropUrl ?? show.posterUrl ?? '').isNotEmpty)
        .take(4);
    final maxHeroPairs = heroMovies.length > heroSeries.length
        ? heroMovies.length
        : heroSeries.length;
    final movieList = heroMovies.toList();
    final seriesList = heroSeries.toList();
    for (var index = 0; index < maxHeroPairs && heroPool.length < 8; index++) {
      if (index < seriesList.length) {
        final show = seriesList[index];
        heroPool.add(_HeroShowcaseEntry(
          id: show.id,
          title: show.title,
          groupTitle: show.groupTitle,
          backdropUrl: show.backdropUrl ?? show.posterUrl,
          posterUrl: show.posterUrl,
          synopsis: show.synopsis,
          rating: show.rating,
          qualityBadges: show.qualityBadges,
          isSeries: true,
          seriesShow: show,
        ));
      }
      if (index < movieList.length) {
        final movie = movieList[index];
        heroPool.add(_HeroShowcaseEntry(
          id: movie.id,
          title: movie.title,
          groupTitle: movie.groupTitle,
          backdropUrl: movie.backdropUrl ?? movie.logoUrl,
          posterUrl: movie.logoUrl,
          synopsis: movie.synopsis,
          rating: movie.rating,
          qualityBadges: movie.qualityBadges,
          isSeries: false,
          movieItem: movie,
        ));
      }
    }
    final activeHero = heroPool.isEmpty
        ? null
        : heroPool[_heroIndex % heroPool.length];
    _heroPoolLength = heroPool.length;

    final providerPatterns = <(String, String)>[
      ('Netflix', r'\bnetflix\b'),
      ('HBO Max', r'\b(hbo|max)\b'),
      ('Disney+', r'\b(disney|disneyplus)\b|\bdisney\s*\+'),
      ('Prime Video', r'\b(prime\s*video|amazon\s*prime|prime)\b'),
      ('Paramount+', r'\b(paramount|paramountplus)\b|\bparamount\s*\+'),
      ('Apple TV+', r'\b(appletvplus|apple\s*tv)\b|\bapple\s*tv\s*\+'),
      ('Hulu', r'\bhulu\b'),
      ('Peacock', r'\bpeacock\b'),
      ('Globoplay', r'\b(globoplay|globo\s*play)\b'),
      ('Crunchyroll', r'\b(crunchyroll)\b'),
      ('Star+', r'\bstar\s*\+'),
    ];
    bool matches(String value, String pattern) =>
        RegExp(pattern, caseSensitive: false).hasMatch(value);
    final providerShelves = <String, List<_HomeShelfEntry>>{};
    for (final provider in providerPatterns) {
      final entries = <_HomeShelfEntry>[
        ...allMovies
            .where((item) => matches('${item.groupTitle} ${item.title}', provider.$2))
            .map(movieEntry),
        ...allSeries
            .where((show) => matches('${show.groupTitle} ${show.title}', provider.$2))
            .map(seriesEntry),
      ];
      final ids = <String>{};
      final uniqueEntries = entries.where((entry) => ids.add(entry.id)).toList();
      if (uniqueEntries.isNotEmpty) providerShelves[provider.$1] = uniqueEntries;
    }

    final franchiseRules = <(String, String)>[
      ('Vingadores', r'\b(avengers?|vingadores?)\b'),
      ('Homem-Aranha', r'\b(spider[ -]?man|homem[ -]?aranha)\b'),
      ('Todo Mundo em Pânico', r'\b(scary movie|todo mundo em panico|todo mundo em pânico)\b'),
      ('Velozes e Furiosos', r'\b(fast\s*(and|&)\s*furious|velozes\s*e\s*furiosos)\b'),
      ('Harry Potter', r'\bharry\s*potter\b'),
      ('Star Wars', r'\bstar\s*wars\b'),
      ('Jurassic Park', r'\b(jurassic\s*(park|world)|parque\s*dos\s*dinossauros)\b'),
      ('Toy Story', r'\btoy\s*story\b'),
      ('Shrek', r'\bshrek\b'),
      ('John Wick', r'\bjohn\s*wick\b'),
      ('Missão Impossível', r'\b(mission\s*impossible|missao\s*impossivel|missão\s*impossível)\b'),
      ('Matrix', r'\bthe\s*matrix\b'),
      ('Batman', r'\bbatman\b'),
      ('Superman', r'\bsuperman\b'),
    ];
    final franchiseShelves = <String, List<_HomeShelfEntry>>{};
    for (final rule in franchiseRules) {
      final pattern = RegExp(rule.$2, caseSensitive: false);
      final entries = allMovies
          .where((item) => pattern.hasMatch('${item.title} ${item.groupTitle}'))
          .map(movieEntry)
          .toList();
      if (entries.length >= 2) franchiseShelves[rule.$1] = entries;
    }

    final doramas = allSeries.where((show) => matches(
        '${show.title} ${show.groupTitle}',
        r'\b(dorama|k[ -]?drama|korean|corean[oa]?|j[ -]?drama|c[ -]?drama|asian drama|novela asiatica|novela asiática)\b')).map(seriesEntry).toList();
    final familyMovies = allMovies.where((movie) => matches(
        '${movie.title} ${movie.groupTitle}',
        r'\b(familia|family|infantil|kids|animation|animacao|animação)\b')).map(movieEntry).toList();
    final oscarEntries = <_HomeShelfEntry>[
      ...allMovies.where((item) => matches('${item.title} ${item.groupTitle}', r'\boscar\b')).map(movieEntry),
      ...allSeries.where((show) => matches('${show.title} ${show.groupTitle}', r'\boscar\b')).map(seriesEntry),
    ];
    final emmyEntries = <_HomeShelfEntry>[
      ...allMovies.where((item) => matches('${item.title} ${item.groupTitle}', r'\bemmy\b')).map(movieEntry),
      ...allSeries.where((show) => matches('${show.title} ${show.groupTitle}', r'\bemmy\b')).map(seriesEntry),
    ];

    final groupShelves = <String, List<_HomeShelfEntry>>{};
    for (final movie in allMovies) {
      final group = movie.groupTitle.trim();
      if (group.isNotEmpty && !isTopGroup(group) && !_isReleaseLabel(group, movie.title)) {
        (groupShelves[group] ??= <_HomeShelfEntry>[]).add(movieEntry(movie));
      }
    }
    for (final show in allSeries) {
      final group = show.groupTitle.trim();
      if (group.isNotEmpty && !isTopGroup(group) && !_isReleaseLabel(group, show.title)) {
        (groupShelves[group] ??= <_HomeShelfEntry>[]).add(seriesEntry(show));
      }
    }
    final providerNames = providerPatterns.map((entry) => entry.$1.toLowerCase()).toSet();
    final genericGroups = groupShelves.entries
        .where((entry) => entry.value.length >= 4 &&
            !providerNames.contains(entry.key.toLowerCase()) &&
            !matches(entry.key, r'\b(oscar|emmy)\b'))
        .toList();

    final bingeSeries = allSeries
        .where((show) => show.seasons.length > 1 ||
            show.seasons.fold<int>(0, (total, season) => total + season.episodes.length) >= 8)
        .toList()
      ..sort((a, b) {
        final seasons = b.seasons.length.compareTo(a.seasons.length);
        return seasons != 0 ? seasons : b.addedTimestamp.compareTo(a.addedTimestamp);
      });
    final genreRules = <(String, String, List<Color>)>[
      ('Ação', r'\b(acao|ação|action)\b', const [Color(0xFFB74B11), Color(0xFF54240D)]),
      ('Comédia', r'\b(comedia|comédia|comedy)\b', const [Color(0xFF927112), Color(0xFF49390A)]),
      ('Drama', r'\b(drama)\b', const [Color(0xFF8A40A8), Color(0xFF321744)]),
      ('Thriller', r'\b(thriller|suspense)\b', const [Color(0xFF52617D), Color(0xFF202834)]),
      ('Ficção científica', r'\b(ficcao|ficção|sci[ -]?fi|science fiction)\b', const [Color(0xFF0C778B), Color(0xFF123643)]),
      ('Animação', r'\b(animacao|animação|animation|anime)\b', const [Color(0xFFB04C7B), Color(0xFF47233B)]),
      ('Terror', r'\b(terror|horror)\b', const [Color(0xFF8D302D), Color(0xFF351516)]),
      ('Dorama', r'\b(dorama|k[ -]?drama|corean[oa]?)\b', const [Color(0xFF9A638C), Color(0xFF44283F)]),
    ];
    final availableGenres = genreRules.where((genre) => groupShelves.keys.any((group) =>
        matches(group, genre.$2))).toList();

    return ListView(
      padding: const EdgeInsets.only(bottom: 72),
      children: [
        if (activeHero != null)
          _buildFullBleedHeroCarousel(activeHero, heroPool, leftPad, appState),

        if (continueCards.isNotEmpty) ...[
          _ShelfHeader(
            'Continuar assistindo',
            leftPad,
            onTap: () => _navigateToTab(
              continueCards.where((entry) => entry.item.contentType == MediaContentType.series).length >
                      continueCards.where((entry) => entry.item.contentType == MediaContentType.movie).length
                  ? 3
                  : 2,
              initialGroup: '__continue__',
            ),
          ),
          SizedBox(
            height: 212,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.fromLTRB(leftPad, 8, 48, 12),
              itemCount: continueCards.length,
              separatorBuilder: (_, __) => const SizedBox(width: 16),
              itemBuilder: (_, index) {
                final entry = continueCards[index];
                return AppleTvFocusCard(
                  onMoveLeft: index == 0 ? () => _sidebarActiveFocusNode.requestFocus() : null,
                  item: entry.item,
                  width: 230,
                  height: 130,
                  watchProgressRatio: entry.progress,
                  isFavorite: favoriteIds.contains(entry.item.id),
                  onSelect: entry.onSelect,
                );
              },
            ),
          ),
        ],

        if (favorites.isNotEmpty) ...[
          _ShelfHeader('Favoritos', leftPad, onTap: () => _navigateToTab(9)),
          _buildHomeLandscapeShelf(favorites, leftPad),
        ],

        if (sportsChannels.isNotEmpty) ...[
          _ShelfHeader('Esportes ao vivo', leftPad, onTap: () => _navigateToTab(1)),
          SizedBox(
            height: 212,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.fromLTRB(leftPad, 8, 48, 12),
              itemCount: sportsChannels.length,
              separatorBuilder: (_, __) => const SizedBox(width: 16),
              itemBuilder: (_, index) {
                final channel = sportsChannels[index];
                return AppleTvFocusCard(
                  onMoveLeft: index == 0 ? () => _sidebarActiveFocusNode.requestFocus() : null,
                  item: channel,
                  width: 230,
                  height: 130,
                  onSelect: () => _openPlayer(channel),
                );
              },
            ),
          ),
        ],

        if (topMovies.isNotEmpty) ...[
          _ShelfHeader('Top 10 Filmes', leftPad, onTap: () => _navigateToTab(2)),
          _buildHomeTop10Movies(topMovies.take(10).toList(), leftPad),
        ],
        if (topSeries.isNotEmpty) ...[
          _ShelfHeader('Top 10 Séries', leftPad, onTap: () => _navigateToTab(3)),
          _buildHomeTop10Series(topSeries.take(10).toList(), leftPad),
        ],
        if (oscarEntries.isNotEmpty) ...[
          _ShelfHeader(
            'Vencedores do Oscar',
            leftPad,
            onTap: () => _navigateToTab(
              preferredTabForEntries(oscarEntries),
              initialSearch: 'Oscar',
            ),
          ),
          _buildHomePosterShelf(oscarEntries, leftPad),
        ],

        for (final provider in providerPatterns)
          if (providerShelves.containsKey(provider.$1)) ...[
            _ShelfHeader(
              'Popular na ${provider.$1}',
              leftPad,
              onTap: () => _navigateToTab(
                preferredTabForEntries(providerShelves[provider.$1]!),
                initialSearch: provider.$1,
              ),
            ),
            _buildHomePosterShelf(providerShelves[provider.$1]!, leftPad),
          ],

        if (tvChannelsWithArt.isNotEmpty) ...[
          _ShelfHeader('Principais canais de TV', leftPad, onTap: () => setState(() => _tabIndex = 1)),
          SizedBox(
            height: 212,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.fromLTRB(leftPad, 8, 48, 12),
              itemCount: tvChannelsWithArt.length,
              separatorBuilder: (_, __) => const SizedBox(width: 16),
              itemBuilder: (_, index) {
                final channel = tvChannelsWithArt[index];
                return AppleTvFocusCard(
                  onMoveLeft: index == 0 ? () => _sidebarActiveFocusNode.requestFocus() : null,
                  item: channel,
                  width: 230,
                  height: 130,
                  onSelect: () => _openPlayer(channel),
                );
              },
            ),
          ),
        ],
        if (emmyEntries.isNotEmpty) ...[
          _ShelfHeader(
            'Vencedores do Emmy',
            leftPad,
            onTap: () => _navigateToTab(
              preferredTabForEntries(emmyEntries),
              initialSearch: 'Emmy',
            ),
          ),
          _buildHomePosterShelf(emmyEntries, leftPad),
        ],

        if (familyMovies.length >= 2) ...[
          _ShelfHeader(
            'Noite de cinema em família',
            leftPad,
            onTap: () => _navigateToTab(
              2,
              initialGroup: familyMovies.first.movie!.groupTitle,
            ),
          ),
          _buildHomePosterShelf(familyMovies, leftPad),
        ],
        if (featuredSeries.isNotEmpty) ...[
          _ShelfHeader('Novos episódios', leftPad, onTap: () => _navigateToTab(3)),
          _buildHomePosterShelf(featuredSeries.take(16).map(seriesEntry).toList(), leftPad),
        ],
        if (doramas.isNotEmpty) ...[
          _ShelfHeader(
            'Doramas',
            leftPad,
            onTap: () => _navigateToTab(
              3,
              initialGroup: doramas.first.series!.groupTitle,
            ),
          ),
          _buildHomePosterShelf(doramas, leftPad),
        ],
        if (bingeSeries.isNotEmpty) ...[
          _ShelfHeader(
            'Séries completas para maratonar',
            leftPad,
            onTap: () => _navigateToTab(
              3,
              initialSearch: bingeSeries.first.groupTitle,
            ),
          ),
          _buildHomePosterShelf(bingeSeries.take(16).map(seriesEntry).toList(), leftPad),
        ],
        if (recentlyAddedMovies.isNotEmpty) ...[
          _ShelfHeader(
            'Filmes adicionados recentemente',
            leftPad,
            onTap: () => _navigateToTab(2, initialGroup: '__recently_added__'),
          ),
          _buildHomePosterShelf(recentlyAddedMovies.take(24).map(movieEntry).toList(), leftPad),
        ],
        for (final franchise in franchiseShelves.entries) ...[
          _ShelfHeader(
            'Coleção: ${franchise.key}',
            leftPad,
            onTap: () => _navigateToTab(2, initialSearch: franchise.key),
          ),
          _buildHomePosterShelf(franchise.value, leftPad),
        ],
        for (final group in genericGroups.take(12)) ...[
          _ShelfHeader(
            group.key,
            leftPad,
            onTap: () => _navigateToTab(
              preferredTabForEntries(group.value),
              initialGroup: group.key,
            ),
          ),
          _buildHomePosterShelf(group.value, leftPad),
        ],
        if (availableGenres.isNotEmpty) ...[
          _ShelfHeader('Explore por gênero', leftPad),
          SizedBox(
            height: 212,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.fromLTRB(leftPad, 8, 48, 12),
              itemCount: availableGenres.length,
              separatorBuilder: (_, __) => const SizedBox(width: 16),
              itemBuilder: (_, index) {
                final genre = availableGenres[index];
                final matchingGroup = groupShelves.keys.firstWhere((group) => matches(group, genre.$2));
                return _CategoryGradientCard(
                  title: genre.$1,
                  colors: genre.$3,
                  onTap: () => setState(() {
                    _initialCategoryGroup = matchingGroup;
                    _tabIndex = 2;
                    _selectedMovieDetail = null;
                    _selectedSeriesDetail = null;
                  }),
                );
              },
            ),
          ),
        ],
        if (allLive.isNotEmpty) ...[
          _ShelfHeader(
            'Canais adicionados recentemente',
            leftPad,
            onTap: () => _navigateToTab(1, initialGroup: '__recent__'),
          ),
          _buildHomeLandscapeShelf(
            ([...allLive]..sort((a, b) => b.addedTimestamp.compareTo(a.addedTimestamp)))
                .take(24).map(movieEntry).toList(),
            leftPad,
            onSelect: (entry) => _openPlayer(entry.movie!),
          ),
        ],
      ],
    );
  }

  Widget _buildHomeLandscapeShelf(
    List<_HomeShelfEntry> entries,
    double leftPad, {
    ValueChanged<_HomeShelfEntry>? onSelect,
  }) => SizedBox(
        height: 212,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.fromLTRB(leftPad, 8, 48, 12),
          itemCount: entries.length,
          separatorBuilder: (_, __) => const SizedBox(width: 16),
          itemBuilder: (_, index) {
            final entry = entries[index];
            return AppleTvFocusCard(
              onMoveLeft: index == 0 ? () => _sidebarActiveFocusNode.requestFocus() : null,
              item: entry.toCardItem(),
              width: 230,
              height: 130,
              isFavorite: ref.watch(appStateProvider).activeUser.favoriteIds.contains(entry.id),
              onSelect: () {
                if (onSelect != null) {
                  onSelect(entry);
                } else if (entry.series != null) {
                  _openSeries(entry.series!);
                } else if (entry.movie != null) {
                  _openItemSmart(entry.movie!);
                }
              },
            );
          },
        ),
      );

  Widget _buildHomePosterShelf(List<_HomeShelfEntry> entries, double leftPad) =>
      SizedBox(
        height: 372,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.fromLTRB(leftPad, 8, 48, 16),
          itemCount: entries.length,
          separatorBuilder: (_, __) => const SizedBox(width: 18),
          itemBuilder: (_, index) {
            final entry = entries[index];
            return AppleTvFocusCard(
              onMoveLeft: index == 0 ? () => _sidebarActiveFocusNode.requestFocus() : null,
              item: entry.toCardItem(),
              width: 230,
              height: 340,
              isPortraitPoster: true,
              isFavorite: ref.watch(appStateProvider).activeUser.favoriteIds.contains(entry.id),
              onSelect: () {
                if (entry.series != null) {
                  _openSeries(entry.series!);
                } else if (entry.movie != null) {
                  _openItemSmart(entry.movie!);
                }
              },
            );
          },
        ),
      );

  Widget _buildHomeTop10Movies(List<IptvItem> movies, double leftPad) => SizedBox(
        height: 414,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.fromLTRB(leftPad, 8, 48, 12),
          itemCount: movies.length,
          separatorBuilder: (_, __) => const SizedBox(width: 18),
          itemBuilder: (_, index) => NetflixTop10Card(
            rank: index + 1,
            title: movies[index].title,
            subtitle: movies[index].groupTitle,
            posterUrl: movies[index].logoUrl ?? movies[index].backdropUrl,
            badges: movies[index].qualityBadges,
            onMoveLeft: index == 0 ? () => _sidebarActiveFocusNode.requestFocus() : null,
            onSelect: () => _openItemSmart(movies[index]),
          ),
        ),
      );

  Widget _buildHomeTop10Series(List<SeriesShow> series, double leftPad) => SizedBox(
        height: 414,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.fromLTRB(leftPad, 8, 48, 12),
          itemCount: series.length,
          separatorBuilder: (_, __) => const SizedBox(width: 18),
          itemBuilder: (_, index) => NetflixTop10Card(
            rank: index + 1,
            title: series[index].title,
            subtitle: series[index].year?.isNotEmpty == true
                ? '${series[index].year} • ${series[index].groupTitle}'
                : series[index].groupTitle,
            posterUrl: series[index].posterUrl ?? series[index].backdropUrl,
            badges: series[index].qualityBadges,
            onMoveLeft: index == 0 ? () => _sidebarActiveFocusNode.requestFocus() : null,
            onSelect: () => _openSeries(series[index]),
          ),
        ),
      );

  Widget _buildFullBleedHeroCarousel(
    _HeroShowcaseEntry hero,
    List<_HeroShowcaseEntry> pool,
    double leftPad,
    AppState appState,
  ) {
    final isFav = appState.activeUser.favoriteIds.contains(hero.id);
    final screenHeight = MediaQuery.sizeOf(context).height;
    final heroHeight = TvDeviceLayout.isAndroidTv
        ? (screenHeight * 0.62).clamp(340.0, 560.0).toDouble()
        : (screenHeight * 0.88).clamp(560.0, 880.0).toDouble();

    void openHero() {
      if (hero.isSeries && hero.seriesShow != null) {
        _openSeries(hero.seriesShow!);
      } else if (hero.movieItem != null) {
        _openItemSmart(hero.movieItem!);
      }
    }

    return SizedBox(
      height: heroHeight,
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 500),
            child: Container(
              key: ValueKey(hero.id),
              color: const Color(0xFF07090D),
              child: hero.backdropUrl != null && hero.backdropUrl!.isNotEmpty
                  ? Image.network(
                      hero.backdropUrl!,
                      fit: BoxFit.cover,
                      alignment: Alignment.center,
                      width: double.infinity,
                      height: double.infinity,
                      gaplessPlayback: true,
                      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                    )
                  : null,
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [Color(0xA8000000), Color(0x46000000), Colors.transparent],
                stops: [0, 0.38, 0.76],
              ),
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x22000000), Colors.transparent, Color(0xF0000000)],
                stops: [0, 0.43, 1],
              ),
            ),
          ),
          Positioned(
            left: leftPad + 16,
            top: 40,
            right: 44,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Text(
                hero.title.toUpperCase(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 62,
                  height: 0.98,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -2.8,
                  color: Colors.white,
                  shadows: [
                    Shadow(color: Colors.black87, blurRadius: 18, offset: Offset(0, 4)),
                    Shadow(color: Colors.black54, blurRadius: 3, offset: Offset(2, 2)),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: leftPad,
            right: 48,
            bottom: 52,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    width: 98,
                    height: 148,
                    color: const Color(0xFF17171B),
                    child: (hero.posterUrl ?? '').isNotEmpty
                        ? Image.network(
                            hero.posterUrl!,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const Icon(
                              Icons.movie_outlined,
                              color: Color(0xFFB58BFF),
                              size: 38,
                            ),
                          )
                        : const Icon(Icons.movie_outlined, color: Color(0xFFB58BFF), size: 38),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Com o foco nos botões do destaque, a troca automática pausa.
                        Focus(
                          canRequestFocus: false,
                          skipTraversal: true,
                          onFocusChange: (v) => _heroHasFocus = v,
                          // Wrap (em vez de Row) para os botões caberem também no celular.
                          child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (hero.isSeries)
                              _HeroActionButton(
                                focusNode: _homeFirstContentFocusNode,
                                onMoveLeft: _focusRail,
                                icon: Icons.format_list_bulleted_rounded,
                                label: 'Episódios',
                                onActivate: openHero,
                                primary: true,
                              )
                            else
                              _HeroActionButton(
                                focusNode: _homeFirstContentFocusNode,
                                onMoveLeft: _focusRail,
                                icon: Icons.play_arrow_rounded,
                                label: 'Assistir',
                                onActivate: openHero,
                                primary: true,
                              ),
                            _HeroCircleButton(
                              icon: isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                              tooltip: isFav ? 'Remover dos favoritos' : 'Adicionar aos favoritos',
                              onTap: () => ref.read(appStateProvider.notifier).toggleFavorite(hero.id),
                            ),
                            _HeroCircleButton(
                              icon: Icons.info_outline_rounded,
                              tooltip: 'Mais informações',
                              onTap: openHero,
                            ),
                            if (pool.length > 1) ...[
                              _HeroCircleButton(
                                icon: Icons.chevron_left_rounded,
                                tooltip: 'Destaque anterior',
                                onTap: () => setState(() => _heroIndex = (_heroIndex - 1 + pool.length) % pool.length),
                              ),
                              _HeroCircleButton(
                                icon: Icons.chevron_right_rounded,
                                tooltip: 'Próximo destaque',
                                onTap: () => setState(() => _heroIndex = (_heroIndex + 1) % pool.length),
                              ),
                            ],
                          ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 5,
                          children: [
                            if (hero.rating > 0)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(color: const Color(0xFF38383B), borderRadius: BorderRadius.circular(5)),
                                child: Text('★ ${hero.rating.toStringAsFixed(1)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                              ),
                            Text(
                              '${hero.isSeries ? 'Série de TV' : 'Filme'} · ${hero.groupTitle}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                            ),
                            for (final badge in hero.qualityBadges.take(2))
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(border: Border.all(color: Colors.white70), borderRadius: BorderRadius.circular(4)),
                                child: Text(badge, style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800)),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          hero.synopsis ?? '${hero.groupTitle} • disponível no catálogo da sua lista.',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5, height: 1.35, color: Color(0xE6FFFFFF)),
                        ),
                        const SizedBox(height: 6),
                        const Row(
                          children: [
                            Icon(Icons.language_rounded, size: 14, color: Colors.white70),
                            SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                'Disponível conforme as faixas de áudio do servidor',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11, color: Colors.white70),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (pool.length > 1)
            Positioned(
              left: 0,
              right: 0,
              bottom: 18,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var index = 0; index < pool.length; index++)
                    GestureDetector(
                      onTap: () => setState(() => _heroIndex = index),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        width: index == _heroIndex % pool.length ? 18 : 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: index == _heroIndex % pool.length ? Colors.white : Colors.white54,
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
    final favoriteOrder = <String, int>{
      for (var index = 0; index < appState.activeUser.favoriteIds.length; index++)
        appState.activeUser.favoriteIds[index]: index,
    };
    allFavoriteItems.sort((a, b) =>
        (favoriteOrder[a.id] ?? 1 << 30).compareTo(favoriteOrder[b.id] ?? 1 << 30));
    allFavoriteSeries.sort((a, b) =>
        (favoriteOrder[a.id] ?? 1 << 30).compareTo(favoriteOrder[b.id] ?? 1 << 30));
    final allIds = <String>{
      ...allFavoriteItems.map((item) => item.id),
      ...allFavoriteSeries.map((show) => show.id),
    };
    final customIds = appState.activeUser.favoriteCollections[_favoriteFilter]?.toSet();
    final filterIds = customIds ?? allIds;
    final favoriteItems = allFavoriteItems
        .where((item) => filterIds.contains(item.id))
        .toList();
    final favoriteSeries = allFavoriteSeries
        .where((show) => filterIds.contains(show.id))
        .toList();
    final filterNames = ['Todos', ...appState.activeUser.favoriteCollections.keys];

    Widget filterChip(String name) {
      final selected = _favoriteFilter == name;
      return TvFocusable(
        borderRadius: 10,
        focusScale: 1.04,
        onActivate: () => setState(() => _favoriteFilter = name),
        builder: (_, focused) => AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          decoration: BoxDecoration(
            color: focused || selected ? const Color(0xFF281735) : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: focused || selected ? const Color(0xFFB58BFF) : const Color(0x55333338)),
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
        height: portrait ? height + 34 : height + 10,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppleTvFocusCard(
                  item: item,
                  width: width,
                  height: height,
                  isPortraitPoster: portrait,
                  showBadge: !portrait,
                  showPortraitTitle: false,
                  isFavorite: true,
                  onSelect: onSelect,
                ),
                if (portrait) ...[
                  const SizedBox(height: 8),
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: Colors.white,
                    ),
                  ),
                ],
              ],
            ),
            Positioned(
              top: 7,
              right: 7,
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
      padding: const EdgeInsets.fromLTRB(14, 34, 42, 64),
      children: [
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
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  color: focused ? Colors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: focused ? Colors.white : const Color(0x55333338)),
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
        const SizedBox(height: 16),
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
          Text(
            favoriteItems.any((item) => item.contentType == MediaContentType.live)
                ? 'Filmes e canais'
                : 'Filmes',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 386,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(right: 42),
              itemCount: favoriteItems.length,
              separatorBuilder: (_, __) => const SizedBox(width: 16),
              itemBuilder: (_, index) {
                final item = favoriteItems[index];
                final portrait = item.contentType != MediaContentType.live;
                return favoriteCard(
                  item: item,
                  width: portrait ? 232 : 238,
                  height: portrait ? 348 : 134,
                  portrait: portrait,
                  onSelect: () => _openItemSmart(item),
                );
              },
            ),
          ),
        ],
        if (favoriteSeries.isNotEmpty) ...[
          if (favoriteItems.isNotEmpty) const SizedBox(height: 51),
          const Text('Séries', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          SizedBox(
            height: 386,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(right: 42),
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
                  width: 232,
                  height: 348,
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
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: focused ? Colors.white : const Color(0xAA777777),
                  shape: BoxShape.circle,
                  border: Border.all(color: focused ? Colors.white : Colors.white24),
                ),
                child: Icon(icon, size: 14, color: focused ? Colors.black : Colors.white),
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
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                  color: Color(0xFFF5F5F7),
                ),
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
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                      color: focused ? const Color(0xFF111114) : const Color(0xFFF5F5F7),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'Ver todos',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: focused ? const Color(0xAA111114) : Colors.white54,
                    ),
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

class _HeroActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onActivate;
  final bool primary;
  final FocusNode? focusNode;
  final VoidCallback? onMoveLeft;

  const _HeroActionButton({
    required this.icon,
    required this.label,
    required this.onActivate,
    this.primary = false,
    this.focusNode,
    this.onMoveLeft,
  });

  @override
  Widget build(BuildContext context) => TvFocusable(
        focusNode: focusNode,
        borderRadius: 9,
        focusScale: 1.04,
        onActivate: onActivate,
        onMoveLeft: onMoveLeft,
        // A seta ◀ no botão principal do destaque abre a barra global.
        prioritizeDirectionalCallbacks: true,
        builder: (_, focused) => AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 15),
          decoration: BoxDecoration(
            color: primary || focused ? Colors.white : Colors.white.withOpacity(0.16),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: primary || focused ? Colors.white : Colors.white38),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 19, color: primary || focused ? const Color(0xFF24182D) : Colors.white),
              const SizedBox(width: 7),
              Text(label, style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: primary || focused ? const Color(0xFF24182D) : Colors.white,
              )),
            ],
          ),
        ),
      );
}

class _HomeShelfEntry {
  final String id;
  final IptvItem? movie;
  final SeriesShow? series;

  const _HomeShelfEntry({
    required this.id,
    this.movie,
    this.series,
  });

  IptvItem toCardItem() {
    if (movie != null) return movie!;
    final show = series!;
    return IptvItem(
      id: show.id,
      title: show.title,
      streamUrl: '',
      groupTitle: show.groupTitle,
      contentType: MediaContentType.series,
      logoUrl: show.posterUrl,
      backdropUrl: show.backdropUrl,
      qualityBadges: show.qualityBadges,
      sourceProfileId: show.sourceProfileId,
      addedTimestamp: show.addedTimestamp,
      castNames: show.castNames,
      director: show.director,
      rating: show.rating,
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
        width: 278,
        height: 142,
        padding: const EdgeInsets.all(24),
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
  final String? posterUrl;
  final String? synopsis;
  final double rating;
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
    this.posterUrl,
    this.synopsis,
    this.rating = 0.0,
    this.qualityBadges = const [],
    this.movieItem,
    this.seriesShow,
  });
}
