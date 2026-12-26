import 'dart:async';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../models/iptv_models.dart';
import 'aura_player_engine.dart';
import 'live_stream_url_fallback.dart';

/// Motor de reprodução Windows baseado em libmpv (media_kit).
/// Mantém o renderizador nativo de textura do media_kit_video (sem sobrescrever `vo`)
/// para reprodução de HLS, MPEG-TS, DASH, MKV, MP4, 4K, HDR e áudio 5.1/7.1/Atmos.
class WindowsMpvEngine implements AuraPlayerEngine {
  late final Player _player;
  late final VideoController _videoController;

  final _stateCtrl = StreamController<PlaybackState>.broadcast();
  final _telemetryCtrl = StreamController<StreamTelemetry>.broadcast();
  final _audioTracksCtrl = StreamController<List<MediaTrackOption>>.broadcast();
  final _subTracksCtrl = StreamController<List<MediaTrackOption>>.broadcast();

  final List<StreamSubscription> _subs = [];
  PlayerAudioVideoSettings _settings = const PlayerAudioVideoSettings(audioPassthrough: false);

  bool _initialized = false;
  bool _disposed = false;
  Timer? _telemetryTimer;
  Timer? _timeshiftTimer;
  Timer? _liveHealthTimer;
  double _liveFps = 0;
  double _volume = 100.0;
  int _liveBitrateKbps = 0;
  String _activeVideoDecoder = '—';
  int _decoderFrameDrops = 0;
  bool _isPlaying = false;
  bool _isBuffering = true;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  String? _error;
  bool _isLiveItem = false;
  bool _fullscreenPresentationMode = false;
  DateTime? _liveOpenTime;
  int _timeshiftBufferSec = 0;
  int _timeshiftBehindSec = 0;
  int _lastPositionEmitMs = 0;
  IptvItem? _currentItem;
  String? _activeStreamUrl;
  DateTime? _lastLiveProgressAt;
  Duration _lastLiveProgressPosition = Duration.zero;
  bool _liveHasStarted = false;
  bool _liveFormatFallbackAttempted = false;
  bool _liveFormatFallbackPending = false;
  bool _liveStallReported = false;
  int _liveRecoveryAttempts = 0;
  bool _userPaused = false;

  @override
  String get engineName => 'libmpv (Windows Native GPU)';

  @override
  Stream<PlaybackState> get stateStream => _stateCtrl.stream;

  @override
  Stream<StreamTelemetry> get telemetryStream => _telemetryCtrl.stream;

  @override
  Stream<List<MediaTrackOption>> get audioTracksStream => _audioTracksCtrl.stream;

  @override
  Stream<List<MediaTrackOption>> get subtitleTracksStream => _subTracksCtrl.stream;

  @override
  Future<void> initialize(PlayerAudioVideoSettings settings) async {
    _settings = settings;
    _player = Player(
      configuration: const PlayerConfiguration(
        bufferSize: 64 * 1024 * 1024,
        logLevel: MPVLogLevel.warn,
      ),
    );
    _videoController = VideoController(
      _player,
      configuration: VideoControllerConfiguration(
        // On Windows, keep media_kit_video's GPU texture output enabled. Disabling
        // this selects CPU pixel-buffer presentation, which can stall even when
        // mpv reports zero decoder drops. Decoder hardware acceleration is set
        // separately to auto-safe below, retaining software decode as a fallback.
        enableHardwareAcceleration: true,
      ),
    );

    _initialized = true;
    if (_disposed) {
      await _player.stop();
      await _player.dispose();
      return;
    }
    await applySettings(settings);
    _bindListeners();
    // Interroga as estatísticas nativas com baixa frequência para não competir com o decode.
    _telemetryTimer = Timer.periodic(const Duration(seconds: 10), (_) => _pollLiveMpvStats());
    _timeshiftTimer = Timer.periodic(const Duration(seconds: 1), (_) => _pollTimeshift());
    _liveHealthTimer = Timer.periodic(const Duration(seconds: 1), (_) => _checkLiveHealth());
  }

  Future<void> _safeSetMpvProperty(String key, String value) async {
    try {
      final platform = _player.platform;
      if (platform is NativePlayer) {
        await platform.setProperty(key, value);
      }
    } catch (_) {
      // Ignora propriedades não aceitas pelo backend sem interromper a reprodução.
    }
  }

