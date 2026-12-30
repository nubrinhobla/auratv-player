import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../core/dvr/dvr_recording_service.dart';
import '../../core/iptv/catchup_url_builder.dart';
import 'cinema_player_screen.dart';
import '../../core/input/spatial_focus_helper.dart';
import '../../core/input/tv_device_layout.dart';
import '../../core/iptv/epg_service.dart';
import '../../core/models/iptv_models.dart';
import '../../core/player/aura_player_engine.dart';
import '../../core/storage/playlist_repository.dart';
import '../../core/theme/apple_tv_theme.dart';
import '../widgets/tv_focusable.dart';

class _LiveGroupEntry {
  final String key;
  final String label;
  final IconData icon;
  final int count;

  const _LiveGroupEntry({
    required this.key,
    required this.label,
    required this.icon,
    required this.count,
  });
}

/// Hub de TV ao Vivo em 3 painéis estilo TiviMate / o3IPTV / Apple TV+:
/// - Barra 1 (Esquerda): Grupos (Favoritos -> Recentes -> Todos -> ordem exata da lista IPTV)
/// - Barra 2 (Centro): Abre ao clicar/selecionar um grupo, exibindo os canais do grupo
/// - Painel 3 (Direita): Miniatura ao vivo (topo) exibindo o canal selecionado + EPG em lista (Agora + Próximos programas)
class LiveTvHubScreen extends ConsumerStatefulWidget {
  final void Function(IptvItem channel, List<IptvItem> groupChannels) onOpenFullscreen;
  final VoidCallback onBackToMainMenu;
  final String? initialGroupKey;

  const LiveTvHubScreen({
    super.key,
    required this.onOpenFullscreen,
    required this.onBackToMainMenu,
    this.initialGroupKey,
  });

  @override
  ConsumerState<LiveTvHubScreen> createState() => _LiveTvHubScreenState();
}

class _LiveTvHubScreenState extends ConsumerState<LiveTvHubScreen> {
  static const _kFavorites = '__favorites__';
  static const _kRecent = '__recent__';
  static const _kHistory = '__history__';
  static const _kReplay = '__replay__';
  static const _kAll = '__all__';

  String? _selectedGroupKey;

  IptvItem? _previewChannel;
  String _searchText = '';
  String _groupSearchText = '';
  bool _groupsAlphabetical = false;
  bool _channelsAlphabetical = false;
  bool _favoritesOnly = false;
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _groupSearchCtrl = TextEditingController();

  AuraPlayerEngine? _previewEngine;
  bool _previewMuted = false;
  bool _previewLoading = false;
  bool _previewStartupQueued = false;
  bool _disposed = false;
  Timer? _previewDebounce;

  final FocusNode _activeGroupFocusNode = FocusNode(debugLabel: 'live_active_group');
  final FocusNode _groupsScopeNode = FocusNode(debugLabel: 'live_groups_scope');
  final FocusNode _channelsScopeNode = FocusNode(debugLabel: 'live_channels_scope');
  final FocusNode _rightScopeNode = FocusNode(debugLabel: 'live_right_scope');
  final FocusNode _fullscreenBtnFocusNode = FocusNode(debugLabel: 'live_fullscreen_btn');

