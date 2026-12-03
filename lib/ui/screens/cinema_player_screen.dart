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
  Timer? _hudTimer;
  Timer? _progressSaveTimer;
  bool _resumedInitial = false;
  final List<StreamSubscription> _subs = [];

  @override
  void initState() {
    super.initState();
    _currentItem = widget.item;
    final appState = ref.read(appStateProvider);
    if (widget.queueItems.isNotEmpty) {
      _queue = widget.queueItems;
      _queueIndex = widget.initialQueueIndex.clamp(0, _queue.length - 1);
    } else if (widget.item.contentType == MediaContentType.live) {
      _queue = appState.items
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
    _progressSaveTimer = Timer.periodic(const Duration(seconds: 6), (_) => _saveCurrentProgress());
    _bumpHud();
  }

  Future<void> _switchToIndex(int nextIndex) async {
    if (_queue.isEmpty) return;
    final wrapped = (nextIndex % _queue.length + _queue.length) % _queue.length;
    setState(() {
      _queueIndex = wrapped;
      _currentItem = _queue[wrapped];
      _showZappingDrawer = false;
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
      if (mounted) {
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

  void _bumpHud() {
    setState(() => _showHud = true);
    _saveCurrentProgress();
    _progressSaveTimer?.cancel();
    _hudTimer?.cancel();
    _hudTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && _state.isPlaying && !_showZappingDrawer) {
        setState(() => _showHud = false);
      }
    });
  }

  @override
  void dispose() {
    _saveCurrentProgress();
    _progressSaveTimer?.cancel();
    _hudTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _engine.dispose();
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

    return KeyboardListener(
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
            setState(() => _showZappingDrawer = false);
          } else {
            Navigator.of(context).pop();
          }
        } else if (k == LogicalKeyboardKey.channelUp || k == LogicalKeyboardKey.pageUp) {
          if (hasNext) _switchToIndex(_queueIndex + 1);
        } else if (k == LogicalKeyboardKey.channelDown || k == LogicalKeyboardKey.pageDown) {
          if (hasNext) _switchToIndex(_queueIndex - 1);
        } else if (k == LogicalKeyboardKey.keyC) {
          if (hasNext) setState(() => _showZappingDrawer = !_showZappingDrawer);
        } else if (k == LogicalKeyboardKey.arrowRight) {
          _engine.seek(_state.position + const Duration(seconds: 10));
        } else if (k == LogicalKeyboardKey.arrowLeft) {
          final target = _state.position - const Duration(seconds: 10);
          _engine.seek(target.isNegative ? Duration.zero : target);
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: MouseRegion(
          onHover: (_) => _bumpHud(),
          child: GestureDetector(
            onTap: _bumpHud,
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
                if (_showZappingDrawer) _buildZappingDrawer(context, isSeries: isSeries),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildZappingDrawer(BuildContext context, {required bool isSeries}) {
    final epg = ref.watch(appStateProvider).epgByChannel;
    final now = DateTime.now();

    return Align(
      alignment: Alignment.centerRight,
      child: ClipRRect(
        borderRadius: const BorderRadius.horizontal(left: Radius.circular(28)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
          child: Container(
            width: 390,
            height: double.infinity,
            padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
            decoration: const BoxDecoration(
              color: Color(0xD80D1018),
              border: Border(left: BorderSide(color: AppleTvColors.glassBorder)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      isSeries ? 'Episódios' : 'Zapping Rápido',
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: () => setState(() => _showZappingDrawer = false),
                      icon: const Icon(Icons.close_rounded, color: Colors.white),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Expanded(
                  child: ListView.separated(
                    itemCount: _queue.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, idx) {
                      final entry = _queue[idx];
                      final isCurrent = idx == _queueIndex;
                      final progs = EpgService.programsForChannel(entry, epg);
                      final nowProg = EpgService.currentProgram(progs, now);

                      return InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => _switchToIndex(idx),
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: isCurrent
                                ? const Color(0x380A84FF)
                                : AppleTvColors.elevatedCard,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isCurrent
                                  ? AppleTvColors.accentBlue
                                  : AppleTvColors.glassBorder,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                entry.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: AppleTvColors.textPrimary,
                                ),
                              ),
                              if (nowProg != null) ...[
                                const SizedBox(height: 4),
                                Text(
                                  'Agora: ${nowProg.title}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppleTvColors.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(99),
                                  child: LinearProgressIndicator(
                                    value: nowProg.progressAt(now),
                                    minHeight: 3,
                                    backgroundColor: Colors.white12,
                                    color: AppleTvColors.accentBlue,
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
                onPressed: () => Navigator.of(context).pop(),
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
                        if (hasNext)
                          TextButton.icon(
                            onPressed: () =>
                                setState(() => _showZappingDrawer = !_showZappingDrawer),
                            icon: const Icon(Icons.list_rounded, color: Colors.white),
                            label: Text(
                              isSeries ? 'Episódios' : 'Canais (C)',
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                        const SizedBox(width: 8),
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