  Future<void> setFullscreenPresentationMode(bool enabled) async {
    _fullscreenPresentationMode = enabled;
    final videoSync = enabled ? 'display-resample' : 'audio';
    if (_initialized && !_disposed) {
      await _safeSetMpvProperty('video-sync', videoSync);
    }
  }

  String get _videoSyncMode =>
      _fullscreenPresentationMode ? 'display-resample' : 'audio';

  @override
  Future<void> applySettings(PlayerAudioVideoSettings settings) async {
    _settings = settings;

    // Always prefer D3D11 hardware decoding on Windows. `auto-safe` deliberately
    // falls back to software decoding for unsupported codecs/drivers, while the
    // GPU texture output remains enabled independently in VideoController.
    await _safeSetMpvProperty('hwdec', 'auto-safe');
    // Use display-aware pacing only in fullscreen, where refresh-cadence judder is
    // more visible; retain the audio clock in ordinary windowed playback.
    await _safeSetMpvProperty('video-sync', _videoSyncMode);
    await _safeSetMpvProperty('tone-mapping', 'bt.2446a');
    await _safeSetMpvProperty('hdr-compute-peak', 'no');

    // Áudio: por padrão usa WASAPI compartilhado (funciona em qualquer PC/fone/caixa/HDMI).
    // Só ativa passthrough SPDIF/HDMI quando o usuário ligar explicitamente nos Ajustes.
    if (settings.audioPassthrough) {
      await _safeSetMpvProperty('audio-spdif', 'ac3,eac3,dts,dts-hd,truehd');
      // Deixe o mpv negociar o melhor layout suportado (stereo, 5.1, 7.1 etc.).
      await _safeSetMpvProperty('audio-channels', 'auto');
    } else {
      await _safeSetMpvProperty('audio-spdif', '');
      await _safeSetMpvProperty('audio-exclusive', 'no');
      // Shared mode ainda permite PCM multicanal quando o dispositivo oferece suporte.
      await _safeSetMpvProperty('audio-channels', 'auto');
    }

    // Cache de reprodução VOD: mantém uma janela útil para absorver variações da rede,
    // mas não reserva a janela de timeshift (30 min) para filmes e episódios.
    await _safeSetMpvProperty('cache', 'yes');
    await _safeSetMpvProperty('cache-on-disk', 'no');
    await _safeSetMpvProperty('cache-secs', '90');
    await _safeSetMpvProperty('demuxer-max-bytes', '192MiB');
    await _safeSetMpvProperty('demuxer-max-back-bytes', '32MiB');
    await _safeSetMpvProperty('demuxer-seekable-cache', 'auto');
    await _safeSetMpvProperty('force-seekable', 'no');
    await _safeSetMpvProperty('network-timeout', '15');

    await _configureCacheForCurrentItem();
  }

  Future<void> _configureCacheForCurrentItem() async {
    final isLive = _isLiveItem;
    final useLiveTimeshift = isLive && _settings.enableLiveTimeshift;
    final vod = !isLive;
    // VOD ganha cache maior e pausa controlada para reabastecer em vez de deixar
    // o vídeo ficar irregular quando a origem entrega dados em rajadas.
    await _safeSetMpvProperty(
      'cache-secs',
      useLiveTimeshift ? '1800' : (vod ? '180' : '90'),
    );
    await _safeSetMpvProperty(
      'demuxer-max-bytes',
      useLiveTimeshift ? '128MiB' : (vod ? '256MiB' : '192MiB'),
    );
    await _safeSetMpvProperty(
      'demuxer-max-back-bytes',
      useLiveTimeshift ? '64MiB' : '32MiB',
    );
    // Let mpv detect whether each live source is genuinely seekable; forcing
    // seekable-cache on for every IPTV endpoint can stall non-range MPEG-TS.
    await _safeSetMpvProperty('demuxer-seekable-cache', isLive ? 'auto' : 'yes');
    // Preserve the current window/fullscreen presentation policy when the media
    // item changes and its cache settings are reapplied.
    await _safeSetMpvProperty('video-sync', _videoSyncMode);

    // Linear IPTV was previously configured with cache-pause disabled, so a
    // short network/HLS segment gap surfaced directly as a 1-3 second freeze.
    // Let mpv hold playback during an underrun and refill the user-selected
    // amount of live buffer before resuming. This setting is independent of
    // timeshift: it applies to every live channel, even when timeshift is off.
    await _safeSetMpvProperty('cache-pause', 'yes');
    // Keep live channel startup quick. Pre-buffering at the full user-selected
    // wait caused an 8-second delay before the first picture; VOD retains its
    // existing initial buffer behavior.
    await _safeSetMpvProperty('cache-pause-initial', vod ? 'yes' : 'no');
    if (isLive) {
      // Cap live rebuffer recovery to 2-4 seconds. The configured 4/8/16-second
      // window still affects the demuxer cache, but should not turn a brief dip
      // into an 8-16 second frozen screen.
      final liveRebufferSeconds =
          (_settings.bufferDurationMs.clamp(4000, 16000) / 2000)
              .round()
              .clamp(2, 4);
      await _safeSetMpvProperty('cache-pause-wait', '$liveRebufferSeconds');
    } else if (vod) {
      await _safeSetMpvProperty('cache-pause-wait', '5');
    }
    // Never force a live HTTP response to be seekable: many IPTV MPEG-TS feeds
    // do not support range requests. HLS exposes its own sliding seek window;
    // other sources keep their actual capabilities and avoid costly fake seeks.
    await _safeSetMpvProperty('force-seekable', 'no');
  }

