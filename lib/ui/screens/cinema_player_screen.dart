import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/dvr/dvr_models.dart';
import '../../core/dvr/dvr_recording_service.dart';
import '../../core/iptv/epg_service.dart';
import '../../core/models/iptv_models.dart';
import '../../core/player/aura_player_engine.dart';
import '../../core/storage/playlist_repository.dart';
import '../../core/theme/apple_tv_theme.dart';

class CinemaPlayerScreen extends ConsumerStatefulWidget {
  final IptvItem item;
  final List<IptvItem> queueItems;
  final int initialQueueIndex;

  const CinemaPlayerScreen({
    super.key,
    required this.item,
    this.queueItems = const [],
    this.initialQueueIndex = 0,
  });

  @override
  ConsumerState<CinemaPlayerScreen> createState() => _CinemaPlayerScreenState();
}

class _CinemaPlayerScreenState extends ConsumerState<CinemaPlayerScreen> {
  late final AuraPlayerEngine _engine;
  late IptvItem _currentItem;
  late List<IptvItem> _queue;
  late int _queueIndex;

  PlaybackState _state = const PlaybackState(isBuffering: true);
  StreamTelemetry _telemetry = const StreamTelemetry();
  List<MediaTrackOption> _audioTracks = const [];
  List<MediaTrackOption> _subTracks = const [];

  bool _showHud = true;
  bool _showZappingDrawer = false;
  late MediaContentType _zappingType;
  String? _selectedZappingGroup;

  Timer? _hudTimer;
  Timer? _progressSaveTimer;
  bool _resumedInitial = false;
  bool _closing = false;
  final List<StreamSubscription> _subs = [];

  @override
  void initState() {
    super.initState();
    _currentItem = widget.item;
    _zappingType = widget.item.contentType;

    final appState = ref.read(appStateProvider);
    if (widget.queueItems.isNotEmpty) {
      _queue = widget.queueItems;
      _queueIndex = widget.initialQueueIndex.clamp(0, _queue.length - 1);
    } else if (widget.item.contentType == MediaContentType.live) {
      _queue = appState.visibleItems
          .where((i) => i.contentType == MediaContentType.live)
          .toList();
      _queueIndex = _queue.indexWhere((i) => i.id == widget.item.id);
      if (_queueIndex < 0) _queueIndex = 0;
    } else {
      _queue = [widget.item];
      _queueIndex = 0;
    }

    _engine = AuraPlayerEngine.createForCurrentPlatform(appState.avSettings);
    _bootPlayer(appState.avSettings);
  }

  Future<void> _bootPlayer(PlayerAudioVideoSettings settings) async {
    await _engine.initialize(settings);
    _subs.add(_engine.stateStream.listen((s) {
      if (mounted) setState(() => _state = s);
    }));
    _subs.add(_engine.telemetryStream.listen((t) {
      if (mounted) setState(() => _telemetry = t);
    }));
    _subs.add(_engine.audioTracksStream.listen((a) {
      if (mounted) setState(() => _audioTracks = a);
    }));
    _subs.add(_engine.subtitleTracksStream.listen((s) {
      if (mounted) setState(() => _subTracks = s);
    }));
    await _engine.open(_currentItem);
    _applyResumeIfAvailable();
    _progressSaveTimer =
        Timer.periodic(const Duration(seconds: 6), (_) => _saveCurrentProgress());
    _bumpHud();
  }

  Future<void> _switchToIndex(int nextIndex) async {
    if (_queue.isEmpty) return;
    final wrapped = (nextIndex % _queue.length + _queue.length) % _queue.length;
    setState(() {
      _queueIndex = wrapped;
      _currentItem = _queue[wrapped];
      _showZappingDrawer = false;
      _selectedZappingGroup = null;
    });
    _bumpHud();
    await _engine.open(_currentItem);
  }

  Future<void> _playItemFromGroup(IptvItem item, List<IptvItem> groupItems) async {
    final idx = groupItems.indexWhere((e) => e.id == item.id);
    setState(() {
      _queue = groupItems;
      _queueIndex = idx >= 0 ? idx : 0;
      _currentItem = item;
      _showZappingDrawer = false;
      _selectedZappingGroup = null;
    });
    _bumpHud();
    await _engine.open(_currentItem);
  }

