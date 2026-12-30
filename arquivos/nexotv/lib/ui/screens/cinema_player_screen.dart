import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:window_manager/window_manager.dart';
import '../../core/dvr/dvr_models.dart';
import '../../core/input/console_input_controller.dart';
import '../../core/input/spatial_focus_helper.dart';
import '../../core/dvr/dvr_recording_service.dart';
import '../../core/download/download_manager.dart';
import '../../core/download/video_download_service.dart';
import '../../core/iptv/epg_service.dart';
import '../../core/iptv/catchup_url_builder.dart';
import '../../core/models/iptv_models.dart';
import '../../core/player/aura_player_engine.dart';
import '../../core/player/series_playback_policy.dart';
import '../../core/player/series_intro_marker_store.dart';
import '../../core/player/windows_mpv_engine.dart';
import '../../core/storage/playlist_repository.dart';
import '../../core/theme/apple_tv_theme.dart';
import '../widgets/tv_focusable.dart';
import '../widgets/floating_series_actions.dart';

class CinemaPlayerScreen extends ConsumerStatefulWidget {
  final IptvItem item;
  final List<IptvItem> queueItems;
  final int initialQueueIndex;
  final String? preferredAudioLang;
  final String? preferredSubtitleLang;
  final bool startFromBeginning;