  void _bindListeners() {
    _subs.add(_player.stream.playing.listen((v) {
      _isPlaying = v;
      if (v) _error = null;
      // mpv can report `playing` while it is still filling the first live
      // packets. Only advancing media position proves that live playback began.
      _emitState();
    }));
    _subs.add(_player.stream.buffering.listen((v) {
      _isBuffering = v;
      _emitState();
    }));
    _subs.add(_player.stream.position.listen((v) {
      _position = v;
      if (_isLiveItem && v > _lastLiveProgressPosition) {
        _lastLiveProgressPosition = v;
        _lastLiveProgressAt = DateTime.now();
        _liveHasStarted = true;
        _liveRecoveryAttempts = 0;
        _liveStallReported = false;
      }
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (nowMs - _lastPositionEmitMs >= 1000) {
        _lastPositionEmitMs = nowMs;
        _emitState();
      }
    }));
    _subs.add(_player.stream.duration.listen((v) {
      _duration = v;
      _emitState();
    }));
    _subs.add(_player.stream.error.listen((err) {
      if (err.trim().isEmpty || _liveFormatFallbackPending) return;
      if (_isLiveItem) {
        unawaited(() async {
          final recovered = await _recoverLiveStream();
          if (!recovered && !_disposed && !_liveFormatFallbackPending &&
              !_liveStallReported) {
            _error = err;
            _isBuffering = false;
            _emitState();
          }
        }());
        return;
      }
      _error = err;
      _isBuffering = false;
      _emitState();
    }));
    _subs.add(_player.stream.tracks.listen((tracks) {
      final activeAudio = _player.state.track.audio;
      final activeSub = _player.state.track.subtitle;

      _audioTracksCtrl.add(
        tracks.audio
            .where((t) => t.id != 'no')
            .map((t) => MediaTrackOption(
                  id: t.id,
                  label: t.title ?? t.language ?? 'Áudio ${t.id}',
                  language: t.language,
                  codec: t.codec,
                  channels: t.channelscount,
                  selected: t.id == activeAudio.id,
                ))
            .toList(),
      );

      _subTracksCtrl.add(
        tracks.subtitle
            .map((t) => MediaTrackOption(
                  id: t.id,
                  label: t.id == 'no'
                      ? 'Desativadas'
                      : (t.title ?? t.language ?? 'Legenda ${t.id}'),
                  language: t.language,
                  selected: t.id == activeSub.id,
                ))
            .toList(),
      );

      _emitTelemetry();
    }));

    _subs.add(_player.stream.videoParams.listen((_) => _emitTelemetry()));
    _subs.add(_player.stream.audioParams.listen((_) => _emitTelemetry()));
  }

  void _emitState() {
    if (_stateCtrl.isClosed) return;
    _stateCtrl.add(PlaybackState(
      isPlaying: _isPlaying,
      isBuffering: _isBuffering,
      position: _position,
      duration: _duration,
      errorMessage: _error,
      timeshiftBufferSeconds: _timeshiftBufferSec,
      timeshiftBehindSeconds: _timeshiftBehindSec,
    ));
  }