  @override
  void initState() {
    super.initState();
    _selectedGroupKey = widget.initialGroupKey ?? _kAll;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        SpatialFocusHelper.focusSidebar(_activeGroupFocusNode, _groupsScopeNode);
      }
    });
  }

  Future<void> _stopAndDisposePreview() async {
    _previewDebounce?.cancel();
    final eng = _previewEngine;
    _previewEngine = null;
    if (eng != null) {
      try {
        await eng.setVolume(0);
        await eng.pause();
        await eng.dispose();
      } catch (_) {}
    }
  }

  Future<void> _tunePreviewChannel(IptvItem channel) async {
    if (_disposed) return;
    if (_previewChannel?.id == channel.id && _previewEngine != null) return;

    setState(() {
      _previewChannel = channel;
      _previewLoading = true;
    });

    try {
      if (_previewEngine == null) {
        final av = ref.read(appStateProvider).avSettings.copyWith(
              audioPassthrough: false,
              enableLiveTimeshift: false,
            );
        final eng = AuraPlayerEngine.createForCurrentPlatform(av);
        await eng.initialize(av);
        if (_disposed) {
          await eng.dispose();
          return;
        }
        _previewEngine = eng;
        await _previewEngine!.setVolume(_previewMuted ? 0 : 100);
      }
      await _previewEngine!.open(channel);
      if (mounted && !_disposed) {
        setState(() => _previewLoading = false);
      }
    } catch (_) {
      if (mounted && !_disposed) {
        setState(() => _previewLoading = false);
      }
    }
  }

  void _schedulePreviewOnFocus(IptvItem channel) {
    _previewDebounce?.cancel();
    _previewDebounce = Timer(const Duration(milliseconds: 420), () {
      if (mounted && !_disposed && _previewChannel?.id != channel.id) {
        _tunePreviewChannel(channel);
      }
    });
  }

  Future<void> _openFullscreenNow(IptvItem channel, List<IptvItem> groupChannels) async {
    ref.read(appStateProvider.notifier).recordWatchProgress(
          itemId: channel.id,
          positionMs: 1000,
          durationMs: 0,
          item: channel,
        );
    await _stopAndDisposePreview();
    if (mounted) {
      widget.onOpenFullscreen(channel, groupChannels);
    }
  }

  Future<void> _openReplayProgram(IptvItem channel, EpgProgram prog) async {
    final appState = ref.read(appStateProvider);
    final profile = appState.profiles
            .where((item) => item.id == channel.sourceProfileId)
            .firstOrNull ??
        (appState.profiles.length == 1 ? appState.profiles.first : null);
    final replayItem = CatchupUrlBuilder.buildReplayItem(
      channel: channel,
      program: prog,
      profile: profile,
    );
    if (replayItem == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Este canal não disponibiliza link de programação retroativa no provedor IPTV.'),
          ),
        );
      }
      return;
    }
    await _stopAndDisposePreview();
    if (mounted) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => CinemaPlayerScreen(item: replayItem),
        ),
      );
    }
  }

  Future<void> _askToSearchChannels() async {
    final controller = TextEditingController(text: _searchText);
    final query = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF171719),
        title: const Text('Perguntar'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Ex.: SporTV ou notícias'),
          onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('Buscar')),
        ],
      ),
    );
    controller.dispose();
    if (query == null || !mounted) return;
    _searchCtrl.text = query;
    setState(() => _searchText = query);
  }

  void _selectGroup(String key, List<IptvItem> groupChannels) {
    final changed = _selectedGroupKey != key;
    if (changed) {
      setState(() {
        _selectedGroupKey = key;
        _searchText = '';
        _favoritesOnly = false;
        _searchCtrl.clear();
      });
      if (groupChannels.isNotEmpty) {
        _tunePreviewChannel(groupChannels.first);
      } else {
        _previewChannel = null;
        _stopAndDisposePreview();
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          SpatialFocusHelper.focusBestVisibleInNode(
            _channelsScopeNode,
            context,
            minRightX: 250.0,
          );
        }
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    } else {
      SpatialFocusHelper.focusBestVisibleInNode(
        _channelsScopeNode,
        context,
        minRightX: 250.0,
      );
    }
  }

  void _focusBackToGroups() {
    SpatialFocusHelper.focusSidebar(_activeGroupFocusNode, _groupsScopeNode);
  }

  void _focusRightPanel() {
    if (_fullscreenBtnFocusNode.context != null && _fullscreenBtnFocusNode.canRequestFocus) {
      _fullscreenBtnFocusNode.requestFocus();
      return;
    }
    SpatialFocusHelper.focusBestVisibleInNode(
      _rightScopeNode,
      context,
      minRightX: 560.0,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _previewDebounce?.cancel();
    _searchCtrl.dispose();
    _groupSearchCtrl.dispose();
    _activeGroupFocusNode.dispose();
    _groupsScopeNode.dispose();
    _channelsScopeNode.dispose();
    _rightScopeNode.dispose();
    _fullscreenBtnFocusNode.dispose();
    final eng = _previewEngine;
    _previewEngine = null;
    if (eng != null) {
      eng.setVolume(0);
      eng.pause();
      eng.dispose();
    }
    super.dispose();
  }

  KeyEventResult _handleBackKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final k = event.logicalKey;
    if (k == LogicalKeyboardKey.escape ||
        k == LogicalKeyboardKey.goBack ||
        k == LogicalKeyboardKey.gameButtonB) {
      if (_rightScopeNode.hasFocus) {
        SpatialFocusHelper.focusBestVisibleInNode(
          _channelsScopeNode,
          context,
          minRightX: 250.0,
        );
        return KeyEventResult.handled;
      }
      if (_channelsScopeNode.hasFocus) {
        _focusBackToGroups();
        return KeyEventResult.handled;
      }
      if (_selectedGroupKey != null) {
        setState(() => _selectedGroupKey = null);
        _stopAndDisposePreview();
        return KeyEventResult.handled;
      }
      widget.onBackToMainMenu();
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
    final epg = appState.epgByChannel;
    final now = DateTime.now();
    final timeFmt = DateFormat('HH:mm');
    final q = _searchText.trim().toLowerCase();

    // Ordem exata da lista IPTV
    final allLive = appState.visibleItems
        .where((i) => i.contentType == MediaContentType.live)
        .toList();
    final providerChannelNumbers = <String, int>{
      for (var index = 0; index < allLive.length; index++) allLive[index].id: index + 1,
    };
    final favLive = allLive.where((i) => favSet.contains(i.id)).toList();
    final recentLive = allLive.where((i) => hist.containsKey(i.id)).toList()
      ..sort((a, b) => hist[b.id]!.updatedAt.compareTo(hist[a.id]!.updatedAt));
    final replayLive = allLive.where(CatchupUrlBuilder.hasCatchupSupport).toList();

    final seenGroups = <String>{};
    final orderedGroups = <String>[];
    final countsByGroup = <String, int>{};
    for (final ch in allLive) {
      if (seenGroups.add(ch.groupTitle)) orderedGroups.add(ch.groupTitle);
      countsByGroup[ch.groupTitle] = (countsByGroup[ch.groupTitle] ?? 0) + 1;
    }

    final groupEntries = <_LiveGroupEntry>[
      _LiveGroupEntry(
        key: _kFavorites,
        label: 'Favoritos',
        icon: Icons.favorite_rounded,
        count: favLive.length,
      ),
      _LiveGroupEntry(
        key: _kRecent,
        label: 'Assistidos recentemente',
        icon: Icons.history_rounded,
        count: recentLive.take(15).length,
      ),
      _LiveGroupEntry(
        key: _kAll,
        label: 'Todos os canais',
        icon: Icons.live_tv_rounded,
        count: allLive.length,
      ),
      if (replayLive.isNotEmpty)
        _LiveGroupEntry(
          key: _kReplay,
          label: 'Canais com Replay',
          icon: Icons.replay_rounded,
          count: replayLive.length,
        ),
      for (final g in orderedGroups)
        _LiveGroupEntry(
          key: g,
          label: g,
          icon: Icons.tv_rounded,
          count: countsByGroup[g] ?? 0,
        ),
    ];
    final groupQuery = _groupSearchText.trim().toLowerCase();
    final pinnedGroupKeys = {_kFavorites, _kRecent, _kAll};
    final pinnedGroups = groupEntries.where((entry) => pinnedGroupKeys.contains(entry.key));
    final channelGroups = groupEntries.where((entry) => !pinnedGroupKeys.contains(entry.key)).toList();
    if (_groupsAlphabetical) {
      channelGroups.sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    }
    final visibleGroupEntries = [
      ...pinnedGroups,
      ...channelGroups,
    ].where((entry) => groupQuery.isEmpty || entry.label.toLowerCase().contains(groupQuery)).toList();

    List<IptvItem> channelsForGroupKey(String key) {
      if (key == _kFavorites) return favLive;
      if (key == _kRecent) return recentLive.take(15).toList();
      if (key == _kHistory) return recentLive;
      if (key == _kReplay) return replayLive;
      if (key == _kAll) return allLive;
      return allLive.where((c) => c.groupTitle == key).toList();
    }

    final activeGroupChannels = _selectedGroupKey != null
        ? channelsForGroupKey(_selectedGroupKey!)
        : const <IptvItem>[];

    final filteredChannels = activeGroupChannels.where((channel) {
      final matchesSearch = q.isEmpty || channel.title.toLowerCase().contains(q);
      final matchesFavoriteFilter = !_favoritesOnly || favSet.contains(channel.id);
      return matchesSearch && matchesFavoriteFilter;
    }).toList();
    if (_channelsAlphabetical) {
      filteredChannels.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    }

    final activeGroupLabel = _selectedGroupKey != null
        ? groupEntries
            .firstWhere(
              (e) => e.key == _selectedGroupKey,
              orElse: () => groupEntries.first,
            )
            .label
        : 'Selecione um Grupo';

    final currentPreview = _previewChannel ??
        (filteredChannels.isNotEmpty ? filteredChannels.first : null);
    if (!_previewStartupQueued && filteredChannels.isNotEmpty) {
      _previewStartupQueued = true;
      final initialPreview = filteredChannels.first;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_disposed && _previewChannel == null) {
          _tunePreviewChannel(initialPreview);
        }
      });
    }

    return Focus(
      onKeyEvent: _handleBackKey,
      child: LayoutBuilder(builder: (context, constraints) => Row(
        children: [
          // =================================================================
          // BARRA 1: GRUPOS DE TV AO VIVO
          // =================================================================
          Focus(
            focusNode: _groupsScopeNode,
            skipTraversal: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 0, 12),
              child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: TvDeviceLayout.isAndroidTv ? 0 : 24, sigmaY: TvDeviceLayout.isAndroidTv ? 0 : 24),
                  child: Container(
                    width: TvDeviceLayout.fixedSidebar
                        ? (constraints.maxWidth * 0.23).clamp(112.0, 205.0).toDouble()
                        : 262,
                    decoration: BoxDecoration(
                      color: const Color(0xF0141415),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFF242426)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
                          child: Row(
                            children: [
                              Expanded(
                                child: SizedBox(
                                  height: 36,
                                  child: TextField(
                                    controller: _groupSearchCtrl,
                                    onChanged: (value) => setState(() => _groupSearchText = value),
                                    style: const TextStyle(fontSize: 12, color: Colors.white),
                                    decoration: InputDecoration(
                                      isDense: true,
                                      prefixIcon: const Icon(Icons.search_rounded, size: 16, color: Colors.white60),
                                      hintText: 'Buscar categorias',
                                      hintStyle: const TextStyle(fontSize: 12, color: Colors.white54),
                                      filled: true,
                                      fillColor: const Color(0xFF202022),
                                      contentPadding: const EdgeInsets.symmetric(vertical: 8),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(9),
                                        borderSide: BorderSide.none,
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(9),
                                        borderSide: BorderSide.none,
                                      ),
                                      focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(9),
                                        borderSide: const BorderSide(color: Color(0xFF8B5CF6)),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              SizedBox(
                                width: 36,
                                height: 36,
                                child: IconButton(
                                  tooltip: _groupsAlphabetical ? 'Ordem do provedor' : 'Ordem alfabética',
                                  onPressed: () => setState(() => _groupsAlphabetical = !_groupsAlphabetical),
                                  icon: Icon(
                                    _groupsAlphabetical ? Icons.sort_by_alpha_rounded : Icons.swap_vert_rounded,
                                    size: 17,
                                    color: Colors.white,
                                  ),
                                  style: IconButton.styleFrom(
                                    side: const BorderSide(color: Color(0xFF37373A)),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                                    padding: EdgeInsets.zero,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: ListView.separated(
                            padding: const EdgeInsets.fromLTRB(10, 0, 10, 14),
                            itemCount: visibleGroupEntries.length,
                            separatorBuilder: (_, idx) => idx == 2
                                ? const Padding(
                                    padding: EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                    child: Divider(height: 1, color: Color(0xFF303033)),
                                  )
                                : const SizedBox(height: 3),
                            itemBuilder: (_, idx) {
                              final entry = visibleGroupEntries[idx];
                              final isSelected = entry.key == _selectedGroupKey;
                              final isAnchor = isSelected;
                              return TvFocusable(
                                focusNode: isAnchor ? _activeGroupFocusNode : null,
                                autofocus: isAnchor,
                                borderRadius: 13,
                                focusScale: 1.025,
                                onActivate: () =>
                                    _selectGroup(entry.key, channelsForGroupKey(entry.key)),
                                onMoveRight: () =>
                                    _selectGroup(entry.key, channelsForGroupKey(entry.key)),
                                builder: (_, focused) {
                                  final active = isSelected || focused;
                                  return AnimatedContainer(
                                    duration: const Duration(milliseconds: 140),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 10,
                                    ),
                                    decoration: BoxDecoration(
                                      color: active
                                          ? const Color(0xFFF5F5F7)
                                          : Colors.transparent,
                                      borderRadius: BorderRadius.circular(13),
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          entry.icon,
                                          size: 17,
                                          color: active
                                              ? const Color(0xFF111114)
                                              : (entry.key == _kFavorites
                                                  ? AppleTvColors.liveRed
                                                  : const Color(0xC8FFFFFF)),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            entry.label,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              fontWeight:
                                                  active ? FontWeight.w700 : FontWeight.w500,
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
            ),
          ),

          // =================================================================
          // SE NENHUM GRUPO FOI CLICADO AINDA: PROMPT ELEGANTE PARA SELECIONAR
          // =================================================================
          if (_selectedGroupKey == null)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(22),
                      decoration: BoxDecoration(
                        color: const Color(0x1AFFFFFF),
                        shape: BoxShape.circle,
                        border: Border.all(color: const Color(0x28FFFFFF)),
                      ),
                      child: const Icon(
                        Icons.live_tv_rounded,
                        size: 56,
                        color: AppleTvColors.hdrCyan,
                      ),
                    ),
                    const SizedBox(height: 18),
                    const Text(
                      'Selecione um grupo de canais à esquerda',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Pressione OK ou ▶ em qualquer grupo para abrir os canais, a miniatura ao vivo e a grade EPG.',
                      style: TextStyle(fontSize: 14, color: Colors.white60),
                    ),
                  ],
                ),
              ),
            )
          else ...[
            // ===============================================================
            // BARRA 2: CANAIS DO GRUPO SELECIONADO
            // ===============================================================
            Focus(
              focusNode: _channelsScopeNode,
              skipTraversal: true,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 0, 12),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: TvDeviceLayout.isAndroidTv ? 0 : 18, sigmaY: TvDeviceLayout.isAndroidTv ? 0 : 18),
                    child: Container(
                      width: TvDeviceLayout.fixedSidebar
                          ? (constraints.maxWidth * 0.36).clamp(140.0, 450.0).toDouble()
                          : MediaQuery.sizeOf(context).width * 0.44,
                      decoration: BoxDecoration(
                        color: Colors.transparent,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.transparent),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                            child: Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _searchCtrl,
                                    onChanged: (value) => setState(() {
                                      _searchText = value;
                                      _previewChannel = null;
                                      _previewStartupQueued = false;
                                    }),
                                    onSubmitted: (_) => FocusScope.of(context).unfocus(),
                                    style: const TextStyle(fontSize: 12, color: Colors.white),
                                    decoration: InputDecoration(
                                      isDense: true,
                                      prefixIcon: const Icon(Icons.search_rounded, size: 17, color: Colors.white60),
                                      hintText: 'Buscar canais',
                                      hintStyle: const TextStyle(fontSize: 12, color: Colors.white60),
                                      filled: true,
                                      fillColor: const Color(0xFF171719),
                                      contentPadding: const EdgeInsets.symmetric(vertical: 9),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(9),
                                        borderSide: const BorderSide(color: Color(0xFF252528)),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(9),
                                        borderSide: const BorderSide(color: Color(0xFF252528)),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  height: 36,
                                  child: FilledButton.icon(
                                    onPressed: _askToSearchChannels,
                                    style: FilledButton.styleFrom(
                                      backgroundColor: const Color(0xFF251832),
                                      foregroundColor: const Color(0xFFD7AEFF),
                                      side: const BorderSide(color: Color(0xFF573B6C)),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                                      padding: const EdgeInsets.symmetric(horizontal: 12),
                                    ),
                                    icon: const Icon(Icons.auto_awesome_rounded, size: 14),
                                    label: const Text('Perguntar', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 0, 10, 8),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Canais | $activeGroupLabel',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white),
                                  ),
                                ),
                                Text(
                                  '${filteredChannels.length} canais',
                                  style: const TextStyle(fontSize: 10, color: Color(0xFF9A9A9E)),
                                ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                            child: Row(
                              children: [
                                OutlinedButton.icon(
                                  onPressed: () => setState(() => _channelsAlphabetical = !_channelsAlphabetical),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.white,
                                    side: const BorderSide(color: Color(0xFF39393C)),
                                    minimumSize: const Size(0, 32),
                                    padding: const EdgeInsets.symmetric(horizontal: 10),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                  icon: const Icon(Icons.swap_vert_rounded, size: 15),
                                  label: Text(_channelsAlphabetical ? 'Ordem alfabética' : 'Ordem do provedor', style: const TextStyle(fontSize: 10)),
                                ),
                                const Spacer(),
                                IconButton(
                                  tooltip: _favoritesOnly ? 'Mostrar todos' : 'Filtrar favoritos',
                                  onPressed: () {
                                    final enabled = !_favoritesOnly;
                                    setState(() => _favoritesOnly = enabled);
                                    if (enabled) {
                                      final favorites = activeGroupChannels.where((channel) => favSet.contains(channel.id)).toList();
                                      if (favorites.isNotEmpty) _tunePreviewChannel(favorites.first);
                                    }
                                  },
                                  icon: Icon(_favoritesOnly ? Icons.favorite_rounded : Icons.favorite_border_rounded, size: 17),
                                  color: _favoritesOnly ? const Color(0xFFB58BFF) : Colors.white,
                                  visualDensity: VisualDensity.compact,
                                ),
                                IconButton(
                                  tooltip: 'Exibição em lista',
                                  onPressed: () {},
                                  icon: const Icon(Icons.view_list_rounded, size: 18),
                                  color: const Color(0xFFB58BFF),
                                  style: IconButton.styleFrom(backgroundColor: const Color(0xFF21182B)),
                                  visualDensity: VisualDensity.compact,
                                ),
                                IconButton(
                                  tooltip: 'Exibição em grade',
                                  onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('A visualização em grade ainda não está disponível.')),
                                  ),
                                  icon: const Icon(Icons.grid_view_rounded, size: 16),
                                  color: Colors.white,
                                  visualDensity: VisualDensity.compact,
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: filteredChannels.isEmpty
                                ? const Center(
                                    child: Text(
                                      'Nenhum canal neste grupo.',
                                      style: TextStyle(color: Colors.white54),
                                    ),
                                  )
                                : ListView.separated(
                                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 14),
                                    itemCount: filteredChannels.length,
                                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                                    itemBuilder: (_, idx) {
                                      final ch = filteredChannels[idx];
                                      final isCurrent = currentPreview?.id == ch.id;
                                      final progs = EpgService.programsForChannel(ch, epg);
                                      final nowProg = EpgService.currentProgram(progs, now);

                                      return TvFocusable(
                                        borderRadius: 13,
                                        focusScale: 1.02,
                                        onFocusChanged: (f) {
                                          if (f) _schedulePreviewOnFocus(ch);
                                        },
                                        onActivate: () {
                                          if (_previewChannel?.id == ch.id) {
                                            _openFullscreenNow(ch, filteredChannels);
                                          } else {
                                            _tunePreviewChannel(ch);
                                          }
                                        },
                                        onMoveLeft: _focusBackToGroups,
                                        onMoveRight: _focusRightPanel,
                                        builder: (_, focused) => AnimatedContainer(
                                          duration: const Duration(milliseconds: 140),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 8,
                                          ),
                                          decoration: BoxDecoration(
                                            color: focused || isCurrent
                                                ? const Color(0xFFF5F4F7)
                                                : Colors.transparent,
                                            borderRadius: BorderRadius.circular(10),
                                            border: Border.all(
                                              color: focused || isCurrent
                                                  ? const Color(0xFFB58BFF)
                                                  : Colors.transparent,
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              SizedBox(
                                                width: 28,
                                                child: Text(
                                                  '${providerChannelNumbers[ch.id] ?? idx + 1}',
                                                  style: TextStyle(
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.w800,
                                                    color: focused
                                                        ? const Color(0x88111114)
                                                        : Colors.white54,
                                                  ),
                                                ),
                                              ),
                                              ClipRRect(
                                                borderRadius: BorderRadius.circular(8),
                                                child: Container(
                                                  width: 72,
                                                  height: 40,
                                                  color: const Color(0xFFF0F0F2),
                                                  child: ch.logoUrl != null &&
                                                          ch.logoUrl!.isNotEmpty
                                                      ? Image.network(
                                                          ch.logoUrl!,
                                                          fit: BoxFit.contain,
                                                          errorBuilder: (_, __, ___) => Icon(
                                                            Icons.tv_rounded,
                                                            size: 16,
                                                            color: focused
                                                                ? Colors.black54
                                                                : Colors.white38,
                                                          ),
                                                        )
                                                      : Icon(
                                                          Icons.tv_rounded,
                                                          size: 16,
                                                          color: focused
                                                              ? Colors.black54
                                                              : Colors.white38,
                                                        ),
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    Row(
                                                      children: [
                                                        Expanded(
                                                          child: Text(
                                                            ch.title,
                                                            maxLines: 1,
                                                            overflow: TextOverflow.ellipsis,
                                                            style: TextStyle(
                                                              fontSize: 13.5,
                                                              fontWeight: FontWeight.w700,
                                                              color: focused || isCurrent
                                                                  ? const Color(0xFF805AA0)
                                                                  : Colors.white,
                                                            ),
                                                          ),
                                                        ),
                                                        if (favSet.contains(ch.id))
                                                          const Padding(
                                                            padding: EdgeInsets.only(left: 4),
                                                            child: Icon(
                                                              Icons.favorite_rounded,
                                                              size: 13,
                                                              color: AppleTvColors.liveRed,
                                                            ),
                                                          ),
                                                      ],
                                                    ),
                                                    const SizedBox(height: 3),
                                                    Text(
                                                      nowProg?.title ?? 'Programação ${ch.groupTitle}',
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 11,
                                                        color: focused || isCurrent
                                                            ? const Color(0xFF8A64A7)
                                                            : const Color(0xFF858589),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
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
                ),
              ),
            ),

            // ===============================================================
            // PAINEL 3 (DIREITA): MINIATURA AO VIVO (TOPO) + EPG EM LISTA (ABAIXO)
            // ===============================================================
            Expanded(
              child: Focus(
                focusNode: _rightScopeNode,
                skipTraversal: true,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF111112),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFF252528)),
                    ),
                    child: currentPreview == null
                        ? const Center(
                            child: Text(
                              'Selecione um canal para visualizar.',
                              style: TextStyle(color: Colors.white54),
                            ),
                          )
                        : _buildRightPreviewAndEpg(
                            channel: currentPreview,
                            groupChannels: filteredChannels,
                            epg: epg,
                            now: now,
                            timeFmt: timeFmt,
                            isFavorite: favSet.contains(currentPreview.id),
                          ),
                  ),
                ),
              ),
            ),
          ],
        ],
      )),
    );
  }

  Widget _buildRightPreviewAndEpg({
    required IptvItem channel,
    required List<IptvItem> groupChannels,
    required Map<String, List<EpgProgram>> epg,
    required DateTime now,
    required DateFormat timeFmt,
    required bool isFavorite,
  }) {
    final progs = EpgService.programsForChannel(channel, epg);
    final nowProg = EpgService.currentProgram(progs, now);
    final upcoming = progs.where((p) => p.start.isAfter(now)).take(20).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // TOPO: MINIATURA AO VIVO 16:9 + CONTROLES RÁPIDOS
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TvFocusable(
                focusNode: _fullscreenBtnFocusNode,
                borderRadius: 20,
                focusScale: 1.015,
                onMoveLeft: () => SpatialFocusHelper.focusBestVisibleInNode(
                  _channelsScopeNode,
                  context,
                  minRightX: 250.0,
                ),
                onActivate: () => _openFullscreenNow(channel, groupChannels),
                builder: (_, focused) => AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      color: Colors.black,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (_previewEngine != null)
                            _previewEngine!.buildVideoSurface(context)
                          else
                            const Center(
                              child: Icon(
                                Icons.live_tv_rounded,
                                size: 48,
                                color: Colors.white24,
                              ),
                            ),
                          if (_previewLoading)
                            const Center(
                              child: CircularProgressIndicator(
                                color: Colors.white,
                                strokeWidth: 2.5,
                              ),
                            ),
                          Positioned(
                            top: 10,
                            right: 10,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: Colors.black.withOpacity(0.72),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                channel.qualityBadges.isNotEmpty
                                    ? channel.qualityBadges.first
                                    : 'AO VIVO',
                                style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: Colors.white),
                              ),
                            ),
                          ),
                          Positioned(
                            left: 10,
                            bottom: 10,
                            child: GestureDetector(
                              onTap: () {
                                setState(() => _previewMuted = !_previewMuted);
                                _previewEngine?.setVolume(_previewMuted ? 0 : 100);
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                                decoration: BoxDecoration(
                                  color: Colors.black.withOpacity(0.72),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(_previewMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded, size: 13, color: Colors.white),
                                    const SizedBox(width: 5),
                                    Text(
                                      _previewMuted ? 'Prévia sem áudio' : 'Áudio da pré-visualização',
                                      style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: Colors.white),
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
                ),
              ),
            ),
          ],
        ),

        const SizedBox(height: 10),

        // ABAIXO: PROGRAMAÇÃO AO VIVO + LISTA EPG DE PROGRAMAS FUTUROS
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(0),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: const BoxDecoration(color: Colors.transparent),
              child: ListView(
                children: [
                  Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(5),
                        child: Container(
                          width: 38,
                          height: 30,
                          color: const Color(0xFFF1F1F3),
                          child: channel.logoUrl != null && channel.logoUrl!.isNotEmpty
                              ? Image.network(channel.logoUrl!, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Icon(Icons.tv_rounded, size: 16, color: Colors.black54))
                              : const Icon(Icons.tv_rounded, size: 16, color: Colors.black54),
                        ),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(channel.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Colors.white)),
                            const SizedBox(height: 2),
                            Text('Canais | ${channel.groupTitle}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, color: Color(0xFF96969B))),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (nowProg != null) ...[
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0x26FFFFFF),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            '${timeFmt.format(nowProg.start)} – ${timeFmt.format(nowProg.end)}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppleTvColors.hdrCyan,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          'Faltam ${nowProg.end.difference(now).inMinutes.clamp(0, 999)} min',
                          style: const TextStyle(fontSize: 12, color: Colors.white60),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      nowProg.title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(
                        value: nowProg.progressAt(now),
                        minHeight: 3,
                        backgroundColor: Colors.white12,
                        color: const Color(0xFFB58BFF),
                      ),
                    ),
                    if (nowProg.description != null && nowProg.description!.trim().isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        nowProg.description!,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          height: 1.35,
                          color: Colors.white70,
                        ),
                      ),
                    ],
                  ] else ...[
                    Text(
                      channel.title,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${channel.groupTitle} • Programação EPG não disponível no XMLTV para este canal.',
                      style: const TextStyle(fontSize: 13, color: Colors.white60),
                    ),
                  ],

                  if (CatchupUrlBuilder.hasCatchupSupport(channel)) ...[
                    Builder(
                      builder: (_) {
                        final pastReplayable = progs
                            .where((p) => p.end.isBefore(now) && CatchupUrlBuilder.canReplay(channel, p, now))
                            .toList()
                          ..sort((a, b) => b.start.compareTo(a.start));
                        final dateFmt = DateFormat('dd/MM HH:mm');
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (nowProg != null) ...[
                              const SizedBox(height: 12),
                              TvFocusable(
                                borderRadius: 10,
                                focusScale: 1.03,
                                onMoveLeft: () => SpatialFocusHelper.focusBestVisibleInNode(
                                  _channelsScopeNode,
                                  context,
                                  minRightX: 250.0,
                                ),
                                onActivate: () => _openReplayProgram(channel, nowProg),
                                builder: (_, focused) => Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                                  decoration: BoxDecoration(
                                    color: focused ? const Color(0xFFF5F5F7) : const Color(0x339B6DFF),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: focused ? Colors.white : AppleTvColors.accentPurple,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.replay_rounded,
                                        size: 17,
                                        color: focused ? const Color(0xFF111114) : AppleTvColors.hdrCyan,
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        'Assistir programa atual do início (Start-Over)',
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
                            if (pastReplayable.isNotEmpty) ...[
                              const SizedBox(height: 18),
                              Text(
                                'PROGRAMAÇÃO RETROATIVA — REPLAY (${channel.catchupDays ?? 3}d • OK para assistir)',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.8,
                                  color: AppleTvColors.hdrCyan,
                                ),
                              ),
                              const SizedBox(height: 10),
                              for (final rp in pastReplayable.take(25))
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 7),
                                  child: TvFocusable(
                                    borderRadius: 12,
                                    focusScale: 1.015,
                                    onMoveLeft: () => SpatialFocusHelper.focusBestVisibleInNode(
                                      _channelsScopeNode,
                                      context,
                                      minRightX: 250.0,
                                    ),
                                    onActivate: () => _openReplayProgram(channel, rp),
                                    builder: (_, focused) => Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                      decoration: BoxDecoration(
                                        color: focused
                                            ? const Color(0xFFF5F5F7)
                                            : const Color(0x1E9B6DFF),
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                          color: focused ? Colors.white : const Color(0x339B6DFF),
                                        ),
                                      ),
                                      child: Row(
                                        crossAxisAlignment: CrossAxisAlignment.center,
                                        children: [
                                          Icon(
                                            Icons.history_rounded,
                                            size: 16,
                                            color: focused ? AppleTvColors.accentPurple : AppleTvColors.hdrCyan,
                                          ),
                                          const SizedBox(width: 8),
                                          SizedBox(
                                            width: 98,
                                            child: Text(
                                              dateFmt.format(rp.start),
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w700,
                                                color: focused ? AppleTvColors.accentPurple : AppleTvColors.hdrCyan,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              rp.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w700,
                                                color: focused ? const Color(0xFF111114) : Colors.white,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            '▶ Replay',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w800,
                                              color: focused ? const Color(0xFF111114) : AppleTvColors.hdrCyan,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ],
                        );
                      },
                    ),
                  ],

                  const SizedBox(height: 18),
                  const Text(
                    'A seguir',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                      color: AppleTvColors.dolbyGold,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (upcoming.isEmpty)
                    const Text(
                      'Nenhum programa futuro listado para este canal no momento.',
                      style: TextStyle(fontSize: 13, color: Colors.white54),
                    )
                  else
                    for (final prog in upcoming)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 7),
                        child: TvFocusable(
                          borderRadius: 12,
                          focusScale: 1.015,
                          onMoveLeft: () => SpatialFocusHelper.focusBestVisibleInNode(
                            _channelsScopeNode,
                            context,
                            minRightX: 250.0,
                          ),
                          onActivate: () {
                            ref
                                .read(dvrControllerProvider.notifier)
                                .scheduleFromEpg(channel, prog);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Gravação DVR agendada: ${prog.title} (${timeFmt.format(prog.start)})',
                                ),
                              ),
                            );
                          },
                          builder: (_, focused) => Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: focused
                                  ? const Color(0xFFF5F5F7)
                                  : const Color(0x16FFFFFF),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  width: 96,
                                  child: Text(
                                    '${timeFmt.format(prog.start)} – ${timeFmt.format(prog.end)}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: focused
                                          ? AppleTvColors.accentPurple
                                          : AppleTvColors.hdrCyan,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        prog.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w700,
                                          color: focused
                                              ? const Color(0xFF111114)
                                              : Colors.white,
                                        ),
                                      ),
                                      if (prog.description != null &&
                                          prog.description!.trim().isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          prog.description!,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: focused
                                                ? const Color(0x99111114)
                                                : Colors.white60,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                Icon(
                                  Icons.fiber_manual_record_outlined,
                                  size: 16,
                                  color: focused
                                      ? AppleTvColors.liveRed
                                      : Colors.white38,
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
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            TvFocusable(
              borderRadius: 9,
              focusScale: 1.03,
              onMoveLeft: () => SpatialFocusHelper.focusBestVisibleInNode(_channelsScopeNode, context, minRightX: 250.0),
              onActivate: () => _openFullscreenNow(channel, groupChannels),
              builder: (_, focused) => Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                decoration: BoxDecoration(
                  color: focused ? const Color(0xFFF5F5F7) : Colors.white,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.play_arrow_rounded, size: 18, color: focused ? const Color(0xFF111114) : const Color(0xFF6F4C8C)),
                    const SizedBox(width: 5),
                    Text('Assistir agora', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: focused ? const Color(0xFF111114) : const Color(0xFF151515))),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            TvFocusable(
              borderRadius: 9,
              focusScale: 1.04,
              onActivate: () => ref.read(appStateProvider.notifier).toggleFavorite(channel.id),
              builder: (_, focused) => Container(
                width: 38,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: focused ? const Color(0xFFF5F5F7) : Colors.transparent,
                  border: Border.all(color: const Color(0xFF353538)),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded, size: 17, color: isFavorite ? const Color(0xFFE85865) : (focused ? const Color(0xFF111114) : Colors.white)),
              ),
            ),
            const SizedBox(width: 8),
            TvFocusable(
              borderRadius: 9,
              focusScale: 1.04,
              onActivate: () => ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Lembretes de programas ainda não estão configurados neste player.')),
              ),
              builder: (_, focused) => Container(
                width: 38,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: focused ? const Color(0xFFF5F5F7) : Colors.transparent,
                  border: Border.all(color: const Color(0xFF353538)),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(Icons.notifications_none_rounded, size: 17, color: focused ? const Color(0xFF111114) : Colors.white),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