  Future<void> _applyResumeIfAvailable() async {
    if (_resumedInitial) return;
    _resumedInitial = true;
    final saved = ref.read(appStateProvider).activeUser.watchHistory[_currentItem.id];
    if (saved != null && saved.isResumable) {
      await Future.delayed(const Duration(milliseconds: 600));
      if (mounted && !_closing) {
        await _engine.seek(Duration(milliseconds: saved.positionMs));
      }
    }
  }

  void _saveCurrentProgress() {
    if (_state.position.inSeconds < 5) return;
    ref.read(appStateProvider.notifier).recordWatchProgress(
          itemId: _currentItem.id,
          positionMs: _state.position.inMilliseconds,
          durationMs: _state.duration.inMilliseconds,
        );
  }

  Future<void> _exitPlayer() async {
    if (_closing) return;
    _closing = true;
    _saveCurrentProgress();
    _progressSaveTimer?.cancel();
    _hudTimer?.cancel();
    try {
      await _engine.pause();
      await _engine.dispose();
    } catch (_) {}
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  void _bumpHud() {
    setState(() => _showHud = true);
    _hudTimer?.cancel();
    _hudTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && _state.isPlaying && !_showZappingDrawer) {
        setState(() => _showHud = false);
      }
    });
  }

  void _toggleZapping() {
    setState(() {
      _showZappingDrawer = !_showZappingDrawer;
      if (_showZappingDrawer) {
        _zappingType = _currentItem.contentType;
        _selectedZappingGroup = null; // Abre primeiro apenas a barra de Grupos
      }
    });
    _bumpHud();
  }

  @override
  void dispose() {
    _saveCurrentProgress();
    _progressSaveTimer?.cancel();
    _hudTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    if (!_closing) {
      _closing = true;
      _engine.pause();
      _engine.dispose();
    }
    super.dispose();
  }

  void _showTrackSelector({required bool isAudio}) {
    final options = isAudio ? _audioTracks : _subTracks;
    showModalBottomSheet(
      context: context,
      backgroundColor: AppleTvColors.cinemaSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isAudio ? 'Faixas de Áudio (5.1 / 7.1 / Atmos)' : 'Legendas',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 16),
              if (options.isEmpty)
                const Text('Nenhuma faixa alternativa detectada neste stream.')
              else
                ...options.map(
                  (opt) => ListTile(
                    title: Text(opt.label),
                    subtitle: opt.codec != null
                        ? Text('${opt.codec} • ${opt.channels ?? 2}ch')
                        : null,
                    trailing: opt.selected
                        ? const Icon(Icons.check_circle, color: AppleTvColors.accentBlue)
                        : null,
                    onTap: () {
                      if (isAudio) {
                        _engine.selectAudioTrack(opt.id);
                      } else {
                        _engine.selectSubtitleTrack(opt.id);
                      }
                      Navigator.pop(context);
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasNext = _queue.length > 1;
    final isSeries = _currentItem.contentType == MediaContentType.series;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_showZappingDrawer) {
          setState(() {
            if (_selectedZappingGroup != null) {
              _selectedZappingGroup = null;
            } else {
              _showZappingDrawer = false;
            }
          });
        } else {
          _exitPlayer();
        }
      },
      child: KeyboardListener(
        focusNode: FocusNode()..requestFocus(),
        onKeyEvent: (event) {
          if (event is! KeyDownEvent) return;
          _bumpHud();
          final k = event.logicalKey;
          if (k == LogicalKeyboardKey.space ||
              k == LogicalKeyboardKey.mediaPlayPause ||
              (k == LogicalKeyboardKey.select && !_showZappingDrawer)) {
            _state.isPlaying ? _engine.pause() : _engine.play();
          } else if (k == LogicalKeyboardKey.escape || k == LogicalKeyboardKey.goBack) {
            if (_showZappingDrawer) {
              setState(() {
                if (_selectedZappingGroup != null) {
                  _selectedZappingGroup = null;
                } else {
                  _showZappingDrawer = false;
                }
              });
            } else {
              _exitPlayer();
            }
          } else if (k == LogicalKeyboardKey.channelUp || k == LogicalKeyboardKey.pageUp) {
            if (hasNext) _switchToIndex(_queueIndex + 1);
          } else if (k == LogicalKeyboardKey.channelDown || k == LogicalKeyboardKey.pageDown) {
            if (hasNext) _switchToIndex(_queueIndex - 1);
          } else if (k == LogicalKeyboardKey.keyC) {
            _toggleZapping();
          } else if (k == LogicalKeyboardKey.arrowRight && !_showZappingDrawer) {
            _engine.seek(_state.position + const Duration(seconds: 10));
          } else if (k == LogicalKeyboardKey.arrowLeft && !_showZappingDrawer) {
            final target = _state.position - const Duration(seconds: 10);
            _engine.seek(target.isNegative ? Duration.zero : target);
          }
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          body: MouseRegion(
            onHover: (_) => _bumpHud(),
            child: GestureDetector(
              onTap: () {
                if (_showZappingDrawer) {
                  setState(() {
                    _showZappingDrawer = false;
                    _selectedZappingGroup = null;
                  });
                } else {
                  _bumpHud();
                }
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _engine.buildVideoSurface(context),
                  if (_state.isBuffering)
                    const Center(
                      child: CircularProgressIndicator(
                        color: AppleTvColors.textPrimary,
                        strokeWidth: 2.5,
                      ),
                    ),
                  if (_state.errorMessage != null)
                    Center(
                      child: Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: Colors.black87,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Text(
                          'Erro de reprodução: ${_state.errorMessage}',
                          style: const TextStyle(color: Colors.redAccent),
                        ),
                      ),
                    ),
                  AnimatedOpacity(
                    opacity: _showHud ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 240),
                    child: IgnorePointer(
                      ignoring: !_showHud,
                      child: _buildGlassOsd(context, hasNext: hasNext, isSeries: isSeries),
                    ),
                  ),
                  if (_showZappingDrawer) _buildLeftDualZappingDrawer(context),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Zapping Rápido no lado ESQUERDO em duas barras estilo Apple TV+:
  /// - Barra 1: Abas (Canais | Filmes | Séries) + Lista de Grupos
  /// - Barra 2: Abre ao lado direito da Barra 1 somente após clicar em um Grupo, mostrando seus conteúdos
  Widget _buildLeftDualZappingDrawer(BuildContext context) {
    final appState = ref.watch(appStateProvider);
    final epg = appState.epgByChannel;
    final now = DateTime.now();

    // Agrupa os conteúdos conforme o tipo selecionado (Canais, Filmes ou Séries)
    final grouped = <String, List<IptvItem>>{};
    if (_zappingType == MediaContentType.series) {
      for (final show in appState.visibleSeries) {
        final eps = <IptvItem>[];
        for (final season in show.seasons) {
          for (final ep in season.episodes) {
            eps.add(ep.toPlayableItem(show.title, show.groupTitle));
          }
        }
        if (eps.isNotEmpty) {
          grouped.putIfAbsent(show.groupTitle, () => []).addAll(eps);
        }
      }
      for (final item in appState.visibleItems
          .where((i) => i.contentType == MediaContentType.series)) {
        grouped.putIfAbsent(item.groupTitle, () => []).add(item);
      }
    } else {
      for (final item in appState.visibleItems
          .where((i) => i.contentType == _zappingType)) {
        grouped.putIfAbsent(item.groupTitle, () => []).add(item);
      }
    }

    final groupNames = grouped.keys.toList();
    final selectedItems = _selectedZappingGroup != null
        ? (grouped[_selectedZappingGroup!] ?? const <IptvItem>[])
        : const <IptvItem>[];

    return Align(
      alignment: Alignment.centerLeft,
      child: GestureDetector(
        onTap: () {}, // Impede que clique dentro da barra feche o zapping
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 20, 0, 20),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // BARRA 1: GRUPOS (Canais / Filmes / Séries)
              ClipRRect(
                borderRadius: BorderRadius.circular(24),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
                  child: Container(
                    width: 274,
                    height: double.infinity,
                    padding: const EdgeInsets.fromLTRB(14, 18, 14, 14),
                    decoration: BoxDecoration(
                      color: const Color(0xDC16161B),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: const Color(0x2BFFFFFF)),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.55),
                          blurRadius: 28,
                          offset: const Offset(6, 10),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const SizedBox(width: 6),
                            const Text(
                              'Zapping Rápido',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFFF5F5F7),
                              ),
                            ),
                            const Spacer(),
                            IconButton(
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              onPressed: () => setState(() {
                                _showZappingDrawer = false;
                                _selectedZappingGroup = null;
                              }),
                              icon: const Icon(Icons.close_rounded, color: Colors.white70, size: 20),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        // Seletor de tipo: Canais | Filmes | Séries
                        Row(
                          children: [
                            _ZappingTypeChip(
                              label: 'Canais',
                              selected: _zappingType == MediaContentType.live,
                              onTap: () => setState(() {
                                _zappingType = MediaContentType.live;
                                _selectedZappingGroup = null;
                              }),
                            ),
                            const SizedBox(width: 6),
                            _ZappingTypeChip(
                              label: 'Filmes',
                              selected: _zappingType == MediaContentType.movie,
                              onTap: () => setState(() {
                                _zappingType = MediaContentType.movie;
                                _selectedZappingGroup = null;
                              }),
                            ),
                            const SizedBox(width: 6),
                            _ZappingTypeChip(
                              label: 'Séries',
                              selected: _zappingType == MediaContentType.series,
                              onTap: () => setState(() {
                                _zappingType = MediaContentType.series;
                                _selectedZappingGroup = null;
                              }),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 6),
                          child: Text(
                            'GRUPOS',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.8,
                              color: Color(0x80FFFFFF),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Expanded(
                          child: groupNames.isEmpty
                              ? const Center(
                                  child: Text(
                                    'Nenhum grupo disponível.',
                                    style: TextStyle(color: Colors.white54),
                                  ),
                                )
                              : ListView.separated(
                                  itemCount: groupNames.length,
                                  separatorBuilder: (_, __) => const SizedBox(height: 4),
                                  itemBuilder: (_, idx) {
                                    final gName = groupNames[idx];
                                    final count = grouped[gName]!.length;
                                    final isSelected = _selectedZappingGroup == gName;

                                    return InkWell(
                                      borderRadius: BorderRadius.circular(12),
                                      onTap: () => setState(() {
                                        _selectedZappingGroup = gName;
                                      }),
                                      child: AnimatedContainer(
                                        duration: const Duration(milliseconds: 160),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 11,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isSelected
                                              ? const Color(0xFFF5F5F7)
                                              : const Color(0x14FFFFFF),
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                gName,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 13.5,
                                                  fontWeight: isSelected
                                                      ? FontWeight.w700
                                                      : FontWeight.w500,
                                                  color: isSelected
                                                      ? const Color(0xFF111114)
                                                      : const Color(0xEBFFFFFF),
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Text(
                                              '$count',
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                                color: isSelected
                                                    ? const Color(0x99111114)
                                                    : Colors.white54,
                                              ),
                                            ),
                                            const SizedBox(width: 4),
                                            Icon(
                                              Icons.chevron_right_rounded,
                                              size: 18,
                                              color: isSelected
                                                  ? const Color(0xFF111114)
                                                  : Colors.white54,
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

              // BARRA 2: CONTEÚDOS DO GRUPO SELECIONADO (só abre quando um grupo é clicado!)
              if (_selectedZappingGroup != null) ...[
                const SizedBox(width: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(24),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
                    child: Container(
                      width: 352,
                      height: double.infinity,
                      padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
                      decoration: BoxDecoration(
                        color: const Color(0xE2121318),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: const Color(0x2BFFFFFF)),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.55),
                            blurRadius: 28,
                            offset: const Offset(6, 10),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _selectedZappingGroup!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFFF5F5F7),
                                  ),
                                ),
                              ),
                              Text(
                                '${selectedItems.length}',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: Colors.white54,
                                ),
                              ),
                              const SizedBox(width: 8),
                              IconButton(
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                                onPressed: () =>
                                    setState(() => _selectedZappingGroup = null),
                                icon: const Icon(Icons.chevron_left_rounded,
                                    color: Colors.white70, size: 22),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Expanded(
                            child: ListView.separated(
                              itemCount: selectedItems.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 8),
                              itemBuilder: (_, idx) {
                                final entry = selectedItems[idx];
                                final isPlayingNow = entry.id == _currentItem.id;
                                final progs =
                                    EpgService.programsForChannel(entry, epg);
                                final nowProg =
                                    EpgService.currentProgram(progs, now);

                                return InkWell(
                                  borderRadius: BorderRadius.circular(14),
                                  onTap: () =>
                                      _playItemFromGroup(entry, selectedItems),
                                  child: Container(
                                    padding: const EdgeInsets.all(13),
                                    decoration: BoxDecoration(
                                      color: isPlayingNow
                                          ? const Color(0x380A84FF)
                                          : const Color(0x16FFFFFF),
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: isPlayingNow
                                            ? AppleTvColors.accentBlue
                                            : const Color(0x1AFFFFFF),
                                      ),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            if (isPlayingNow)
                                              const Padding(
                                                padding: EdgeInsets.only(right: 6),
                                                child: Icon(
                                                  Icons.play_arrow_rounded,
                                                  size: 16,
                                                  color: AppleTvColors.accentBlue,
                                                ),
                                              ),
                                            Expanded(
                                              child: Text(
                                                entry.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.w600,
                                                  color: Color(0xFFF5F5F7),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        if (nowProg != null) ...[
                                          const SizedBox(height: 4),
                                          Text(
                                            'Agora: ${nowProg.title}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: Color(0x99FFFFFF),
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          ClipRRect(
                                            borderRadius: BorderRadius.circular(99),
                                            child: LinearProgressIndicator(
                                              value: nowProg.progressAt(now),
                                              minHeight: 3,
                                              backgroundColor: Colors.white12,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ] else if (entry.qualityBadges.isNotEmpty) ...[
                                          const SizedBox(height: 5),
                                          Text(
                                            entry.qualityBadges.join(' • '),
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: Color(0x80FFFFFF),
                                            ),
                                          ),
                                        ],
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
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGlassOsd(
    BuildContext context, {
    required bool hasNext,
    required bool isSeries,
  }) {
    final epg = ref.watch(appStateProvider).epgByChannel;
    final progs = EpgService.programsForChannel(_currentItem, epg);
    final nowProg = EpgService.currentProgram(progs, DateTime.now());
    final nextProg = EpgService.nextProgram(progs, DateTime.now());
    final subtitle = nowProg != null
        ? 'Agora: ${nowProg.title}${nextProg != null ? '  •  A seguir: ${nextProg.title}' : ''}'
        : '${_currentItem.groupTitle} • ${_engine.engineName}';

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xCC000000),
            Colors.transparent,
            Colors.transparent,
            Color(0xE0000000),
          ],
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton.filledTonal(
                onPressed: _exitPlayer,
                style: IconButton.styleFrom(
                  backgroundColor: AppleTvColors.glassFill,
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _currentItem.title,
                      style: Theme.of(context).textTheme.headlineMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
              Wrap(
                spacing: 8,
                children: [
                  _HudChip(_telemetry.resolutionLabel, AppleTvColors.glassFillFocused),
                  _HudChip(_telemetry.videoCodec, AppleTvColors.glassFill),
                  if (_telemetry.dynamicRange != DynamicRangeType.sdr)
                    _HudChip(
                      _telemetry.dynamicRangeLabel,
                      _telemetry.dynamicRange == DynamicRangeType.dolbyVision
                          ? AppleTvColors.dolbyGold
                          : AppleTvColors.hdrCyan,
                    ),
                  _HudChip(
                    _telemetry.audioLabel,
                    _telemetry.spatialFormat == AudioSpatialFormat.dolbyAtmos
                        ? AppleTvColors.atmosPurple
                        : AppleTvColors.glassFillFocused,
                  ),
                  if (_telemetry.passthroughActive)
                    const _HudChip('PASSTHROUGH', AppleTvColors.accentBlue),
                ],
              ),
            ],
          ),
          const Spacer(),
          ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                decoration: BoxDecoration(
                  color: const Color(0x40141720),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: AppleTvColors.glassBorder),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_state.duration.inSeconds > 0)
                      Slider(
                        value: _state.position.inMilliseconds
                            .clamp(0, _state.duration.inMilliseconds)
                            .toDouble(),
                        max: _state.duration.inMilliseconds.toDouble(),
                        activeColor: Colors.white,
                        inactiveColor: Colors.white24,
                        onChanged: (ms) =>
                            _engine.seek(Duration(milliseconds: ms.toInt())),
                      ),
                    Row(
                      children: [
                        TextButton.icon(
                          onPressed: _toggleZapping,
                          icon: const Icon(Icons.menu_open_rounded, color: Colors.white),
                          label: const Text(
                            'Grupos / Zapping (C)',
                            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (hasNext)
                          IconButton(
                            tooltip: isSeries ? 'Episódio anterior' : 'Canal anterior (CH-)',
                            color: Colors.white,
                            icon: const Icon(Icons.skip_previous_rounded),
                            onPressed: () => _switchToIndex(_queueIndex - 1),
                          ),
                        IconButton(
                          iconSize: 34,
                          color: Colors.white,
                          icon: Icon(
                            _state.isPlaying
                                ? Icons.pause_circle_filled_rounded
                                : Icons.play_circle_filled_rounded,
                          ),
                          onPressed: () =>
                              _state.isPlaying ? _engine.pause() : _engine.play(),
                        ),
                        if (hasNext)
                          IconButton(
                            tooltip: isSeries ? 'Próximo episódio' : 'Próximo canal (CH+)',
                            color: Colors.white,
                            icon: const Icon(Icons.skip_next_rounded),
                            onPressed: () => _switchToIndex(_queueIndex + 1),
                          ),
                        const SizedBox(width: 8),
                        Text(
                          _formatDuration(_state.position),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const Spacer(),
                        if (_currentItem.contentType == MediaContentType.live)
                          Builder(
                            builder: (_) {
                              final recordings = ref.watch(dvrControllerProvider);
                              final activeRec = recordings
                                  .where((r) =>
                                      r.channelId == _currentItem.id &&
                                      r.status == DvrStatus.recording)
                                  .firstOrNull;
                              return TextButton.icon(
                                onPressed: () {
                                  final ctrl = ref.read(dvrControllerProvider.notifier);
                                  if (activeRec != null) {
                                    ctrl.stopRecording(activeRec.id);
                                  } else {
                                    ctrl.startInstantRecording(_currentItem);
                                  }
                                },
                                icon: Icon(
                                  activeRec != null
                                      ? Icons.stop_circle_rounded
                                      : Icons.fiber_manual_record_rounded,
                                  color: AppleTvColors.liveRed,
                                ),
                                label: Text(
                                  activeRec != null
                                      ? 'REC ${activeRec.formattedSize}'
                                      : 'REC',
                                  style: const TextStyle(
                                    color: AppleTvColors.liveRed,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              );
                            },
                          ),
                        IconButton(
                          tooltip: 'Favorito',
                          onPressed: () => ref
                              .read(appStateProvider.notifier)
                              .toggleFavorite(_currentItem.id),
                          icon: Icon(
                            ref
                                    .watch(appStateProvider)
                                    .activeUser
                                    .favoriteIds
                                    .contains(_currentItem.id)
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            color: ref
                                    .watch(appStateProvider)
                                    .activeUser
                                    .favoriteIds
                                    .contains(_currentItem.id)
                                ? AppleTvColors.liveRed
                                : Colors.white,
                          ),
                        ),
                        const SizedBox(width: 4),
                        TextButton.icon(
                          onPressed: () => _showTrackSelector(isAudio: true),
                          icon: const Icon(Icons.surround_sound_rounded, color: Colors.white),
                          label: const Text('Áudio', style: TextStyle(color: Colors.white)),
                        ),
                        const SizedBox(width: 8),
                        TextButton.icon(
                          onPressed: () => _showTrackSelector(isAudio: false),
                          icon: const Icon(Icons.closed_caption_rounded, color: Colors.white),
                          label: const Text('Legendas', style: TextStyle(color: Colors.white)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _formatDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }
}

class _ZappingTypeChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ZappingTypeChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? const Color(0xFFF5F5F7) : const Color(0x1EFFFFFF),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: selected ? const Color(0xFF111114) : Colors.white70,
            ),
          ),
        ),
      ),
    );
  }
}

class _HudChip extends StatelessWidget {
  final String label;
  final Color color;

  const _HudChip(this.label, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withOpacity(0.85),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white24),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.4,
          color: Colors.white,
        ),
      ),
    );
  }
}