  void _checkLiveHealth() {
    if (_disposed || !_isLiveItem || _userPaused ||
        _liveFormatFallbackPending || _liveStallReported) {
      return;
    }
    final lastProgressAt = _lastLiveProgressAt;
    if (lastProgressAt == null) return;
    final stalledFor = DateTime.now().difference(lastProgressAt);

    // Never infer a stall from mpv's `playing` flag alone. Before the first
    // advancing timestamp, allow initial HLS setup to finish; after a recovery
    // attempt, refresh that URL once if it still has not produced media.
    if (!_liveHasStarted) {
      if (_liveRecoveryAttempts > 0 &&
          stalledFor >= const Duration(seconds: 12)) {
        unawaited(_recoverLiveStream());
      }
      return;
    }

    // Ignore ordinary 1-3 second HLS gaps and allow a full segment interval.
    // Refresh only after 12 seconds of explicit buffering or 15 seconds with no
    // position movement, rather than waiting through the server's ~30s retry.
    final stallLimit = _isBuffering
        ? const Duration(seconds: 12)
        : const Duration(seconds: 15);
    if (stalledFor >= stallLimit) unawaited(_recoverLiveStream());
  }

  void _reportLiveStall() {
    if (_disposed || _liveStallReported) return;
    _liveStallReported = true;
    _error = 'O canal ao vivo não avançou após duas tentativas de reconexão.';
    _isBuffering = false;
    _emitState();
  }

  Future<bool> _recoverLiveStream() async {
    if (_disposed || !_isLiveItem || _liveFormatFallbackPending) return false;
    if (_liveRecoveryAttempts >= 2) {
      _reportLiveStall();
      return false;
    }
    final current = _currentItem;
    if (current == null) return false;

    final activeUrl = _activeStreamUrl ?? current.streamUrl;
    var targetUrl = activeUrl;
    if (!_liveFormatFallbackAttempted) {
      final hlsUrl = LiveStreamUrlFallback.xtreamTsToHls(activeUrl);
      if (hlsUrl != null) {
        targetUrl = hlsUrl;
        _liveFormatFallbackAttempted = true;
      }
    }

    _liveRecoveryAttempts++;
    _liveFormatFallbackPending = true;
    _liveHasStarted = false;
    _liveStallReported = false;
    _lastLiveProgressAt = DateTime.now();
    _lastLiveProgressPosition = Duration.zero;
    _error = null;
    _isBuffering = true;
    _emitState();
    try {
      await _openItem(
        current.copyWith(streamUrl: targetUrl),
        resetLiveFallback: false,
      );
      return true;
    } finally {
      _liveFormatFallbackPending = false;
    }
  }

  void _pollTimeshift() {
    if (_disposed || !_initialized || !_isLiveItem ||
        !_settings.enableLiveTimeshift || _liveOpenTime == null) return;
    _timeshiftBufferSec = DateTime.now().difference(_liveOpenTime!).inSeconds.clamp(0, 3600);
    // A cache underrun also sets mpv's `playing` state false. Count timeshift
    // only when the user explicitly paused; buffering must not invent a growing
    // offset behind live (or make the OSD's “Ir ao vivo” seek incorrectly).
    if (_userPaused) {
      _timeshiftBehindSec = (_timeshiftBehindSec + 1).clamp(0, _timeshiftBufferSec);
    } else {
      _timeshiftBehindSec = _timeshiftBehindSec.clamp(0, _timeshiftBufferSec);
    }
    _emitState();
  }

  Future<void> _pollLiveMpvStats() async {
    if (_disposed || !_initialized) return;
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    try {
      final fpsRaw = await platform.getProperty('estimated-vf-fps');
      final fps = double.tryParse(fpsRaw) ?? 0;
      if (fps > 0) _liveFps = fps;
    } catch (_) {}
    // hwdec-current is authoritative: `no` means software decode; a value such as
    // `d3d11va` means libmpv has an active hardware decoder for this stream.
    try {
      final decoder = await platform.getProperty('hwdec-current');
      if (decoder.isNotEmpty) {
        _activeVideoDecoder = decoder == 'no' ? 'Software (CPU)' : 'GPU ($decoder)';
      }
    } catch (_) {}
    try {
      final dropsRaw = await platform.getProperty('decoder-frame-drop-count');
      final drops = int.tryParse(dropsRaw);
      if (drops != null) _decoderFrameDrops = drops;
    } catch (_) {}
    try {
      final brRaw = await platform.getProperty('video-bitrate');
      final brBps = double.tryParse(brRaw) ?? 0;
      if (brBps > 0) _liveBitrateKbps = (brBps / 1000).round();
    } catch (_) {}
    _emitTelemetry();
  }

