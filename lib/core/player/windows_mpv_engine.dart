import 'dart:async';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../models/iptv_models.dart';
import 'aura_player_engine.dart';

/// Motor de reprodução de alta fidelidade baseado em libmpv (FFmpeg + libplacebo).
/// Suporta 4K HEVC/AV1, HDR10/HDR10+/Dolby Vision (via gpu-next), e passthrough WASAPI
/// para 5.1, 7.1, Dolby Digital Plus (Atmos), TrueHD e DTS-HD MA no Windows.
class WindowsMpvEngine implements AuraPlayerEngine {
  late final Player _player;
  late final VideoController _videoController;

  final _stateCtrl = StreamController<PlaybackState>.broadcast();
  final _telemetryCtrl = StreamController<StreamTelemetry>.broadcast();
  final _audioTracksCtrl = StreamController<List<MediaTrackOption>>.broadcast();
  final _subTracksCtrl = StreamController<List<MediaTrackOption>>.broadcast();

  final List<StreamSubscription> _subs = [];
  PlayerAudioVideoSettings _settings = const PlayerAudioVideoSettings();

  bool _isPlaying = false;
  bool _isBuffering = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  String? _error;

  @override
  String get engineName => 'libmpv (gpu-next + WASAPI Passthrough)';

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
        bufferSize: 128 * 1024 * 1024, // 128 MiB para streams IPTV 4K HDR
      ),
    );
    _videoController = VideoController(
      _player,
      configuration: const VideoControllerConfiguration(
        enableHardwareAcceleration: true,
      ),
    );

    await applySettings(settings);
    _bindListeners();
  }

  Future<void> _setMpvProperty(String key, String value) async {
    final platform = _player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty(key, value);
    }
  }

  @override
  Future<void> applySettings(PlayerAudioVideoSettings settings) async {
    _settings = settings;

    // Video pipeline: 4K / HDR10 / Dolby Vision tone-mapping & passthrough
    await _setMpvProperty('vo', 'gpu-next');
    await _setMpvProperty('hwdec', settings.preferHardwareDecoding ? 'auto-safe' : 'no');
    await _setMpvProperty(
      'target-colorspace-hint',
      settings.enableHdrPassthrough ? 'yes' : 'no',
    );
    await _setMpvProperty('hdr-compute-peak', 'yes');
    await _setMpvProperty('tone-mapping', 'bt.2446a');

    // Audio pipeline: 5.1 / 7.1 / Dolby Atmos (E-AC-3 JOC) / TrueHD / DTS-HD passthrough
    if (settings.audioPassthrough) {
      await _setMpvProperty('audio-spdif', 'ac3,eac3,dts,dts-hd,truehd');
      await _setMpvProperty('audio-exclusive', 'yes');
      await _setMpvProperty('audio-channels', 'auto');
    } else {
      await _setMpvProperty('audio-spdif', '');
      await _setMpvProperty('audio-exclusive', 'no');
      await _setMpvProperty('audio-channels', 'auto-safe');
    }

    // Estabilidade para streams IPTV ao vivo (HLS/MPEG-TS/DASH/RTSP)
    await _setMpvProperty('cache', 'yes');
    await _setMpvProperty('demuxer-max-bytes', '150MiB');
    await _setMpvProperty('demuxer-max-back-bytes', '50MiB');
    await _setMpvProperty('reconnect', '1');
    await _setMpvProperty('reconnect-streamed', '1');
    await _setMpvProperty('reconnect-delay-max', '5');
  }

  void _bindListeners() {
    _subs.add(_player.stream.playing.listen((v) {
      _isPlaying = v;
      _emitState();
    }));
    _subs.add(_player.stream.buffering.listen((v) {
      _isBuffering = v;
      _emitState();
    }));
    _subs.add(_player.stream.position.listen((v) {
      _position = v;
      _emitState();
    }));
    _subs.add(_player.stream.duration.listen((v) {
      _duration = v;
      _emitState();
    }));
    _subs.add(_player.stream.error.listen((err) {
      _error = err;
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
                      ? 'Desativada'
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
    ));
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
    } else if (codecAudio.contains('eac3') && (channels >= 6)) {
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
    if (colormatrix.contains('dolby') || (activeVideo.codec ?? '').toLowerCase().contains('dvhe')) {
      dr = DynamicRangeType.dolbyVision;
    } else if (colormatrix.contains('bt.2020') || colormatrix.contains('pq')) {
      dr = DynamicRangeType.hdr10;
    }

    _telemetryCtrl.add(StreamTelemetry(
      videoCodec: (activeVideo.codec ?? 'HEVC').toUpperCase(),
      width: vp.w ?? 0,
      height: vp.h ?? 0,
      frameRate: 0,
      dynamicRange: dr,
      audioCodec: (activeAudio.codec ?? 'AAC').toUpperCase(),
      audioChannels: channels,
      spatialFormat: spatial,
      passthroughActive: _settings.audioPassthrough,
    ));
  }

  @override
  Future<void> open(IptvItem item) async {
    _error = null;
    final headers = <String, String>{};
    if (item.userAgent != null && item.userAgent!.isNotEmpty) {
      headers['User-Agent'] = item.userAgent!;
    }
    if (item.referrer != null && item.referrer!.isNotEmpty) {
      headers['Referer'] = item.referrer!;
    }
    await _player.open(Media(item.streamUrl, httpHeaders: headers));
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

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
      'dolbyVision': 'Tone-mapping / GPU-Next',
      'atmosPassthrough': 'WASAPI Exclusive (E-AC-3 JOC / TrueHD)',
      'dtsHdPassthrough': true,
      'refreshRateMatching': 'Gerenciado pelo Display Windows',
    };
  }

  @override
  Widget buildVideoSurface(BuildContext context) {
    return Video(
      controller: _videoController,
      controls: NoVideoControls,
      fill: Colors.black,
    );
  }

  @override
  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    await _player.dispose();
    await _stateCtrl.close();
    await _telemetryCtrl.close();
    await _audioTracksCtrl.close();
    await _subTracksCtrl.close();
  }
}