  const CinemaPlayerScreen({
    super.key,
    required this.item,
    this.queueItems = const [],
    this.initialQueueIndex = 0,
    this.preferredAudioLang,
    this.preferredSubtitleLang,
    this.startFromBeginning = false,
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
  bool _showTechHud = false;
  bool _isModalOpen = false;
  bool _isFullscreen = false;
  int _aspectMode = 0; // 0: Ajustar, 1: Zoom
  double _volume = 100;
  bool _muted = false;
  double _speed = 1.0;
  bool _appliedLangPrefs = false;
  bool _appliedSubtitlePref = false;
  late MediaContentType _zappingType;
  String? _selectedZappingGroup;

  Timer? _hudTimer;
  Timer? _resumeNoticeTimer;
  int? _pendingResumeMs;
  String? _resumeNotice;
  bool _closing = false;
  List<String> _replayFallbackUrls = const [];
  int _replayFallbackIndex = 0;
  bool _introSkippedCurrent = false;
  bool _introMarkerLoaded = false;
  Duration? _introEndMarker;
  double _floatingActionsBottom = 28;
  bool _autoAdvancePending = false;
  Timer? _autoAdvanceTimer;
  DateTime? _completionIgnoreUntil;

  final FocusNode _playerKeyFocusNode = FocusNode(debugLabel: 'player_root');
  final FocusNode _playPauseFocusNode = FocusNode(debugLabel: 'osd_play_pause');
  final GlobalKey _playerStackKey = GlobalKey(debugLabel: 'player_stack');
  final GlobalKey _osdPanelKey = GlobalKey(debugLabel: 'player_osd_panel');
  final List<StreamSubscription> _subs = [];

  @override
  void initState() {
    super.initState();
    _currentItem = widget.item;
    _zappingType = widget.item.contentType;
    unawaited(_loadIntroMarkerForCurrentSeries());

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
    ref.listenManual<bool>(
      consoleInputProvider.select((state) => state.bigPictureMode),
      (_, isFullscreen) {
        final engine = _engine;
        if (engine is WindowsMpvEngine) {
          unawaited(engine.setFullscreenPresentationMode(isFullscreen));
        }
      },
      fireImmediately: true,
    );
    unawaited(_bootPlayer(appState.avSettings).catchError((Object error, StackTrace stack) {
      if (!mounted || _closing) return;
      // Avoid exposing the provider's username/password embedded in a URL.
      setState(() => _state = const PlaybackState(
        errorMessage: 'Não foi possível iniciar o player. Verifique a lista e tente novamente.',
      ));
      _showHudAndFocusPlay();
    }));
    _subs.add(ref.read(consoleInputProvider.notifier).commands.listen((cmd) {
      if (!mounted || _closing || _isModalOpen) return;
      final hasNext = _queue.length > 1;
      switch (cmd) {
        case GamepadCommand.prevTab: // L1 / LB -> Canal ou Episódio Anterior
          if (hasNext) _switchToIndex(_queueIndex - 1);
        case GamepadCommand.nextTab: // R1 / RB -> Próximo Canal ou Episódio
          if (hasNext) _switchToIndex(_queueIndex + 1);
        case GamepadCommand.rewind: // L2 / LT -> 1 min no VOD; 10 s no timeshift ao vivo
          _engine.seekRelative(_currentItem.contentType == MediaContentType.live
              ? const Duration(seconds: -10)
              : const Duration(minutes: -1));
          _bumpHud();
        case GamepadCommand.fastForward: // R2 / RT -> 1 min no VOD; 10 s no timeshift ao vivo
          _engine.seekRelative(_currentItem.contentType == MediaContentType.live
              ? const Duration(seconds: 10)
              : const Duration(minutes: 1));
          _bumpHud();
        case GamepadCommand.options: // △ / Y -> Zapping / Grupos
          _toggleZapping();
        case GamepadCommand.search: // □ / X -> Faixas de Áudio
          _showTrackSelector(isAudio: true);
        case GamepadCommand.menu: // Options / Start -> Informações Técnicas
          setState(() => _showTechHud = !_showTechHud);
          _bumpHud();
        default:
          break;
      }
    }));
  }

  String get _introSeriesKey {
    final id = _currentItem.seriesId?.trim();
    if (id != null && id.isNotEmpty) return id;
    final title = _currentItem.seriesTitle?.trim().toLowerCase();
    return title == null || title.isEmpty ? '' : 'title:$title';
  }

  bool _shouldShowIntroAction(PlaybackState state) {
    if (!_introMarkerLoaded ||
        _currentItem.contentType != MediaContentType.series) {
      return false;
    }
    if (_introEndMarker == null) {
      return SeriesPlaybackPolicy.shouldOfferIntroCalibration(
        isSeries: true,
        position: state.position,
        duration: state.duration,
        marker: null,
        markerLoaded: true,
      );
    }
    return SeriesPlaybackPolicy.shouldShowSkipIntro(
      isSeries: true,
      position: state.position,
      duration: state.duration,
      marker: _introEndMarker,
      alreadySkipped: _introSkippedCurrent,
    );
  }

  Future<void> _loadIntroMarkerForCurrentSeries() async {
    final seriesKey = _introSeriesKey;
    final episodeId = _currentItem.id;
    if (seriesKey.isEmpty || _currentItem.contentType != MediaContentType.series) {
      if (mounted) {
        setState(() {
          _introMarkerLoaded = true;
          _introEndMarker = null;
        });
      }
      return;
    }
    final marker = await SeriesIntroMarkerStore.read(seriesKey);
    if (!mounted || _currentItem.id != episodeId) return;
    setState(() {
      _introEndMarker = marker;
      _introMarkerLoaded = true;
      _introSkippedCurrent = false;
    });
  }

  Future<void> _markIntroEnd() async {
    if (!_introMarkerLoaded) return;
    final position = _state.position;
    if (!SeriesPlaybackPolicy.isValidMarker(
      position: position,
      duration: _state.duration,
    )) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Pause no último instante da abertura e marque o fim entre 0:05 e 5:00.'),
        ),
      );
      return;
    }
    final seriesKey = _introSeriesKey;
    if (seriesKey.isEmpty) return;
    final episodeId = _currentItem.id;
    await SeriesIntroMarkerStore.write(seriesKey, position);
    if (!mounted || _currentItem.id != episodeId) return;
    setState(() {
      _introEndMarker = position;
      _introMarkerLoaded = true;
      _introSkippedCurrent = true;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Fim da abertura salvo em ${_fmtMs(position.inMilliseconds)} para esta série.'),
      ),
    );
  }

  Future<void> _skipIntro() async {
    final target = SeriesPlaybackPolicy.introTarget(
      position: _state.position,
      duration: _state.duration,
      marker: _introEndMarker,
    );
    if (target == null) return;
    setState(() => _introSkippedCurrent = true);
    await _engine.seekPrecisely(target);
    _showHudAndFocusPlay();
  }

  IptvItem? get _nextEpisode {
    if (_currentItem.contentType != MediaContentType.series ||
        _queueIndex + 1 >= _queue.length) {
      return null;
    }
    final candidate = _queue[_queueIndex + 1];
    final seriesId = _currentItem.seriesId;
    final seriesTitle = _currentItem.seriesTitle?.trim();
    final sameSeries =
        (seriesId?.isNotEmpty == true && candidate.seriesId == seriesId) ||
            (seriesTitle?.isNotEmpty == true &&
                candidate.seriesTitle?.trim() == seriesTitle);
    return sameSeries ? candidate : null;
  }

  bool _shouldShowNextEpisodeCard(PlaybackState state) =>
      SeriesPlaybackPolicy.shouldShowNextEpisode(
        isSeries: _currentItem.contentType == MediaContentType.series,
        hasNextEpisode: _nextEpisode != null,
        position: state.position,
        duration: state.duration,
      );

  bool _isEpisodeComplete(PlaybackState state) =>
      _currentItem.contentType == MediaContentType.series &&
      _nextEpisode != null &&
      (state.isEnded ||
          SeriesPlaybackPolicy.reachedEpisodeEnd(
            isSeries: true,
            isPlaying: state.isPlaying,
            isBuffering: state.isBuffering,
            position: state.position,
            duration: state.duration,
          ));

  void _scheduleNextEpisode() {
    if (_autoAdvancePending ||
        _closing ||
        (_completionIgnoreUntil?.isAfter(DateTime.now()) ?? false)) {
      return;
    }
    _autoAdvancePending = true;
    _autoAdvanceTimer?.cancel();
    final completedEpisodeId = _currentItem.id;
    _autoAdvanceTimer = Timer(const Duration(milliseconds: 700), () {
      if (!mounted || _closing || _currentItem.id != completedEpisodeId) {
        _autoAdvancePending = false;
        return;
      }
      unawaited(_switchToIndex(_queueIndex + 1));
    });
  }

  Future<void> _bootPlayer(PlayerAudioVideoSettings settings) async {
    await _engine.initialize(settings);
    if (!mounted || _closing) return;
    _subs.add(_engine.stateStream.listen((s) {
      if (!mounted) return;
      final previousState = _state;
      final wasPlaying = previousState.isPlaying;
      final statusChanged = s.isBuffering != previousState.isBuffering ||
          s.isPlaying != previousState.isPlaying ||
          s.isEnded != previousState.isEnded ||
          s.errorMessage != previousState.errorMessage ||
          s.duration != previousState.duration;
      final introWasVisible = _shouldShowIntroAction(previousState);
      final nextWasVisible = _shouldShowNextEpisodeCard(previousState);
      _state = s;
      final playbackOverlayChanged =
          introWasVisible != _shouldShowIntroAction(s) ||
          nextWasVisible != _shouldShowNextEpisodeCard(s);
      _maybeRetryReplayWithAlternateUrl(s);
      if (_isEpisodeComplete(s)) _scheduleNextEpisode();
      if (wasPlaying && !s.isPlaying && !_closing) {
        // Save a durable checkpoint only after playback pauses.
        _saveCurrentProgress();
      }
      // Só reconstrói a UI quando o HUD está visível ou o estado de reprodução/buffer muda
      if (_showHud || _showTechHud || _showZappingDrawer || statusChanged || playbackOverlayChanged) {
        setState(() {});
      }
      // Retomada precisa assim que o stream informa a duração (evita falha de seek prematuro)
      final pending = _pendingResumeMs;
      if (pending != null &&
          !_closing &&
          _currentItem.contentType != MediaContentType.live &&
          s.duration.inMilliseconds > 0) {
        _pendingResumeMs = null;
        final maxSeek = (s.duration.inMilliseconds - 3000).clamp(0, s.duration.inMilliseconds);
        final targetMs = pending.clamp(0, maxSeek);
        if (targetMs >= 5000) {
          _engine.seek(Duration(milliseconds: targetMs));
          _showResumeBanner('Retomando de ${_fmtMs(targetMs)}');
        }
      }
    }));
    _subs.add(_engine.telemetryStream.listen((t) {
      if (!mounted) return;
      _telemetry = t;
      if (_showHud || _showTechHud) {
        setState(() {});
      }
    }));
    _subs.add(_engine.audioTracksStream.listen((a) {
      if (mounted) setState(() => _audioTracks = a);
      if (!_appliedLangPrefs &&
          a.isNotEmpty &&
          (widget.preferredAudioLang ?? ref.read(appStateProvider).avSettings.preferredAudioLanguage) != 'Automático') {
        final target = (widget.preferredAudioLang ?? ref.read(appStateProvider).avSettings.preferredAudioLanguage).toLowerCase();
        final match = a.where((t) {
          final hay = '${t.label} ${t.language ?? ''}'.toLowerCase();
          if (target.contains('portugu')) {
            return hay.contains('por') || hay.contains('pt') || hay.contains('bra');
          }
          if (target.contains('ingl')) return hay.contains('eng') || hay.contains('en');
          if (target.contains('espanh')) return hay.contains('spa') || hay.contains('es');
          return false;
        }).firstOrNull;
        if (match != null) {
          _appliedLangPrefs = true;
          _engine.selectAudioTrack(match.id);
        }
      }
    }));
    _subs.add(_engine.subtitleTracksStream.listen((s) {
      if (mounted) setState(() => _subTracks = s);
      final preference = widget.preferredSubtitleLang ??
          ref.read(appStateProvider).avSettings.preferredSubtitleLanguage;
      if (!_appliedSubtitlePref && s.isNotEmpty) {
        _appliedSubtitlePref = true;
        MediaTrackOption? match;
        if (preference == 'Desativadas') {
          match = s.where((track) => track.id == 'no' ||
              track.label.toLowerCase().contains('desativ')).firstOrNull;
        } else {
          final target = preference.toLowerCase();
          match = s.where((track) {
            final hay = '${track.label} ${track.language ?? ''}'.toLowerCase();
            if (target.contains('portugu')) return hay.contains('por') || hay.contains('pt') || hay.contains('bra');
            if (target.contains('ingl')) return hay.contains('eng') || hay.contains('en');
            if (target.contains('espanh')) return hay.contains('spa') || hay.contains('es');
            return false;
          }).firstOrNull;
        }
        if (match != null) _engine.selectSubtitleTrack(match.id);
      }
    }));
    _prepareResumeForCurrentItem(ignoreSaved: widget.startFromBeginning);
    _completionIgnoreUntil = DateTime.now().add(const Duration(seconds: 3));
    if (_currentItem.contentType == MediaContentType.live) {
      ref.read(appStateProvider.notifier).recordWatchProgress(
            itemId: _currentItem.id,
            positionMs: 1000,
            durationMs: 0,
            item: _currentItem,
          );
    }
    _resetReplayFallbacks();
    await _engine.open(_currentItem);
    if (mounted && !_closing) _showHudAndFocusPlay();
  }

  /// Prepara a lista de formatos alternativos de reprise para o item atual.
  void _resetReplayFallbacks() {
    _replayFallbackUrls =
        CatchupUrlBuilder.xtreamReplayUrlFallbacks(_currentItem.streamUrl);
    _replayFallbackIndex = 0;
  }

  /// Quando a reprise falha logo no começo, tenta o próximo formato de URL
  /// (horário em UTC, `streaming/timeshift.php`, `playback.php`). Cada formato
  /// é tentado uma única vez, sem voltar para o anterior.
  void _maybeRetryReplayWithAlternateUrl(PlaybackState state) {
    if (state.errorMessage == null ||
        state.position > const Duration(seconds: 2)) {
      return;
    }
    if (_replayFallbackIndex >= _replayFallbackUrls.length) return;
    final alternateUrl = _replayFallbackUrls[_replayFallbackIndex];
    _replayFallbackIndex++;
    unawaited(() async {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (!mounted || _closing) return;
      setState(() {
        _currentItem = _currentItem.copyWith(streamUrl: alternateUrl);
      });
      _showResumeBanner(
        'Tentando outro formato de reprise (${_replayFallbackIndex} de ${_replayFallbackUrls.length})…',
      );
      await _engine.open(_currentItem);
    }());
  }

  Future<void> _switchToIndex(int nextIndex) async {
    if (_queue.isEmpty) return;
    _saveCurrentProgress();
    _autoAdvanceTimer?.cancel();
    _autoAdvancePending = false;
    _completionIgnoreUntil = DateTime.now().add(const Duration(seconds: 3));
    final wrapped = (nextIndex % _queue.length + _queue.length) % _queue.length;
    setState(() {
      _introSkippedCurrent = false;
      _introMarkerLoaded = false;
      _introEndMarker = null;
      _resetReplayFallbacks();
      _queueIndex = wrapped;
      _currentItem = _queue[wrapped];
      _showZappingDrawer = false;
      _selectedZappingGroup = null;
    });
    unawaited(_loadIntroMarkerForCurrentSeries());
    _prepareResumeForCurrentItem(ignoreSaved: false);
    _showHudAndFocusPlay();
    await _engine.open(_currentItem);
  }

  Future<void> _playItemFromGroup(IptvItem item, List<IptvItem> groupItems) async {
    _saveCurrentProgress();
    _autoAdvanceTimer?.cancel();
    _autoAdvancePending = false;
    _completionIgnoreUntil = DateTime.now().add(const Duration(seconds: 3));
    final idx = groupItems.indexWhere((e) => e.id == item.id);
    setState(() {
      _introSkippedCurrent = false;
      _introMarkerLoaded = false;
      _introEndMarker = null;
      _resetReplayFallbacks();
      _queue = groupItems;
      _queueIndex = idx >= 0 ? idx : 0;
      _currentItem = item;
      _showZappingDrawer = false;
      _selectedZappingGroup = null;
    });
    unawaited(_loadIntroMarkerForCurrentSeries());
    _prepareResumeForCurrentItem(ignoreSaved: false);
    _showHudAndFocusPlay();
    await _engine.open(_currentItem);
  }

  void _prepareResumeForCurrentItem({required bool ignoreSaved}) {
    _pendingResumeMs = null;
    if (ignoreSaved || _currentItem.contentType == MediaContentType.live) return;
    final saved = ref.read(appStateProvider).activeUser.watchHistory[_currentItem.id];
    if (saved != null && saved.isResumable) {
      _pendingResumeMs = saved.positionMs;
    }
  }

  void _showResumeBanner(String msg) {
    _resumeNoticeTimer?.cancel();
    if (!mounted) return;
    setState(() => _resumeNotice = msg);
    _resumeNoticeTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _resumeNotice = null);
    });
  }

  Future<void> _queueCurrentDownload() async {
    if (_currentItem.contentType == MediaContentType.live) return;
    try {
      final settings = ref.read(appStateProvider).avSettings;
      final directory = await VideoDownloadService.resolveDirectory(settings.videoDownloadDirectory);
      if (!mounted) return;
      final existing = ref.read(downloadManagerProvider).downloads
          .where((entry) => entry.item.id == _currentItem.id)
          .firstOrNull;
      if (existing?.status == DownloadStatus.completed) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Este vídeo já está disponível offline.')),
          );
        }
        return;
      }
      await ref.read(downloadManagerProvider.notifier).enqueue(
            _currentItem,
            directory: directory.path,
          );
      if (mounted) _scheduleHudAutoHide();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Não foi possível iniciar o download: $error')),
        );
      }
    }
  }

  Future<void> _resumeOrRetryDownload(ManagedDownload task) async {
    final settings = ref.read(appStateProvider).avSettings;
    final directory = await VideoDownloadService.resolveDirectory(settings.videoDownloadDirectory);
    if (!mounted) return;
    final manager = ref.read(downloadManagerProvider.notifier);
    if (task.status == DownloadStatus.failed) {
      await manager.retry(task.id, directory: directory.path);
    } else {
      manager.resume(task.id, directory: directory.path);
    }
    _scheduleHudAutoHide();
  }

  Future<void> _stopCurrentItemDownload() async {
    final tasks = ref.read(downloadManagerProvider).downloads;
    for (final task in tasks) {
      if (task.item.id == _currentItem.id && task.status != DownloadStatus.completed) {
        await ref.read(downloadManagerProvider.notifier).stop(task.id);
        return;
      }
    }
  }

  String _fmtMs(int ms) {
    final sec = ms ~/ 1000;
    final h = sec ~/ 3600;
    final m = (sec % 3600) ~/ 60;
    final s = sec % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }

  void _saveCurrentProgress() {
    final isLive = _currentItem.contentType == MediaContentType.live;
    if (!isLive && _state.position.inSeconds < 3) return;
    ref.read(appStateProvider.notifier).recordWatchProgress(
          itemId: _currentItem.id,
          positionMs: _state.position.inMilliseconds,
          durationMs: _state.duration.inMilliseconds,
          item: _currentItem,
        );
  }

  Future<void> _exitPlayer() async {
    if (_closing) return;
    _closing = true;
    _saveCurrentProgress();
    _hudTimer?.cancel();
    _resumeNoticeTimer?.cancel();
    try {
      await _engine.pause();
      await _engine.dispose();
    } catch (_) {}
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  void _scheduleHudAutoHide() {
    _hudTimer?.cancel();
    _hudTimer = Timer(const Duration(seconds: 7), () {
      if (mounted && _state.isPlaying && !_showZappingDrawer && !_isModalOpen) {
        setState(() => _showHud = false);
        _playerKeyFocusNode.requestFocus();
      }
    });
  }

  void _bumpHud() {
    if (!_showHud) {
      setState(() => _showHud = true);
    }
    _scheduleHudAutoHide();
  }

  void _scheduleFloatingActionPositionUpdate() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final stackRender = _playerStackKey.currentContext?.findRenderObject();
      var nextBottom = 28.0;
      if (_showHud && !_showZappingDrawer && stackRender is RenderBox) {
        final panelRender = _osdPanelKey.currentContext?.findRenderObject();
        if (panelRender is RenderBox && panelRender.hasSize && stackRender.hasSize) {
          final panelTop = stackRender
              .globalToLocal(panelRender.localToGlobal(Offset.zero))
              .dy;
          nextBottom = stackRender.size.height - panelTop + 14.0;
        }
      }
      if (stackRender is RenderBox && stackRender.hasSize) {
        nextBottom = nextBottom
            .clamp(16.0, stackRender.size.height - 72.0)
            .toDouble();
      }
      if ((nextBottom - _floatingActionsBottom).abs() > 1.0) {
        setState(() => _floatingActionsBottom = nextBottom);
      }
    });
  }

  void _showHudAndFocusPlay() {
    final wasHidden = !_showHud;
    if (wasHidden) {
      setState(() => _showHud = true);
    }
    _scheduleHudAutoHide();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _showHud && !_showZappingDrawer && !_isModalOpen) {
        _playPauseFocusNode.requestFocus();
      }
    });
  }

  void _hideHud() {
    _hudTimer?.cancel();
    setState(() => _showHud = false);
    _playerKeyFocusNode.requestFocus();
  }

  Future<void> _toggleFullscreen() async {
    if (!Platform.isWindows) return;
    _isFullscreen = !_isFullscreen;
    final engine = _engine;
    if (engine is WindowsMpvEngine) {
      await engine.setFullscreenPresentationMode(_isFullscreen);
    }
    await windowManager.setFullScreen(_isFullscreen);
    if (mounted) setState(() {});
  }

  void _toggleZapping() {
    setState(() {
      _showZappingDrawer = !_showZappingDrawer;
      if (_showZappingDrawer) {
        _showHud = true;
        _zappingType = _currentItem.contentType;
        _selectedZappingGroup = null;
        _hudTimer?.cancel();
      } else {
        _selectedZappingGroup = null;
      }
    });
    if (!_showZappingDrawer) {
      _showHudAndFocusPlay();
    }
  }

  void _stepVolume(double delta) {
    final base = _muted ? 0.0 : _volume;
    final next = (base + delta).clamp(0.0, 100.0);
    setState(() {
      _volume = next;
      _muted = next == 0;
    });
    _engine.setVolume(next);
    _bumpHud();
  }

  @override
  void dispose() {
    _resumeNoticeTimer?.cancel();
    _autoAdvanceTimer?.cancel();
    _playerKeyFocusNode.dispose();
    _playPauseFocusNode.dispose();
    _saveCurrentProgress();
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

  /// Seletor de Áudio / Legendas 100% otimizado para controle remoto (estilo Claro tv+):
  /// - Foco automático na faixa ativa (ou na primeira opção)
  /// - Navegação por setas Cima/Baixo + OK para aplicar + Voltar/Esc para fechar
  Future<void> _showTrackSelector({required bool isAudio}) async {
    _hudTimer?.cancel();
    setState(() => _isModalOpen = true);
    final rawOptions = isAudio ? _audioTracks : _subTracks;
    final options = <MediaTrackOption>[
      ...rawOptions,
      if (!isAudio && !rawOptions.any((t) => t.id == 'no' || t.id == 'off'))
        MediaTrackOption(
          id: 'no',
          label: 'Desativar Legendas',
          selected: !rawOptions.any((t) => t.selected),
        ),
    ];
    final initialIdx = options.indexWhere((o) => o.selected);

    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetCtx) => FocusScope(
        autofocus: true,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(32, 0, 32, 24),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 640, maxHeight: 460),
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: const Color(0xAA000000),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: const Color(0x33FFFFFF)),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            isAudio
                                ? Icons.surround_sound_rounded
                                : Icons.closed_caption_rounded,
                            color: AppleTvColors.hdrCyan,
                            size: 24,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              isAudio
                                  ? 'Faixas de Áudio (5.1 / 7.1 / Atmos)'
                                  : 'Legendas',
                              style: Theme.of(context).textTheme.headlineMedium,
                            ),
                          ),
                          TvFocusable(
                            borderRadius: 10,
                            focusScale: 1.05,
                            onActivate: () => Navigator.pop(sheetCtx),
                            builder: (_, focused) => Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                color: focused
                                    ? const Color(0xFFF5F5F7)
                                    : const Color(0x22FFFFFF),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                'Fechar',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: focused ? const Color(0xFF111114) : Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Use ▲ / ▼ para escolher e OK para aplicar • Voltar para fechar',
                        style: TextStyle(fontSize: 12, color: Colors.white54),
                      ),
                      const SizedBox(height: 16),
                      if (options.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Text(
                            'Nenhuma faixa alternativa detectada neste stream.',
                            style: TextStyle(color: Colors.white70),
                          ),
                        )
                      else
                        Flexible(
                          child: ListView.separated(
                            shrinkWrap: true,
                            itemCount: options.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 8),
                            itemBuilder: (_, idx) {
                              final opt = options[idx];
                              final shouldAutofocus =
                                  initialIdx >= 0 ? idx == initialIdx : idx == 0;
                              return TvFocusable(
                                autofocus: shouldAutofocus,
                                borderRadius: 14,
                                focusScale: 1.02,
                                onActivate: () {
                                  if (isAudio) {
                                    _engine.selectAudioTrack(opt.id);
                                  } else {
                                    _engine.selectSubtitleTrack(opt.id);
                                  }
                                  Navigator.pop(sheetCtx);
                                },
                                builder: (_, focused) => AnimatedContainer(
                                  duration: const Duration(milliseconds: 140),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 14,
                                  ),
                                  decoration: BoxDecoration(
                                    color: focused
                                        ? const Color(0xFFF5F5F7)
                                        : (opt.selected
                                            ? const Color(0x2EFFFFFF)
                                            : const Color(0x18FFFFFF)),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              opt.label,
                                              style: TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w700,
                                                color: focused
                                                    ? const Color(0xFF111114)
                                                    : Colors.white,
                                              ),
                                            ),
                                            if (opt.codec != null) ...[
                                              const SizedBox(height: 3),
                                              Text(
                                                '${opt.codec} • ${opt.channels ?? 2}ch',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: focused
                                                      ? const Color(0x99111114)
                                                      : Colors.white60,
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                      if (opt.selected)
                                        Icon(
                                          Icons.check_circle_rounded,
                                          color: focused ? Colors.white : Colors.white70,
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
      ),
    );

    if (mounted) {
      setState(() => _isModalOpen = false);
      _showHudAndFocusPlay();
    }
  }

  /// Hierarquia inteligente de teclas do controle remoto (Claro tv+ / TiviMate / Apple TV+):
  /// - Quando o OSD está VISÍVEL: nunca rouba Setas nem OK dos botões/scrubber em foco!
  /// - Quando o OSD está OCULTO: OK abre OSD focado no Play/Pause; ▲/▼ trocam canal ao vivo;
  ///   ◀ abre Zapping ao vivo (ou volta 1 min no VOD); ▶ avança 1 min no VOD.
  /// - Voltar/Esc: fecha Barra 2 do Zapping -> fecha Barra 1 -> oculta OSD -> sai do player.
  KeyEventResult _handlePlayerKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (_isModalOpen) return KeyEventResult.ignored;

    final k = event.logicalKey;
    final hasNext = _queue.length > 1;
    final isLive = _currentItem.contentType == MediaContentType.live;

    // Reset do timer de auto-ocultação a qualquer interação no controle
    if (_showHud && !_showZappingDrawer) {
      _scheduleHudAutoHide();
    }

    // 1. Voltar / Escape / Botão B (sempre funciona em camadas!)
    if (event is KeyDownEvent &&
        (k == LogicalKeyboardKey.escape ||
            k == LogicalKeyboardKey.goBack ||
            k == LogicalKeyboardKey.browserBack ||
            k == LogicalKeyboardKey.gameButtonB)) {
      if (_showZappingDrawer) {
        setState(() {
          if (_selectedZappingGroup != null) {
            _selectedZappingGroup = null;
          } else {
            _showZappingDrawer = false;
          }
        });
        if (!_showZappingDrawer) _showHudAndFocusPlay();
        return KeyEventResult.handled;
      }
      if (_showHud) {
        _hideHud();
        return KeyEventResult.handled;
      }
      _exitPlayer();
      return KeyEventResult.handled;
    }

    // 2. Teclas dedicadas de mídia / Claro tv+ (funcionam com OSD aberto ou fechado)
    if (event is KeyDownEvent) {
      if (k == LogicalKeyboardKey.mediaPlayPause) {
        _state.isPlaying ? _engine.pause() : _engine.play();
        _showHudAndFocusPlay();
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.mediaPlay) {
        _engine.play();
        _bumpHud();
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.mediaPause) {
        _engine.pause();
        _bumpHud();
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.channelUp || k == LogicalKeyboardKey.pageUp) {
        if (hasNext) _switchToIndex(_queueIndex + 1);
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.channelDown || k == LogicalKeyboardKey.pageDown) {
        if (hasNext) _switchToIndex(_queueIndex - 1);
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.keyC) {
        _toggleZapping();
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.keyG ||
          k == LogicalKeyboardKey.colorF1Green ||
          k == LogicalKeyboardKey.mediaAudioTrack) {
        _showTrackSelector(isAudio: true);
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.keyL ||
          k == LogicalKeyboardKey.colorF2Yellow ||
          k == LogicalKeyboardKey.subtitle) {
        _showTrackSelector(isAudio: false);
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.keyI || k == LogicalKeyboardKey.info) {
        setState(() => _showTechHud = !_showTechHud);
        _bumpHud();
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.keyA) {
        setState(() => _aspectMode = (_aspectMode + 1) % 2);
        _bumpHud();
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.keyF && Platform.isWindows) {
        _toggleFullscreen();
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.keyM || k == LogicalKeyboardKey.audioVolumeMute) {
        setState(() => _muted = !_muted);
        _engine.setVolume(_muted ? 0 : _volume);
        _bumpHud();
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.keyR) {
        _engine.open(_currentItem);
        _bumpHud();
        return KeyEventResult.handled;
      }
    }

    if (k == LogicalKeyboardKey.audioVolumeUp) {
      _stepVolume(5);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.audioVolumeDown) {
      _stepVolume(-5);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaRewind && !isLive) {
      final t = _state.position - const Duration(minutes: 1);
      _engine.seek(t.isNegative ? Duration.zero : t);
      _bumpHud();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaFastForward && !isLive) {
      _engine.seek(_state.position + const Duration(minutes: 1));
      _bumpHud();
      return KeyEventResult.handled;
    }

    // 3. Quando o OSD está OCULTO (modo tela limpa assistindo):
    if (!_showHud && !_showZappingDrawer) {
      if (event is KeyDownEvent &&
          (k == LogicalKeyboardKey.select ||
              k == LogicalKeyboardKey.enter ||
              k == LogicalKeyboardKey.numpadEnter ||
              k == LogicalKeyboardKey.gameButtonA)) {
        _showHudAndFocusPlay();
        return KeyEventResult.handled;
      }
      if (event is KeyDownEvent && k == LogicalKeyboardKey.space) {
        _state.isPlaying ? _engine.pause() : _engine.play();
        _showHudAndFocusPlay();
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.arrowUp) {
        if (isLive && hasNext) {
          _switchToIndex(_queueIndex + 1);
        } else {
          _showHudAndFocusPlay();
        }
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.arrowDown) {
        if (isLive && hasNext) {
          _switchToIndex(_queueIndex - 1);
        } else {
          _showHudAndFocusPlay();
        }
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.arrowLeft) {
        if (isLive) {
          _toggleZapping();
        } else {
          final target = _state.position - const Duration(minutes: 1);
          _engine.seek(target.isNegative ? Duration.zero : target);
          _showHudAndFocusPlay();
        }
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.arrowRight) {
        if (!isLive) {
          _engine.seek(_state.position + const Duration(minutes: 1));
        }
        _showHudAndFocusPlay();
        return KeyEventResult.handled;
      }
    }

    // 4. Navegação espacial de contingência: o foco pode atravessar controles e painéis
    // sem ficar preso no OSD ou na lista de zapping.
    final isArrow = k == LogicalKeyboardKey.arrowLeft ||
        k == LogicalKeyboardKey.arrowRight ||
        k == LogicalKeyboardKey.arrowUp ||
        k == LogicalKeyboardKey.arrowDown;
    if (_showHud && isArrow &&
        SpatialFocusHelper.moveFocusInDirection(k, context)) {
      return KeyEventResult.handled;
    }

    // Se o OSD estiver aberto mas nenhum alvo direcional estiver disponível, recupera o foco.
    if (_showHud && !_showZappingDrawer) {
      final isArrow = k == LogicalKeyboardKey.arrowLeft ||
          k == LogicalKeyboardKey.arrowRight ||
          k == LogicalKeyboardKey.arrowUp ||
          k == LogicalKeyboardKey.arrowDown;
      if (isArrow && _playerKeyFocusNode.hasPrimaryFocus) {
        if (_playPauseFocusNode.context != null && _playPauseFocusNode.canRequestFocus) {
          _playPauseFocusNode.requestFocus();
          return KeyEventResult.handled;
        }
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final hasNext = _queue.length > 1;
    final isSeries = _currentItem.contentType == MediaContentType.series;
    _scheduleFloatingActionPositionUpdate();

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
          if (!_showZappingDrawer) _showHudAndFocusPlay();
        } else if (_showHud) {
          _hideHud();
        } else {
          _exitPlayer();
        }
      },
      child: Focus(
        focusNode: _playerKeyFocusNode,
        autofocus: true,
        onKeyEvent: _handlePlayerKeyEvent,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: MouseRegion(
            onHover: (_) {
              if (!_showHud) {
                setState(() => _showHud = true);
              }
              _scheduleHudAutoHide();
            },
            child: GestureDetector(
              onTap: () {
                if (_showZappingDrawer) {
                  setState(() {
                    _showZappingDrawer = false;
                    _selectedZappingGroup = null;
                  });
                  _showHudAndFocusPlay();
                } else if (_showHud) {
                  _hideHud();
                } else {
                  _showHudAndFocusPlay();
                }
              },
              child: Stack(
                key: _playerStackKey,
                fit: StackFit.expand,
                children: [
                  Transform.scale(
                    scale: _aspectMode == 1 ? 1.18 : 1.0,
                    child: _engine.buildVideoSurface(context),
                  ),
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
                  ExcludeFocus(
                    excluding: !_showHud || _showZappingDrawer,
                    child: AnimatedOpacity(
                      opacity: _showHud ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 220),
                      child: IgnorePointer(
                        ignoring: !_showHud,
                        child: _buildGlassOsd(context, hasNext: hasNext, isSeries: isSeries),
                      ),
                    ),
                  ),
                  if (!_showZappingDrawer &&
                      (_shouldShowIntroAction(_state) ||
                          (_nextEpisode != null && _shouldShowNextEpisodeCard(_state))))
                    Positioned(
                      right: 24,
                      bottom: _floatingActionsBottom,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_nextEpisode != null && _shouldShowNextEpisodeCard(_state))
                            NextEpisodePreview(
                              item: _nextEpisode!,
                              onActivate: () => _switchToIndex(_queueIndex + 1),
                            ),
                          if (_nextEpisode != null &&
                              _shouldShowNextEpisodeCard(_state) &&
                              _shouldShowIntroAction(_state))
                            const SizedBox(height: 10),
                          if (_shouldShowIntroAction(_state))
                            FloatingSeriesAction(
                              icon: _introEndMarker == null
                                  ? Icons.flag_outlined
                                  : Icons.skip_next_rounded,
                              label: _introEndMarker == null
                                  ? 'Marcar fim da abertura'
                                  : 'Pular abertura',
                              hint: _introEndMarker == null
                                  ? 'Toque no fim da abertura; fica salvo para esta série.'
                                  : null,
                              onActivate: _introEndMarker == null
                                  ? _markIntroEnd
                                  : _skipIntro,
                            ),
                        ],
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

  /// Zapping Rápido no lado ESQUERDO em duas barras estilo Apple TV+ / TiviMate:
  /// - Barra 1: Abas (Canais | Filmes | Séries) + Lista de Grupos (OK ou ▶ abre Barra 2)
  /// - Barra 2: Conteúdos do grupo selecionado (◀ ou Voltar retorna para Barra 1)
  Widget _buildLeftDualZappingDrawer(BuildContext context) {
    // This drawer is rebuilt when opened; subscribing to AppState here would
    // rebuild the entire player for unrelated history/progress writes.
    final appState = ref.read(appStateProvider);
    final epg = appState.epgByChannel;
    final visibleSeries = appState.visibleSeries;
    final visibleItems = appState.visibleItems;
    final now = DateTime.now();

    final grouped = <String, List<IptvItem>>{};
    if (_zappingType == MediaContentType.series) {
      for (final show in visibleSeries) {
        final eps = show.episodesInPlaybackOrder
            .map(
              (episode) => episode.toPlayableItem(
                show.title,
                show.groupTitle,
                seriesId: show.id,
                seriesPosterUrl: show.posterUrl ?? show.backdropUrl,
              ),
            )
            .toList();
        if (eps.isNotEmpty) {
          grouped.putIfAbsent(show.groupTitle, () => []).addAll(eps);
        }
      }
      for (final item in visibleItems
          .where((i) => i.contentType == MediaContentType.series)) {
        grouped.putIfAbsent(item.groupTitle, () => []).add(item);
      }
    } else {
      for (final item in visibleItems
          .where((i) => i.contentType == _zappingType)) {
        grouped.putIfAbsent(item.groupTitle, () => []).add(item);
      }
    }

    final groupNames = grouped.keys.toList();
    final selectedItems = _selectedZappingGroup != null
        ? (grouped[_selectedZappingGroup!] ?? const <IptvItem>[])
        : const <IptvItem>[];

    return FocusScope(
      autofocus: true,
      child: Align(
        alignment: Alignment.centerLeft,
        child: GestureDetector(
          onTap: () {},
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 20, 0, 20),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // BARRA 1: GRUPOS (Canais / Filmes / Séries)
                FocusTraversalGroup(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(24),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
                      child: Container(
                        width: 280,
                        height: double.infinity,
                        padding: const EdgeInsets.fromLTRB(14, 18, 14, 14),
                        decoration: BoxDecoration(
                          color: const Color(0xA8000000),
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
                                  onPressed: () {
                                    setState(() {
                                      _showZappingDrawer = false;
                                      _selectedZappingGroup = null;
                                    });
                                    _showHudAndFocusPlay();
                                  },
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    color: Colors.white70,
                                    size: 20,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            // Seletor de tipo 100% focável: Canais | Filmes | Séries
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
                                'GRUPOS  (OK ou ▶ abrir)',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.7,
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

                                        return TvFocusable(
                                          autofocus: idx == 0 && _selectedZappingGroup == null,
                                          borderRadius: 12,
                                          focusScale: 1.025,
                                          onActivate: () => setState(() {
                                            _selectedZappingGroup = gName;
                                          }),
                                          onMoveRight: () => setState(() {
                                            _selectedZappingGroup = gName;
                                          }),
                                          builder: (_, isFocused) => AnimatedContainer(
                                            duration: const Duration(milliseconds: 150),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 12,
                                              vertical: 11,
                                            ),
                                            decoration: BoxDecoration(
                                              color: isSelected || isFocused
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
                                                      fontWeight: isSelected || isFocused
                                                          ? FontWeight.w700
                                                          : FontWeight.w500,
                                                      color: isSelected || isFocused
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
                                                    color: isSelected || isFocused
                                                        ? const Color(0x99111114)
                                                        : Colors.white54,
                                                  ),
                                                ),
                                                const SizedBox(width: 4),
                                                Icon(
                                                  Icons.chevron_right_rounded,
                                                  size: 18,
                                                  color: isSelected || isFocused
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
                ),

                // BARRA 2: CONTEÚDOS DO GRUPO SELECIONADO
                if (_selectedZappingGroup != null) ...[
                  const SizedBox(width: 12),
                  FocusTraversalGroup(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(24),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
                        child: Container(
                          width: 356,
                          height: double.infinity,
                          padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
                          decoration: BoxDecoration(
                            color: const Color(0xA0000000),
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
                                    icon: const Icon(
                                      Icons.chevron_left_rounded,
                                      color: Colors.white70,
                                      size: 22,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              const Text(
                                'OK reproduzir • ◀ voltar aos grupos',
                                style: TextStyle(fontSize: 11, color: Colors.white54),
                              ),
                              const SizedBox(height: 10),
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

                                    return TvFocusable(
                                      autofocus: idx == 0,
                                      borderRadius: 14,
                                      focusScale: 1.025,
                                      onActivate: () =>
                                          _playItemFromGroup(entry, selectedItems),
                                      onMoveLeft: () =>
                                          setState(() => _selectedZappingGroup = null),
                                      builder: (_, isFocused) => Container(
                                        padding: const EdgeInsets.all(13),
                                        decoration: BoxDecoration(
                                          color: isFocused
                                              ? const Color(0x38FFFFFF)
                                              : (isPlayingNow
                                                  ? const Color(0x2EFFFFFF)
                                                  : const Color(0x16FFFFFF)),
                                          borderRadius: BorderRadius.circular(14),
                                          border: Border.all(
                                            color: isPlayingNow
                                                ? const Color(0x88FFFFFF)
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
                                                      color: Colors.white70,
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
                  ),
                ],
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
    final downloadState = ref.watch(downloadManagerProvider);
    final ManagedDownload? currentDownload = downloadState.downloads
        .where((entry) => entry.item.id == _currentItem.id)
        .firstOrNull;

    // Watch only EPG data: watch-progress is persisted every 15 s. Watching the full
    // AppState here rebuilt the active video screen on each history write.
    final epg = ref.watch(
      appStateProvider.select((state) => state.epgByChannel),
    );
    final now = DateTime.now();
    final progs = EpgService.programsForChannel(_currentItem, epg);
    final nowProg = EpgService.currentProgram(progs, now);
    final nextProg = EpgService.nextProgram(progs, now);
    final timeFmt = DateFormat('HH:mm');
    final isLive = _currentItem.contentType == MediaContentType.live;
    final resDimensions = (_telemetry.width > 0 && _telemetry.height > 0)
        ? '${_telemetry.width}×${_telemetry.height}'
        : _telemetry.resolutionLabel;
    final favTargetId = _currentItem.seriesId ?? _currentItem.id;
    final isFav = ref.watch(
      appStateProvider.select((s) => s.activeUser.favoriteIds.contains(favTargetId)),
    );

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0x58000000),
            Color(0x18000000),
            Colors.transparent,
            Color(0x28000000),
            Color(0x68000000),
          ],
          stops: [0.0, 0.22, 0.48, 0.74, 1.0],
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 34, vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // TOP BAR — 100% focável por controle remoto
          FocusTraversalGroup(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _OsdActionButton(
                  icon: Icons.arrow_back_rounded,
                  label: 'Sair',
                  onActivate: _exitPlayer,
                  onFocus: _scheduleHudAutoHide,
                ),
                const SizedBox(width: 14),
                if (_currentItem.logoUrl != null && _currentItem.logoUrl!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(right: 14),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        width: 48,
                        height: 48,
                        color: const Color(0x33FFFFFF),
                        child: Image.network(
                          _currentItem.logoUrl!,
                          fit: BoxFit.contain,
                          errorBuilder: (_, __, ___) =>
                              const Icon(Icons.tv_rounded, color: Colors.white54),
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (isLive)
                            Container(
                              margin: const EdgeInsets.only(right: 10),
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: AppleTvColors.liveRed,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.circle, size: 7, color: Colors.white),
                                  SizedBox(width: 5),
                                  Text(
                                    'AO VIVO',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.6,
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          Flexible(
                            child: Text(
                              _currentItem.title,
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.4,
                                color: Colors.white,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        nowProg != null
                            ? '${timeFmt.format(nowProg.start)}–${timeFmt.format(nowProg.end)}  ${nowProg.title}${nextProg != null ? '   •   A seguir: ${nextProg.title}' : ''}'
                            : _currentItem.groupTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, color: Color(0xB8FFFFFF)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                // Barra de Telemetria clicável/focável para abrir o Painel Técnico
                TvFocusable(
                  borderRadius: 14,
                  focusScale: 1.03,
                  onActivate: () {
                    setState(() => _showTechHud = !_showTechHud);
                    _scheduleHudAutoHide();
                  },
                  onFocusChanged: (f) {
                    if (f) _scheduleHudAutoHide();
                  },
                  builder: (_, focused) => ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          color: focused ? const Color(0x88000000) : const Color(0x5C000000),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: focused ? Colors.white : const Color(0x28FFFFFF),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _TelemetryBadge(
                              icon: Icons.hd_outlined,
                              text: resDimensions,
                              accent: AppleTvColors.hdrCyan,
                            ),
                            const _TelemetryDivider(),
                            _TelemetryBadge(
                              icon: Icons.memory_rounded,
                              text: _telemetry.videoCodec,
                              accent: Colors.white70,
                            ),
                            if (_telemetry.dynamicRange != DynamicRangeType.sdr) ...[
                              const _TelemetryDivider(),
                              _TelemetryBadge(
                                icon: Icons.hdr_on_rounded,
                                text: _telemetry.dynamicRangeLabel,
                                accent: _telemetry.dynamicRange == DynamicRangeType.dolbyVision
                                    ? AppleTvColors.dolbyGold
                                    : AppleTvColors.hdrCyan,
                              ),
                            ],
                            const _TelemetryDivider(),
                            _TelemetryBadge(
                              icon: Icons.surround_sound_rounded,
                              text: '${_telemetry.audioCodec} · ${_telemetry.audioLabel}',
                              accent: _telemetry.spatialFormat == AudioSpatialFormat.dolbyAtmos
                                  ? AppleTvColors.atmosPurple
                                  : const Color(0xFF30D158),
                            ),
                            const _TelemetryDivider(),
                            Text(
                              timeFmt.format(now),
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Aviso discreto de retomada automática ("Retomando de MM:SS")
          if (_resumeNotice != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Align(
                alignment: Alignment.topCenter,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0x99000000),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: const Color(0x55FFFFFF), width: 1.1),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.history_rounded, size: 17, color: AppleTvColors.hdrCyan),
                      const SizedBox(width: 8),
                      Text(
                        _resumeNotice!,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          // Card técnico flutuante opcional (tecla I ou botão Info)
          if (_showTechHud)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Align(
                alignment: Alignment.topRight,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                    child: Container(
                      width: 340,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0x99000000),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0x2BFFFFFF)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'INFORMAÇÕES TÉCNICAS DO STREAM',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.8,
                              color: AppleTvColors.hdrCyan,
                            ),
                          ),
                          const SizedBox(height: 10),
                          _TechRow('Resolução', '$resDimensions (${_telemetry.resolutionLabel})'),
                          _TechRow('Codec de Vídeo', _telemetry.videoCodec),
                          if (Platform.isWindows) ...[
                            _TechRow('Decodificação', _telemetry.videoDecoder),
                            _TechRow('Descartes no decoder', '${_telemetry.decoderFrameDrops}'),
                          ],
                          _TechRow('Alcance Dinâmico', _telemetry.dynamicRangeLabel),
                          _TechRow(
                            'Áudio',
                            '${_telemetry.audioCodec} • ${_telemetry.audioChannels} canais (${_telemetry.audioLabel})',
                          ),
                          _TechRow('Passthrough', _telemetry.passthroughActive ? 'Ativo' : 'PCM Automático'),
                          _TechRow('Motor', _engine.engineName),
                          _TechRow('Grupo', _currentItem.groupTitle),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),

          const Spacer(),

          // RICH 3-TIER BROADCAST OSD (100% Controle Remoto)
          ClipRRect(
            key: _osdPanelKey,
            borderRadius: BorderRadius.circular(24),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 36, sigmaY: 36),
              child: Container(
                padding: const EdgeInsets.fromLTRB(22, 16, 22, 12),
                decoration: BoxDecoration(
                  color: const Color(0x78000000),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: const Color(0x2EFFFFFF)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.6),
                      blurRadius: 30,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // TIER 1: Broadcast Info (Logo + EPG Agora/A Seguir + Sinopse + Specs ao vivo)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: Container(
                            width: 62,
                            height: 62,
                            color: const Color(0x22FFFFFF),
                            child: _currentItem.logoUrl != null &&
                                    _currentItem.logoUrl!.isNotEmpty
                                ? Image.network(
                                    _currentItem.logoUrl!,
                                    fit: BoxFit.contain,
                                    errorBuilder: (_, __, ___) => const Icon(
                                      Icons.live_tv_rounded,
                                      size: 30,
                                      color: Colors.white54,
                                    ),
                                  )
                                : const Icon(Icons.live_tv_rounded, size: 30, color: Colors.white54),
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                                    decoration: BoxDecoration(
                                      color: const Color(0x26FFFFFF),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      'CH ${(_queueIndex + 1).toString().padLeft(2, '0')} • ${_currentItem.groupTitle}',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: AppleTvColors.hdrCyan,
                                      ),
                                    ),
                                  ),
                                  if (nowProg != null) ...[
                                    const SizedBox(width: 10),
                                    Text(
                                      'Faltam ${nowProg.end.difference(now).inMinutes.clamp(0, 999)} min',
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.white60,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 5),
                              Text(
                                nowProg != null ? nowProg.title : _currentItem.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.3,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                nowProg?.description ??
                                    _currentItem.synopsis ??
                                    'Transmissão em qualidade nativa • Motor ${_engine.engineName}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  height: 1.32,
                                  color: Color(0xB3FFFFFF),
                                ),
                              ),
                              if (nextProg != null) ...[
                                const SizedBox(height: 5),
                                Row(
                                  children: [
                                    const Text(
                                      'A SEGUIR: ',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: AppleTvColors.dolbyGold,
                                      ),
                                    ),
                                    Expanded(
                                      child: Text(
                                        '${timeFmt.format(nextProg.start)}  ${nextProg.title}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.white70,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 18),
                        Container(
                          padding: const EdgeInsets.all(11),
                          decoration: BoxDecoration(
                            color: const Color(0x1AFFFFFF),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0x1FFFFFFF)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                '$resDimensions${_telemetry.frameRate > 0 ? ' • ${_telemetry.frameRate.toStringAsFixed(1)} fps' : ''}',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppleTvColors.hdrCyan,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${_telemetry.videoCodec} • ${_telemetry.dynamicRangeLabel}${_telemetry.videoBitrateKbps > 0 ? ' • ${(_telemetry.videoBitrateKbps / 1000).toStringAsFixed(1)} Mbps' : ''}',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white70,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${_telemetry.audioCodec} • ${_telemetry.audioLabel} (${_telemetry.audioChannels}ch)',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: _telemetry.spatialFormat == AudioSpatialFormat.dolbyAtmos
                                      ? AppleTvColors.atmosPurple
                                      : const Color(0xFF30D158),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 12),

                    // TIER 2: Linha de Timeshift ao Vivo (quando habilitada) + Barra EPG ou Scrubber VOD
                    if (isLive &&
                        ref.watch(appStateProvider.select(
                          (state) => state.avSettings.enableLiveTimeshift,
                        ))) ...[
                      FocusTraversalGroup(
                        child: TvTimeshiftBar(
                          bufferedSeconds: _state.timeshiftBufferSeconds,
                          behindLiveSeconds: _state.timeshiftBehindSeconds,
                          onSeekRelative: (d) => _engine.seekRelative(d),
                          onTogglePlayPause: () =>
                              _state.isPlaying ? _engine.pause() : _engine.play(),
                          onJumpToLive: () => _engine.jumpToLive(),
                          onInteraction: _scheduleHudAutoHide,
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (isLive && nowProg != null) ...[
                      Row(
                        children: [
                          Text(
                            timeFmt.format(nowProg.start),
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: Colors.white70,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(99),
                              child: LinearProgressIndicator(
                                value: nowProg.progressAt(now),
                                minHeight: 5,
                                backgroundColor: Colors.white12,
                                color: Colors.white70,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            timeFmt.format(nowProg.end),
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: Colors.white70,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                    ] else if (!isLive && _state.duration.inSeconds > 0) ...[
                      FocusTraversalGroup(
                        child: TvScrubberBar(
                          position: _state.position,
                          duration: _state.duration,
                          onSeek: (d) => _engine.seek(d),
                          onTogglePlayPause: () =>
                              _state.isPlaying ? _engine.pause() : _engine.play(),
                          onInteraction: _scheduleHudAutoHide,
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],

                    // TIER 3: Barra de Controles 100% focável por controle remoto
                    FocusTraversalGroup(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _OsdActionButton(
                              icon: Icons.menu_open_rounded,
                              label: 'Grupos',
                              onActivate: _toggleZapping,
                              onFocus: _scheduleHudAutoHide,
                            ),
                            if (isSeries &&
                                _state.position >= SeriesPlaybackPolicy.minimumIntroMarker &&
                                _state.position <= SeriesPlaybackPolicy.markerSetupWindow) ...[
                              const SizedBox(width: 8),
                              _OsdActionButton(
                                icon: Icons.flag_outlined,
                                label: _introEndMarker == null
                                    ? 'Marcar fim abertura'
                                    : 'Ajustar marca abertura',
                                onActivate: _markIntroEnd,
                                onFocus: _scheduleHudAutoHide,
                              ),
                            ],
                            const SizedBox(width: 8),
                            if (hasNext) ...[
                              _OsdActionButton(
                                icon: Icons.skip_previous_rounded,
                                tooltip: isSeries ? 'Episódio anterior' : 'Canal anterior',
                                onActivate: () => _switchToIndex(_queueIndex - 1),
                                onFocus: _scheduleHudAutoHide,
                              ),
                              const SizedBox(width: 6),
                            ],
                            _OsdActionButton(
                              icon: isLive ? Icons.replay_10_rounded : Icons.fast_rewind_rounded,
                              label: isLive ? '-10s' : '-1m',
                              onActivate: () {
                                _engine.seekRelative(isLive
                                    ? const Duration(seconds: -10)
                                    : const Duration(minutes: -1));
                                _scheduleHudAutoHide();
                              },
                              onFocus: _scheduleHudAutoHide,
                            ),
                            const SizedBox(width: 8),
                            _OsdActionButton(
                              focusNode: _playPauseFocusNode,
                              autofocus: true,
                              primary: true,
                              icon: _state.isPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              label: _state.isPlaying ? 'Pausar' : 'Reproduzir',
                              onActivate: () {
                                _state.isPlaying ? _engine.pause() : _engine.play();
                                _scheduleHudAutoHide();
                              },
                              onFocus: _scheduleHudAutoHide,
                            ),
                            const SizedBox(width: 8),
                            _OsdActionButton(
                              icon: isLive ? Icons.forward_10_rounded : Icons.fast_forward_rounded,
                              label: isLive ? '+10s' : '+1m',
                              onActivate: () {
                                _engine.seekRelative(isLive
                                    ? const Duration(seconds: 10)
                                    : const Duration(minutes: 1));
                                _scheduleHudAutoHide();
                              },
                              onFocus: _scheduleHudAutoHide,
                            ),
                            if (hasNext) ...[
                              const SizedBox(width: 6),
                              _OsdActionButton(
                                icon: Icons.skip_next_rounded,
                                tooltip: isSeries ? 'Próximo episódio' : 'Próximo canal',
                                onActivate: () => _switchToIndex(_queueIndex + 1),
                                onFocus: _scheduleHudAutoHide,
                              ),
                            ],
                            const SizedBox(width: 10),
                            TvVolumeControl(
                              volume: _volume,
                              muted: _muted,
                              onChanged: (v) {
                                setState(() {
                                  _volume = v;
                                  _muted = v == 0;
                                });
                                _engine.setVolume(v);
                              },
                              onToggleMute: () {
                                setState(() => _muted = !_muted);
                                _engine.setVolume(_muted ? 0 : _volume);
                              },
                              onInteraction: _scheduleHudAutoHide,
                            ),
                            const SizedBox(width: 10),
                            _OsdActionButton(
                              icon: Icons.surround_sound_rounded,
                              label: 'Áudio',
                              accent: AppleTvColors.hdrCyan,
                              onActivate: () => _showTrackSelector(isAudio: true),
                              onFocus: _scheduleHudAutoHide,
                            ),
                            const SizedBox(width: 8),
                            _OsdActionButton(
                              icon: Icons.closed_caption_rounded,
                              label: 'Legendas',
                              accent: AppleTvColors.dolbyGold,
                              onActivate: () => _showTrackSelector(isAudio: false),
                              onFocus: _scheduleHudAutoHide,
                            ),
                            const SizedBox(width: 8),
                            if (!isLive) ...[
                              _OsdActionButton(
                                icon: Icons.speed_rounded,
                                label: '${_speed}x',
                                onActivate: () {
                                  const speeds = [1.0, 1.25, 1.5, 2.0, 0.75];
                                  final next = speeds[(speeds.indexOf(_speed) + 1) % speeds.length];
                                  setState(() => _speed = next);
                                  _engine.setPlaybackSpeed(next);
                                  _scheduleHudAutoHide();
                                },
                                onFocus: _scheduleHudAutoHide,
                              ),
                              const SizedBox(width: 8),
                              _OsdActionButton(
                                icon: switch (currentDownload?.status) {
                                  DownloadStatus.downloading => Icons.pause_rounded,
                                  DownloadStatus.paused => Icons.play_arrow_rounded,
                                  DownloadStatus.queued => Icons.pause_rounded,
                                  DownloadStatus.failed => Icons.refresh_rounded,
                                  DownloadStatus.completed => Icons.check_circle_rounded,
                                  null => Icons.download_rounded,
                                  _ => Icons.download_rounded,
                                },
                                label: switch (currentDownload?.status) {
                                  DownloadStatus.downloading => currentDownload!.progress > 0
                                      ? 'Baixando ${(currentDownload.progress * 100).round()}%'
                                      : 'Baixando…',
                                  DownloadStatus.paused => 'Retomar',
                                  DownloadStatus.queued => 'Na fila • Pausar',
                                  DownloadStatus.failed => 'Tentar novamente',
                                  DownloadStatus.completed => 'Baixado offline',
                                  null => 'Baixar',
                                  _ => 'Baixar',
                                },
                                onActivate: () {
                                  final task = currentDownload;
                                  if (task == null) {
                                    _queueCurrentDownload();
                                  } else if (task.status == DownloadStatus.downloading ||
                                      task.status == DownloadStatus.queued) {
                                    ref.read(downloadManagerProvider.notifier).pause(task.id);
                                  } else if (task.status == DownloadStatus.paused ||
                                      task.status == DownloadStatus.failed) {
                                    _resumeOrRetryDownload(task);
                                  } else {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('Este vídeo já está na biblioteca offline.')),
                                    );
                                  }
                                },
                                onFocus: _scheduleHudAutoHide,
                              ),
                              if (downloadState.downloads.any((task) =>
                                  task.item.id == _currentItem.id &&
                                  task.status != DownloadStatus.completed)) ...[
                                const SizedBox(width: 8),
                                _OsdActionButton(
                                  icon: Icons.stop_circle_outlined,
                                  label: 'Parar download',
                                  onActivate: _stopCurrentItemDownload,
                                  onFocus: _scheduleHudAutoHide,
                                ),
                              ],
                              const SizedBox(width: 8),
                            ],
                            if (isLive && _state.timeshiftBehindSeconds > 3) ...[
                              _OsdActionButton(
                                icon: Icons.sensors_rounded,
                                label: 'Ir ao Vivo',
                                accent: AppleTvColors.liveRed,
                                onActivate: () {
                                  _engine.jumpToLive();
                                  _scheduleHudAutoHide();
                                },
                                onFocus: _scheduleHudAutoHide,
                              ),
                              const SizedBox(width: 8),
                            ],
                            if (isLive) ...[
                              Builder(
                                builder: (_) {
                                  final recordings = ref.watch(dvrControllerProvider);
                                  final activeRec = recordings
                                      .where((r) =>
                                          r.channelId == _currentItem.id &&
                                          r.status == DvrStatus.recording)
                                      .firstOrNull;
                                  return _OsdActionButton(
                                    icon: activeRec != null
                                        ? Icons.stop_circle_rounded
                                        : Icons.fiber_manual_record_rounded,
                                    label: activeRec != null
                                        ? 'REC ${activeRec.formattedSize}'
                                        : 'REC',
                                    accent: AppleTvColors.liveRed,
                                    onActivate: () {
                                      final ctrl = ref.read(dvrControllerProvider.notifier);
                                      if (activeRec != null) {
                                        ctrl.stopRecording(activeRec.id);
                                      } else {
                                        ctrl.startInstantRecording(_currentItem);
                                      }
                                      _scheduleHudAutoHide();
                                    },
                                    onFocus: _scheduleHudAutoHide,
                                  );
                                },
                              ),
                              const SizedBox(width: 8),
                            ],
                            _OsdActionButton(
                              icon: Icons.aspect_ratio_rounded,
                              label: _aspectMode == 0 ? 'Ajustar' : 'Zoom',
                              onActivate: () {
                                setState(() => _aspectMode = (_aspectMode + 1) % 2);
                                _scheduleHudAutoHide();
                              },
                              onFocus: _scheduleHudAutoHide,
                            ),
                            const SizedBox(width: 8),
                            _OsdActionButton(
                              icon: isFav
                                  ? Icons.favorite_rounded
                                  : Icons.favorite_border_rounded,
                              label: isFav ? 'Favorito' : 'Favoritar',
                              accent: isFav ? AppleTvColors.liveRed : null,
                              onActivate: () {
                                ref
                                    .read(appStateProvider.notifier)
                                    .toggleFavorite(_currentItem.seriesId ?? _currentItem.id);
                                _scheduleHudAutoHide();
                              },
                              onFocus: _scheduleHudAutoHide,
                            ),
                            const SizedBox(width: 8),
                            _OsdActionButton(
                              icon: Icons.refresh_rounded,
                              label: 'Recarregar',
                              onActivate: () {
                                _engine.open(_currentItem);
                                _scheduleHudAutoHide();
                              },
                              onFocus: _scheduleHudAutoHide,
                            ),
                            const SizedBox(width: 8),
                            _OsdActionButton(
                              icon: Icons.info_outline_rounded,
                              label: 'Info',
                              accent: _showTechHud ? AppleTvColors.hdrCyan : null,
                              onActivate: () {
                                setState(() => _showTechHud = !_showTechHud);
                                _scheduleHudAutoHide();
                              },
                              onFocus: _scheduleHudAutoHide,
                            ),
                            if (Platform.isWindows) ...[
                              const SizedBox(width: 8),
                              _OsdActionButton(
                                icon: _isFullscreen
                                    ? Icons.fullscreen_exit_rounded
                                    : Icons.fullscreen_rounded,
                                label: _isFullscreen ? 'Janela' : 'Tela Cheia',
                                onActivate: () {
                                  _toggleFullscreen();
                                  _scheduleHudAutoHide();
                                },
                                onFocus: _scheduleHudAutoHide,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 8),
                    Text(
                      isLive
                          ? 'Setas: navegar controles • OK: confirmar • C: Grupos • G: Áudio • L: Legendas • Voltar: ocultar/sair'
                          : '▲ para barra de tempo (◀ -1 min / ▶ +1 min) • Setas: controles • G: Áudio • L: Legendas • Voltar: ocultar/sair',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, color: Colors.white54),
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
}

class _OsdActionButton extends StatelessWidget {
  final IconData icon;
  final String? label;
  final String? tooltip;
  final Color? accent;
  final bool primary;
  final bool autofocus;
  final FocusNode? focusNode;
  final VoidCallback onActivate;
  final VoidCallback? onFocus;

  const _OsdActionButton({
    required this.icon,
    required this.onActivate,
    this.label,
    this.tooltip,
    this.accent,
    this.primary = false,
    this.autofocus = false,
    this.focusNode,
    this.onFocus,
  });

  @override
  Widget build(BuildContext context) {
    final child = TvFocusable(
      focusNode: focusNode,
      autofocus: autofocus,
      borderRadius: 12,
      focusScale: 1.06,
      onActivate: onActivate,
      onFocusChanged: (f) {
        if (f) onFocus?.call();
      },
      builder: (_, isFocused) {
        final bg = isFocused
            ? const Color(0xFFF5F5F7)
            : (primary ? const Color(0x3DFFFFFF) : const Color(0x20FFFFFF));
        final fg = isFocused
            ? const Color(0xFF111114)
            : (accent ?? Colors.white);

        return AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: EdgeInsets.symmetric(
            horizontal: label != null ? 13 : 10,
            vertical: 9,
          ),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: primary ? 22 : 19, color: fg),
              if (label != null) ...[
                const SizedBox(width: 6),
                Text(
                  label!,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: isFocused ? const Color(0xFF111114) : Colors.white,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );

    if (tooltip != null && tooltip!.isNotEmpty) {
      return Tooltip(message: tooltip!, child: child);
    }
    return child;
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
      child: TvFocusable(
        borderRadius: 10,
        focusScale: 1.04,
        onActivate: onTap,
        builder: (_, isFocused) => AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(vertical: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected || isFocused
                ? const Color(0xFFF5F5F7)
                : const Color(0x1EFFFFFF),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: selected || isFocused ? const Color(0xFF111114) : Colors.white70,
            ),
          ),
        ),
      ),
    );
  }
}

class _TelemetryBadge extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color accent;

  const _TelemetryBadge({
    required this.icon,
    required this.text,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: accent),
        const SizedBox(width: 5),
        Text(
          text,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: Color(0xFFF5F5F7),
          ),
        ),
      ],
    );
  }
}

class _TelemetryDivider extends StatelessWidget {
  const _TelemetryDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 10),
      width: 1,
      height: 14,
      color: const Color(0x33FFFFFF),
    );
  }
}

class _TechRow extends StatelessWidget {
  final String label;
  final String value;

  const _TechRow(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          SizedBox(
            width: 122,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, color: Colors.white54),
            ),
          ),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