  void _emitTelemetry() {
    if (_telemetryCtrl.isClosed) return;
    final vp = _player.state.videoParams;
    final ap = _player.state.audioParams;
    final activeAudio = _player.state.track.audio;
    final activeVideo = _player.state.track.video;

    final codecAudio = (activeAudio.codec ?? '').toLowerCase();
    final channels = ap.channelCount ?? activeAudio.channelscount ?? 2;

    AudioSpatialFormat spatial = AudioSpatialFormat.stereo;
    if (codecAudio.contains('truehd')) {
      spatial = AudioSpatialFormat.dolbyTrueHd;
    } else if (codecAudio.contains('eac3') && channels >= 6) {
      spatial = AudioSpatialFormat.dolbyAtmos;
    } else if (codecAudio.contains('dts') && channels >= 8) {
      spatial = AudioSpatialFormat.dtsHdMa;
    } else if (codecAudio.contains('dts')) {
      spatial = AudioSpatialFormat.dts;
    } else if (channels >= 8) {
      spatial = AudioSpatialFormat.surround71;
    } else if (channels >= 6) {
      spatial = AudioSpatialFormat.surround51;
    }

    final colormatrix = (vp.colormatrix ?? '').toLowerCase();
    DynamicRangeType dr = DynamicRangeType.sdr;
    if (colormatrix.contains('dolby') ||
        (activeVideo.codec ?? '').toLowerCase().contains('dvhe')) {
      dr = DynamicRangeType.dolbyVision;
    } else if (colormatrix.contains('bt.2020') || colormatrix.contains('pq')) {
      dr = DynamicRangeType.hdr10;
    }

    _telemetryCtrl.add(StreamTelemetry(
      videoCodec: (activeVideo.codec ?? 'H264').toUpperCase(),
      width: vp.w ?? 0,
      height: vp.h ?? 0,
      frameRate: _liveFps,
      videoBitrateKbps: _liveBitrateKbps,
      dynamicRange: dr,
      audioCodec: (activeAudio.codec ?? 'AAC').toUpperCase(),
      audioChannels: channels,
      spatialFormat: spatial,
      passthroughActive: _settings.audioPassthrough,
      videoDecoder: _activeVideoDecoder,
      decoderFrameDrops: _decoderFrameDrops,
    ));
  }

  @override
  Future<void> open(IptvItem item) =>
      _openItem(item, resetLiveFallback: true);

  Future<void> _openItem(
    IptvItem item, {
    required bool resetLiveFallback,
  }) async {
    if (_disposed) return;
    if (resetLiveFallback) {
      _currentItem = item;
      _liveFormatFallbackAttempted = false;
      _liveFormatFallbackPending = false;
      _liveStallReported = false;
      _liveRecoveryAttempts = 0;
    }
    _activeStreamUrl = item.streamUrl;
    _userPaused = false;
    _error = null;
    _isPlaying = false;
    _isBuffering = true;
    _position = Duration.zero;
    _duration = Duration.zero;
    _activeVideoDecoder = 'Verificando…';
    _decoderFrameDrops = 0;
    _isLiveItem = item.contentType == MediaContentType.live;
    _liveHasStarted = false;
    _lastLiveProgressAt = _isLiveItem ? DateTime.now() : null;
    _lastLiveProgressPosition = Duration.zero;
    _liveOpenTime = _isLiveItem ? DateTime.now() : null;
    _timeshiftBufferSec = 0;
    _timeshiftBehindSec = 0;
    _emitState();

    final headers = <String, String>{
      'User-Agent': (item.userAgent != null && item.userAgent!.isNotEmpty)
          ? item.userAgent!
          : 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 NexoTV/1.0',
    };
    if (item.referrer != null && item.referrer!.isNotEmpty) {
      headers['Referer'] = item.referrer!;
    }

    try {
      await _configureCacheForCurrentItem();
      await _player.open(
        Media(item.streamUrl, httpHeaders: headers),
        play: true,
      );
      if (_disposed) {
        await _player.setVolume(0.0);
        await _player.stop();
        return;
      }
      await _player.setVolume(_volume);
    } catch (e) {
      _error = 'Falha ao abrir stream: $e';
      _isBuffering = false;
      _emitState();
    }
  }

