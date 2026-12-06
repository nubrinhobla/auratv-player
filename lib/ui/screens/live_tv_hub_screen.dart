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

  String? _selectedGroupKey; // null = só Barra 1; ao clicar em um grupo, abre Barra 2 + Preview!

  IptvItem? _previewChannel;
  String _searchText = '';
  final TextEditingController _searchCtrl = TextEditingController();

  AuraPlayerEngine? _previewEngine;
  bool _previewMuted = false;
  bool _previewLoading = false;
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
    if (widget.initialGroupKey != null) {
      _selectedGroupKey = widget.initialGroupKey;
    }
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
    final profile = appState.profiles.isNotEmpty ? appState.profiles.last : null;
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

  void _selectGroup(String key, List<IptvItem> groupChannels) {
    final changed = _selectedGroupKey != key;
    if (changed) {
      setState(() {
        _selectedGroupKey = key;
        _searchText = '';
        _searchCtrl.clear();
      });
      if (groupChannels.isNotEmpty) {
        _tunePreviewChannel(groupChannels.first);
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
        label: 'Canais Recentes',
        icon: Icons.play_circle_outline_rounded,
        count: recentLive.take(15).length,
      ),
      _LiveGroupEntry(
        key: _kHistory,
        label: 'Histórico de Canais',
        icon: Icons.history_rounded,
        count: recentLive.length,
      ),
      if (replayLive.isNotEmpty)
        _LiveGroupEntry(
          key: _kReplay,
          label: 'Canais com Replay',
          icon: Icons.replay_rounded,
          count: replayLive.length,
        ),
      _LiveGroupEntry(
        key: _kAll,
        label: 'Todos os Canais',
        icon: Icons.live_tv_rounded,
        count: allLive.length,
      ),
      for (final g in orderedGroups)
        _LiveGroupEntry(
          key: g,
          label: g,
          icon: Icons.tv_rounded,
          count: countsByGroup[g] ?? 0,
        ),
    ];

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

    final filteredChannels = q.isEmpty
        ? activeGroupChannels
        : activeGroupChannels
            .where((c) => c.title.toLowerCase().contains(q))
            .toList();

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

    return Focus(
      onKeyEvent: _handleBackKey,
      child: Row(
        children: [
          // =================================================================
          // BARRA 1: GRUPOS DE TV AO VIVO
          // =================================================================
          Focus(
            focusNode: _groupsScopeNode,
            skipTraversal: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 0, 18),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(26),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 34, sigmaY: 34),
                  child: Container(
                    width: 262,
                    decoration: BoxDecoration(
                      color: const Color(0xC81A1A1E),
                      borderRadius: BorderRadius.circular(26),
                      border: Border.all(color: const Color(0x26FFFFFF)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 14, 12, 8),
                          child: TvFocusable(
                            borderRadius: 14,
                            focusScale: 1.03,
                            onActivate: () async {
                              await _stopAndDisposePreview();
                              widget.onBackToMainMenu();
                            },
                            onMoveRight: _selectedGroupKey != null
                                ? () => SpatialFocusHelper.focusBestVisibleInNode(
                                      _channelsScopeNode,
                                      context,
                                      minRightX: 250.0,
                                    )
                                : null,
                            builder: (_, focused) => Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: focused
                                    ? const Color(0xFFF5F5F7)
                                    : const Color(0x1EFFFFFF),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.arrow_back_ios_new_rounded,
                                    size: 15,
                                    color: focused ? const Color(0xFF111114) : Colors.white,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Menu • TV ao Vivo',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: focused ? const Color(0xFF111114) : Colors.white,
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
                            'GRUPOS  (OK ou ▶ abrir canais)',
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
                            itemCount: groupEntries.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 3),
                            itemBuilder: (_, idx) {
                              final entry = groupEntries[idx];
                              final isSelected = entry.key == _selectedGroupKey;
                              final isAnchor = isSelected || (_selectedGroupKey == null && idx == 2);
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
                padding: const EdgeInsets.fromLTRB(12, 18, 0, 18),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(26),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
                    child: Container(
                      width: 344,
                      decoration: BoxDecoration(
                        color: const Color(0xD214151B),
                        borderRadius: BorderRadius.circular(26),
                        border: Border.all(color: const Color(0x26FFFFFF)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 16, 14, 10),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    activeGroupLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0x1EFFFFFF),
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                  child: Text(
                                    '${filteredChannels.length}',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white70,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                            child: TextField(
                              controller: _searchCtrl,
                              onChanged: (v) => setState(() => _searchText = v),
                              style: const TextStyle(fontSize: 13, color: Colors.white),
                              decoration: InputDecoration(
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 9,
                                ),
                                prefixIcon: const Icon(
                                  Icons.search_rounded,
                                  size: 17,
                                  color: Colors.white54,
                                ),
                                hintText: 'Filtrar canal...',
                                hintStyle: const TextStyle(
                                  fontSize: 12.5,
                                  color: Colors.white38,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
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
                                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 14),
                                    itemCount: filteredChannels.length,
                                    separatorBuilder: (_, __) => const SizedBox(height: 5),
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
                                            horizontal: 11,
                                            vertical: 10,
                                          ),
                                          decoration: BoxDecoration(
                                            color: focused
                                                ? const Color(0xFFF5F5F7)
                                                : (isCurrent
                                                    ? const Color(0x330A84FF)
                                                    : const Color(0x14FFFFFF)),
                                            borderRadius: BorderRadius.circular(13),
                                            border: Border.all(
                                              color: isCurrent && !focused
                                                  ? AppleTvColors.accentBlue
                                                  : Colors.transparent,
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              SizedBox(
                                                width: 28,
                                                child: Text(
                                                  '${idx + 1}'.padLeft(2, '0'),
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
                                                  width: 40,
                                                  height: 30,
                                                  color: focused
                                                      ? Colors.black12
                                                      : const Color(0x22FFFFFF),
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
                                                              color: focused
                                                                  ? const Color(0xFF111114)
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
                                                    if (nowProg != null) ...[
                                                      const SizedBox(height: 2),
                                                      Text(
                                                        nowProg.title,
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: TextStyle(
                                                          fontSize: 11.5,
                                                          color: focused
                                                              ? const Color(0x99111114)
                                                              : Colors.white60,
                                                        ),
                                                      ),
                                                      const SizedBox(height: 4),
                                                      ClipRRect(
                                                        borderRadius: BorderRadius.circular(99),
                                                        child: LinearProgressIndicator(
                                                          value: nowProg.progressAt(now),
                                                          minHeight: 2.5,
                                                          backgroundColor: focused
                                                              ? Colors.black12
                                                              : Colors.white12,
                                                          color: focused
                                                              ? AppleTvColors.accentBlue
                                                              : AppleTvColors.hdrCyan,
                                                        ),
                                                      ),
                                                    ],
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
                  padding: const EdgeInsets.fromLTRB(16, 18, 22, 18),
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
          ],
        ],
      ),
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
                    borderRadius: BorderRadius.circular(20),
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
                            top: 12,
                            left: 12,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                              decoration: BoxDecoration(
                                color: AppleTvColors.liveRed.withOpacity(0.92),
                                borderRadius: BorderRadius.circular(7),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.circle, size: 7, color: Colors.white),
                                  SizedBox(width: 5),
                                  Text(
                                    'AO VIVO',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Positioned(
                            left: 12,
                            right: 12,
                            bottom: 12,
                            child: Row(
                              children: [
                                Expanded(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 7,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.black54,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      channel.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w800,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 7,
                                  ),
                                  decoration: BoxDecoration(
                                    color: focused
                                        ? const Color(0xFFF5F5F7)
                                        : const Color(0xCC0A84FF),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.fullscreen_rounded,
                                        size: 18,
                                        color: focused
                                            ? const Color(0xFF111114)
                                            : Colors.white,
                                      ),
                                      const SizedBox(width: 5),
                                      Text(
                                        'Tela Cheia',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w800,
                                          color: focused
                                              ? const Color(0xFF111114)
                                              : Colors.white,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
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

        // Barra rápida de ações do preview (Tela Cheia / Mudo / Favoritar)
        Row(
          children: [
            TvFocusable(
              borderRadius: 11,
              focusScale: 1.04,
              onMoveLeft: () => SpatialFocusHelper.focusBestVisibleInNode(
                _channelsScopeNode,
                context,
                minRightX: 250.0,
              ),
              onActivate: () => _openFullscreenNow(channel, groupChannels),
              builder: (_, focused) => Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: focused ? const Color(0xFFF5F5F7) : const Color(0x22FFFFFF),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.play_arrow_rounded,
                      size: 18,
                      color: focused ? const Color(0xFF111114) : Colors.white,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Assistir em Tela Cheia',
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
            const SizedBox(width: 8),
            TvFocusable(
              borderRadius: 11,
              focusScale: 1.04,
              onActivate: () {
                setState(() => _previewMuted = !_previewMuted);
                _previewEngine?.setVolume(_previewMuted ? 0 : 100);
              },
              builder: (_, focused) => Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: focused ? const Color(0xFFF5F5F7) : const Color(0x22FFFFFF),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _previewMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                      size: 17,
                      color: focused
                          ? const Color(0xFF111114)
                          : (_previewMuted ? AppleTvColors.liveRed : Colors.white),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _previewMuted ? 'Sem Áudio' : 'Áudio Preview',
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
            const SizedBox(width: 8),
            TvFocusable(
              borderRadius: 11,
              focusScale: 1.04,
              onActivate: () =>
                  ref.read(appStateProvider.notifier).toggleFavorite(channel.id),
              builder: (_, focused) => Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: focused ? const Color(0xFFF5F5F7) : const Color(0x22FFFFFF),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                      size: 17,
                      color: isFavorite
                          ? AppleTvColors.liveRed
                          : (focused ? const Color(0xFF111114) : Colors.white),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      isFavorite ? 'Favorito' : 'Favoritar',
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
        ),

        const SizedBox(height: 14),

        // ABAIXO: PROGRAMAÇÃO AO VIVO + LISTA EPG DE PROGRAMAS FUTUROS
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xCC12141B),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: const Color(0x24FFFFFF)),
              ),
              child: ListView(
                children: [
                  const Text(
                    'PASSANDO AGORA',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.9,
                      color: AppleTvColors.liveRed,
                    ),
                  ),
                  const SizedBox(height: 8),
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
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    if (nowProg.description != null && nowProg.description!.trim().isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(
                        nowProg.description!,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: Colors.white70,
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(
                        value: nowProg.progressAt(now),
                        minHeight: 4.5,
                        backgroundColor: Colors.white12,
                        color: AppleTvColors.accentBlue,
                      ),
                    ),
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
                                    color: focused ? const Color(0xFFF5F5F7) : const Color(0x330A84FF),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: focused ? Colors.white : AppleTvColors.accentBlue,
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
                                            : const Color(0x1E0A84FF),
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                          color: focused ? Colors.white : const Color(0x330A84FF),
                                        ),
                                      ),
                                      child: Row(
                                        crossAxisAlignment: CrossAxisAlignment.center,
                                        children: [
                                          Icon(
                                            Icons.history_rounded,
                                            size: 16,
                                            color: focused ? AppleTvColors.accentBlue : AppleTvColors.hdrCyan,
                                          ),
                                          const SizedBox(width: 8),
                                          SizedBox(
                                            width: 98,
                                            child: Text(
                                              dateFmt.format(rp.start),
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w700,
                                                color: focused ? AppleTvColors.accentBlue : AppleTvColors.hdrCyan,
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
                    'PRÓXIMOS PROGRAMAS (EPG — OK para agendar gravação DVR)',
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
                                          ? AppleTvColors.accentBlue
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
      ],
    );
  }
}
