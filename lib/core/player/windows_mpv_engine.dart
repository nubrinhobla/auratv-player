import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';
import '../models/iptv_models.dart';
import 'aura_player_engine.dart';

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
  double _liveFps = 0;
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

  IOSink? _diagnosticSink;
  String? _diagnosticLogPath;
  Timer? _diagnosticTimer;
  Timer? _diagnosticFlushTimer;
  IptvItem? _diagnosticItem;
  bool _diagnosticPollRunning = false;
  DateTime? _lastDiagnosticSampleAt;
  int? _lastDiagnosticPositionMs;

  /// Arquivo JSONL criado automaticamente para esta sessão de reprodução.
  String? get diagnosticsLogPath => _diagnosticLogPath;

  /// Registra o instante e a posição de reprodução quando o usuário percebe
  /// um engasgo visual, sem interromper ou alterar a reprodução.
  void markVideoStutter() {
    _writeDiagnostic('user_reported_video_stutter', {
      'positionMs': _player.state.position.inMilliseconds,
      'isPlaying': _player.state.playing,
      'isBuffering': _player.state.buffering,
    });
    unawaited(_flushDiagnosticLog());
    unawaited(_samplePlaybackDiagnostics());
  }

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
    await _startDiagnosticLog();
    await applySettings(settings);
    _bindListeners();
    // Interroga as estatísticas nativas com baixa frequência para não competir com o decode.
    _telemetryTimer = Timer.periodic(const Duration(seconds: 10), (_) => _pollLiveMpvStats());
    _timeshiftTimer = Timer.periodic(const Duration(seconds: 1), (_) => _pollTimeshift());
  }

  Future<void> _startDiagnosticLog() async {
    try {
      late final Directory directory;
      try {
        final documents = await getApplicationDocumentsDirectory();
        directory = Directory(
          '${documents.path}${Platform.pathSeparator}AuraTV${Platform.pathSeparator}PlaybackDiagnostics',
        );
      } catch (_) {
        directory = Directory(
          '${Directory.systemTemp.path}${Platform.pathSeparator}AuraTV${Platform.pathSeparator}PlaybackDiagnostics',
        );
      }
      await directory.create(recursive: true);
      final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(':', '-');
      final file = File(
        '${directory.path}${Platform.pathSeparator}windows_playback_${stamp}_$pid.jsonl',
      );
      _diagnosticLogPath = file.path;
      _diagnosticSink = file.openWrite(mode: FileMode.writeOnly);
      _writeDiagnostic('session_start', {
        'app': 'AuraTV',
        'platform': Platform.operatingSystem,
        'osVersion': Platform.operatingSystemVersion,
        'runtimeVersion': Platform.version,
        'processId': pid,
        'processorCount': Platform.numberOfProcessors,
        'processorIdentifier': Platform.environment['PROCESSOR_IDENTIFIER'],
        'preferHardwareDecodingSetting': _settings.preferHardwareDecoding,
        'hardwareVideoOutputRequested': true,
        'videoOutputPath': 'GPU texture (media_kit_video)',
        'hardwareDecodeMode': 'auto-safe',
        'softwareDecodeFallbackEnabled': true,
        'samplingIntervalMs': 2000,
        'privacy': 'URL credentials, path, query values and header values are omitted',
      });
      _diagnosticFlushTimer = Timer.periodic(
        const Duration(seconds: 5),
        (_) => unawaited(_flushDiagnosticLog()),
      );
      debugPrint('AuraTV Windows playback diagnostics: ${file.path}');
    } catch (error, stack) {
      // Diagnostics must never prevent playback from starting.
      debugPrint('Could not initialize Windows playback diagnostics: $error\n$stack');
    }
  }

  void _writeDiagnostic(String event, [Map<String, dynamic> fields = const {}]) {
    final sink = _diagnosticSink;
    if (sink == null) return;
    try {
      sink.writeln(jsonEncode({
        'timestampUtc': DateTime.now().toUtc().toIso8601String(),
        'event': event,
        ...fields,
      }));
    } catch (error) {
      debugPrint('Could not write Windows playback diagnostics: $error');
    }
  }

  Future<void> _flushDiagnosticLog() async {
    try {
      await _diagnosticSink?.flush();
    } catch (error) {
      debugPrint('Could not flush Windows playback diagnostics: $error');
    }
  }

  String _redactDiagnosticText(String value) =>
      value.replaceAll(RegExp(r'https?://[^\s]+', caseSensitive: false), '<URL redacted>');

  Map<String, dynamic> _safeSourceDescription(String rawUrl) {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return {'urlAvailable': false};
    final segments = uri.pathSegments.where((segment) => segment.isNotEmpty).toList();
    final lastSegment = segments.isEmpty ? '' : segments.last;
    final dot = lastSegment.lastIndexOf('.');
    return {
      'scheme': uri.scheme,
      'host': uri.host,
      'port': uri.hasPort ? uri.port : null,
      'pathSegmentCount': segments.length,
      'fileExtension': dot >= 0 ? lastSegment.substring(dot).toLowerCase() : null,
      'queryParameterNames': uri.queryParametersAll.keys.toList()..sort(),
    };
  }

  void _startDiagnosticSampling(IptvItem item) {
    _diagnosticItem = item;
    _diagnosticTimer?.cancel();
    _lastDiagnosticSampleAt = null;
    _lastDiagnosticPositionMs = null;
    _writeDiagnostic('media_open_requested', {
      'itemId': item.id,
      'title': item.title,
      'contentType': item.contentType.name,
      'group': item.groupTitle,
      'seriesTitle': item.seriesTitle,
      'seasonNumber': item.seasonNumber,
      'episodeNumber': item.episodeNumber,
      'episodeTitle': item.episodeTitle,
      'source': _safeSourceDescription(item.streamUrl),
      'hasCustomUserAgent': item.userAgent?.isNotEmpty == true,
      'hasReferrer': item.referrer?.isNotEmpty == true,
      'drmScheme': item.drm?.scheme,
      'settings': {
        'hardwareDecodingRequested': true,
        'hardwareVideoOutputRequested': true,
        'softwareDecodeFallbackEnabled': true,
        'audioPassthrough': _settings.audioPassthrough,
        'cacheSeconds': _isLiveItem && _settings.enableLiveTimeshift ? 1800 : (_isLiveItem ? 90 : 180),
        'demuxerMaxBytes': _isLiveItem && _settings.enableLiveTimeshift ? '128MiB' : (_isLiveItem ? '192MiB' : '256MiB'),
        'cachePause': !_isLiveItem,
        'videoSync': _videoSyncMode,
        'fullscreenPresentationMode': _fullscreenPresentationMode,
      },
    });
    _diagnosticTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(_samplePlaybackDiagnostics()),
    );
    unawaited(_samplePlaybackDiagnostics());
  }

  Future<void> _samplePlaybackDiagnostics() async {
    if (_disposed || _diagnosticPollRunning || _diagnosticSink == null) return;
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    _diagnosticPollRunning = true;
    try {
      const propertyNames = <String>[
        'hwdec',
        'hwdec-current',
        'video-sync',
        'video-params',
        'audio-params',
        'estimated-vf-fps',
        'container-fps',
        'display-fps',
        'display-sync-active',
        'video-bitrate',
        'decoder-frame-drop-count',
        'vo-drop-frame-count',
        'frame-drop-count',
        'avsync',
        'mistimed-frame-count',
        'demuxer-cache-state',
        'cache-buffering-state',
        'cache-speed',
        'audio-device',
        'vo',
        'playback-time',
        'duration',
        'speed',
      ];
      final propertyResults = await Future.wait(propertyNames.map((name) async {
        try {
          final value = await platform.getProperty(name);
          return MapEntry(name, value.length > 6000 ? '${value.substring(0, 6000)}…[truncated]' : value);
        } catch (error) {
          return MapEntry(name, '<unavailable: ${error.runtimeType}>');
        }
      }));
      final properties = <String, String>{
        for (final entry in propertyResults)
          if (entry.value.isNotEmpty) entry.key: entry.value,
      };

      final now = DateTime.now();
      final nowPositionMs = _player.state.position.inMilliseconds;
      final previousAt = _lastDiagnosticSampleAt;
      final previousPositionMs = _lastDiagnosticPositionMs;
      final elapsedMs = previousAt == null ? null : now.difference(previousAt).inMilliseconds;
      final positionDeltaMs = previousPositionMs == null ? null : nowPositionMs - previousPositionMs;
      final playback = {
        'isPlaying': _player.state.playing,
        'isBuffering': _player.state.buffering,
        'positionMs': nowPositionMs,
        'durationMs': _player.state.duration.inMilliseconds,
        'elapsedSincePreviousSampleMs': elapsedMs,
        'positionDeltaSincePreviousSampleMs': positionDeltaMs,
        'positionProgressBehindWallClockMs': elapsedMs != null && positionDeltaMs != null && _player.state.playing
            ? elapsedMs - positionDeltaMs
            : null,
        'videoParams': {
          'width': _player.state.videoParams.w,
          'height': _player.state.videoParams.h,
          'colorMatrix': _player.state.videoParams.colormatrix,
          'raw': _player.state.videoParams.toString(),
        },
        'audioParams': {
          'channelCount': _player.state.audioParams.channelCount,
          'raw': _player.state.audioParams.toString(),
        },
        'activeVideoTrack': {
          'id': _player.state.track.video.id,
          'title': _player.state.track.video.title,
          'codec': _player.state.track.video.codec,
          'raw': _player.state.track.video.toString(),
        },
        'activeAudioTrack': {
          'id': _player.state.track.audio.id,
          'title': _player.state.track.audio.title,
          'codec': _player.state.track.audio.codec,
          'channels': _player.state.track.audio.channelscount,
          'raw': _player.state.track.audio.toString(),
        },
      };
      _writeDiagnostic('playback_sample', {
        'itemId': _diagnosticItem?.id,
        'playback': playback,
        'mpv': properties,
      });
      _lastDiagnosticSampleAt = now;
      _lastDiagnosticPositionMs = nowPositionMs;
    } catch (error, stack) {
      _writeDiagnostic('diagnostic_sample_error', {
        'error': _redactDiagnosticText(error.toString()),
        'stack': _redactDiagnosticText(stack.toString()),
      });
    } finally {
      _diagnosticPollRunning = false;
    }
  }

  Future<void> _safeSetMpvProperty(String key, String value) async {
    try {
      final platform = _player.platform;
      if (platform is NativePlayer) {
        await platform.setProperty(key, value);
      }
    } catch (error) {
      // Registra propriedades não aceitas sem interromper a reprodução.
      _writeDiagnostic('mpv_property_set_failed', {
        'property': key,
        'value': value,
        'error': error.toString(),
      });
    }
  }

  Future<void> setFullscreenPresentationMode(bool enabled) async {
    _fullscreenPresentationMode = enabled;
    final videoSync = enabled ? 'display-resample' : 'audio';
    _writeDiagnostic('fullscreen_presentation_mode', {
      'enabled': enabled,
      'videoSync': videoSync,
    });
    if (_initialized && !_disposed) {
      await _safeSetMpvProperty('video-sync', videoSync);
    }
  }

  String get _videoSyncMode =>
      _fullscreenPresentationMode ? 'display-resample' : 'audio';

  @override
  Future<void> applySettings(PlayerAudioVideoSettings settings) async {
    _settings = settings;
    _writeDiagnostic('settings_applied', {
      'preferHardwareDecoding': settings.preferHardwareDecoding,
      'audioPassthrough': settings.audioPassthrough,
      'bufferDurationMs': settings.bufferDurationMs,
      'enableLiveTimeshift': settings.enableLiveTimeshift,
      'fullscreenPresentationMode': _fullscreenPresentationMode,
      'videoSync': _videoSyncMode,
    });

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
    await _safeSetMpvProperty('demuxer-seekable-cache', 'yes');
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
    await _safeSetMpvProperty('demuxer-seekable-cache', 'yes');
    // Preserve the current window/fullscreen presentation policy when the media
    // item changes and its cache settings are reapplied.
    await _safeSetMpvProperty('video-sync', _videoSyncMode);
    await _safeSetMpvProperty('cache-pause', vod ? 'yes' : 'no');
    await _safeSetMpvProperty('cache-pause-initial', vod ? 'yes' : 'no');
    if (vod) await _safeSetMpvProperty('cache-pause-wait', '5');
    // Forçar seekability é necessário para alguns streams ao vivo com timeshift,
    // mas é evitado para canais lineares e VOD.
    await _safeSetMpvProperty('force-seekable', useLiveTimeshift ? 'yes' : 'no');
  }

  void _bindListeners() {
    _subs.add(_player.stream.playing.listen((v) {
      _isPlaying = v;
      if (v) _error = null;
      _writeDiagnostic('playing_changed', {'isPlaying': v});
      _emitState();
    }));
    _subs.add(_player.stream.buffering.listen((v) {
      _isBuffering = v;
      _writeDiagnostic('buffering_changed', {'isBuffering': v});
      _emitState();
    }));
    _subs.add(_player.stream.position.listen((v) {
      _position = v;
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
      if (err.trim().isNotEmpty) {
        _error = err;
        _isBuffering = false;
        _writeDiagnostic('player_error', {'message': _redactDiagnosticText(err)});
        _emitState();
      }
    }));
    _subs.add(_player.stream.tracks.listen((tracks) {
      final activeAudio = _player.state.track.audio;
      final activeSub = _player.state.track.subtitle;
      _writeDiagnostic('tracks_changed', {'trackSummary': tracks.toString()});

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

  void _pollTimeshift() {
    if (_disposed || !_initialized || !_isLiveItem ||
        !_settings.enableLiveTimeshift || _liveOpenTime == null) return;
    _timeshiftBufferSec = DateTime.now().difference(_liveOpenTime!).inSeconds.clamp(0, 3600);
    if (!_isPlaying) {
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
  Future<void> open(IptvItem item) async {
    if (_disposed) return;
    _error = null;
    _isBuffering = true;
    _activeVideoDecoder = 'Verificando…';
    _decoderFrameDrops = 0;
    _isLiveItem = item.contentType == MediaContentType.live;
    _liveOpenTime = _isLiveItem ? DateTime.now() : null;
    _timeshiftBufferSec = 0;
    _timeshiftBehindSec = 0;
    _emitState();

    final headers = <String, String>{
      'User-Agent': (item.userAgent != null && item.userAgent!.isNotEmpty)
          ? item.userAgent!
          : 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 AuraTV/1.0',
    };
    if (item.referrer != null && item.referrer!.isNotEmpty) {
      headers['Referer'] = item.referrer!;
    }

    try {
      await _configureCacheForCurrentItem();
      _startDiagnosticSampling(item);
      await _player.open(
        Media(item.streamUrl, httpHeaders: headers),
        play: true,
      );
      if (_disposed) {
        await _player.setVolume(0.0);
        await _player.stop();
        return;
      }
      await _player.setVolume(100.0);
    } catch (e) {
      _error = 'Falha ao abrir stream: $e';
      _isBuffering = false;
      _writeDiagnostic('open_failed', {'error': _redactDiagnosticText(e.toString())});
      _emitState();
    }
  }

  @override
  Future<void> play() async {
    _writeDiagnostic('user_action', {'action': 'play'});
    await _player.play();
  }

  @override
  Future<void> pause() async {
    _writeDiagnostic('user_action', {'action': 'pause'});
    await _player.pause();
  }

  @override
  Future<void> seek(Duration position) async {
    _writeDiagnostic('user_action', {'action': 'seek', 'positionMs': position.inMilliseconds});
    await _player.seek(position);
  }

  @override
  Future<void> seekRelative(Duration delta) async {
    if (!_initialized || _disposed) return;
    _writeDiagnostic('user_action', {'action': 'seek_relative', 'deltaMs': delta.inMilliseconds});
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
      if (!_isPlaying) await _player.play();
      _emitState();
    }
  }

  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume.clamp(0.0, 100.0));

  @override
  Future<void> setPlaybackSpeed(double speed) async {
    final clamped = speed.clamp(0.5, 2.0).toDouble();
    _writeDiagnostic('user_action', {'action': 'playback_speed', 'speed': clamped});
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
    _diagnosticTimer?.cancel();
    _diagnosticFlushTimer?.cancel();
    _writeDiagnostic('session_end', {
      'positionMs': _position.inMilliseconds,
      'durationMs': _duration.inMilliseconds,
      'isPlaying': _isPlaying,
      'isBuffering': _isBuffering,
      'error': _error == null ? null : _redactDiagnosticText(_error!),
    });
    await _flushDiagnosticLog();
    try {
      await _diagnosticSink?.close();
    } catch (_) {}
    _diagnosticSink = null;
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