  @override
  Future<void> play() async {
    _userPaused = false;
    if (_isLiveItem) _lastLiveProgressAt = DateTime.now();
    await _player.play();
  }

  @override
  Future<void> pause() async {
    _userPaused = true;
    await _player.pause();
  }

  @override
  Future<void> seek(Duration position) async {
    await _player.seek(position);
  }

  @override
  Future<void> seekPrecisely(Duration position) async {
    await _player.seek(position);
  }

  @override
  Future<void> seekRelative(Duration delta) async {
    if (!_initialized || _disposed) return;
    if (_isLiveItem && _settings.enableLiveTimeshift) {
      final deltaSec = delta.inSeconds;
      final nextBehind = (_timeshiftBehindSec - deltaSec).clamp(0, _timeshiftBufferSec);
      final actualDelta = _timeshiftBehindSec - nextBehind;
      _timeshiftBehindSec = nextBehind;
      final target = _position + Duration(seconds: actualDelta);
      await _player.seek(target.isNegative ? Duration.zero : target);
      _emitState();
      return;
    }
    final target = _position + delta;
    await _player.seek(target.isNegative ? Duration.zero : target);
  }

  @override
  Future<void> jumpToLive() async {
    if (!_initialized || _disposed) return;
    if (_isLiveItem && _timeshiftBehindSec > 0) {
      final jump = Duration(seconds: _timeshiftBehindSec);
      _timeshiftBehindSec = 0;
      await _player.seek(_position + jump);
      if (!_isPlaying) {
        _userPaused = false;
        await _player.play();
      }
      _emitState();
    }
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume.clamp(0.0, 100.0).toDouble();
    await _player.setVolume(_volume);
  }

  @override
  Future<void> setPlaybackSpeed(double speed) async {
    final clamped = speed.clamp(0.5, 2.0).toDouble();
    await _player.setRate(clamped);
  }

  @override
  Future<void> selectAudioTrack(String trackId) async {
    final target = _player.state.tracks.audio.firstWhere(
      (t) => t.id == trackId,
      orElse: () => AudioTrack.auto(),
    );
    await _player.setAudioTrack(target);
  }

  @override
  Future<void> selectSubtitleTrack(String trackId) async {
    if (trackId == 'no') {
      await _player.setSubtitleTrack(SubtitleTrack.no());
      return;
    }
    final target = _player.state.tracks.subtitle.firstWhere(
      (t) => t.id == trackId,
      orElse: () => SubtitleTrack.auto(),
    );
    await _player.setSubtitleTrack(target);
  }

  @override
  Future<Map<String, dynamic>> queryHardwareCapabilities() async {
    return {
      'platform': 'Windows (libmpv)',
      'hdr10': true,
      'dolbyVision': 'Tone-mapping HDR',
      'atmosPassthrough': 'Opcional via HDMI/SPDIF',
      'dtsHdPassthrough': true,
    };
  }

  @override
  Widget buildVideoSurface(BuildContext context) {
    return Video(
      controller: _videoController,
      controls: NoVideoControls,
      fill: Colors.black,
      fit: BoxFit.contain,
    );
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _telemetryTimer?.cancel();
    _timeshiftTimer?.cancel();
    _liveHealthTimer?.cancel();
    if (_initialized) {
      try {
        await _player.setVolume(0.0);
        await _player.pause();
        await _player.stop();
        await _player.dispose();
      } catch (_) {}
    }
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
    if (!_stateCtrl.isClosed) await _stateCtrl.close();
    if (!_telemetryCtrl.isClosed) await _telemetryCtrl.close();
    if (!_audioTracksCtrl.isClosed) await _audioTracksCtrl.close();
    if (!_subTracksCtrl.isClosed) await _subTracksCtrl.close();
  }
}
