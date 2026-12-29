import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import '../models/iptv_models.dart';
import 'aura_player_engine.dart';
import 'live_stream_transport_policy.dart';

/// Motor nativo Android TV 14 (API 34) usando AndroidX Media3 (ExoPlayer).
/// Entrega decodificação hardware 4K60 HEVC/AV1, Dolby Vision (Perfis 5/7/8),
/// HDR10/HDR10+/HLG, HDMI Audio Passthrough (Dolby Atmos E-AC-3 JOC, TrueHD,
/// AC-3, DTS, DTS-HD MA) e Match Content Frame Rate (Android 14 Surface.setFrameRate).
class AndroidTvMedia3Engine implements AuraPlayerEngine {
  static const MethodChannel _method = MethodChannel('auratv/media3');
  static const EventChannel _events = EventChannel('auratv/media3_events');

  final _stateCtrl = StreamController<PlaybackState>.broadcast();
  final _telemetryCtrl = StreamController<StreamTelemetry>.broadcast();
  final _audioTracksCtrl = StreamController<List<MediaTrackOption>>.broadcast();
  final _subTracksCtrl = StreamController<List<MediaTrackOption>>.broadcast();

  StreamSubscription? _eventSub;

  @override
  String get engineName => 'AndroidX Media3 (Android TV 14 Native)';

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
    _eventSub = _events.receiveBroadcastStream().listen(_onNativeEvent);
    await applySettings(settings);
  }

  void _onNativeEvent(dynamic raw) {
    if (raw is! Map) return;
    final event = Map<String, dynamic>.from(raw);
    final type = event['type'] as String?;

    if (type == 'state') {
      _stateCtrl.add(PlaybackState(
        isPlaying: event['isPlaying'] == true,
        isBuffering: event['isBuffering'] == true,
        position: Duration(milliseconds: (event['positionMs'] as num?)?.toInt() ?? 0),
        duration: Duration(milliseconds: (event['durationMs'] as num?)?.toInt() ?? 0),
        errorMessage: event['error'] as String?,
        isEnded: event['isEnded'] == true,
        timeshiftBufferSeconds:
            (event['timeshiftBufferSeconds'] as num?)?.toInt() ?? 0,
        timeshiftBehindSeconds:
            (event['timeshiftBehindSeconds'] as num?)?.toInt() ?? 0,
      ));
    } else if (type == 'telemetry') {
      _telemetryCtrl.add(StreamTelemetry(
        videoCodec: event['videoCodec'] as String? ?? 'HEVC',
        width: (event['width'] as num?)?.toInt() ?? 0,
        height: (event['height'] as num?)?.toInt() ?? 0,
        frameRate: (event['frameRate'] as num?)?.toDouble() ?? 0,
        dynamicRange: _parseDr(event['dynamicRange'] as String?),
        audioCodec: event['audioCodec'] as String? ?? 'AAC',
        audioChannels: (event['audioChannels'] as num?)?.toInt() ?? 2,
        spatialFormat: _parseSpatial(event['spatialFormat'] as String?),
        passthroughActive: event['passthroughActive'] == true,
        videoBitrateKbps: (event['videoBitrateKbps'] as num?)?.toInt() ?? 0,
      ));
    } else if (type == 'tracks') {
      final audioList = (event['audio'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .map((m) => MediaTrackOption(
                id: m['id'] as String,
                label: m['label'] as String,
                language: m['language'] as String?,
                codec: m['codec'] as String?,
                channels: (m['channels'] as num?)?.toInt(),
                selected: m['selected'] == true,
              ))
          .toList();
      final subList = (event['subtitles'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .map((m) => MediaTrackOption(
                id: m['id'] as String,
                label: m['label'] as String,
                language: m['language'] as String?,
                selected: m['selected'] == true,
              ))
          .toList();
      _audioTracksCtrl.add(audioList);
      _subTracksCtrl.add(subList);
    }
  }

  DynamicRangeType _parseDr(String? raw) => switch (raw) {
        'dolbyVision' => DynamicRangeType.dolbyVision,
        'hdr10Plus' => DynamicRangeType.hdr10Plus,
        'hdr10' => DynamicRangeType.hdr10,
        'hlg' => DynamicRangeType.hlg,
        _ => DynamicRangeType.sdr,
      };

  AudioSpatialFormat _parseSpatial(String? raw) => switch (raw) {
        'dolbyAtmos' => AudioSpatialFormat.dolbyAtmos,
        'dolbyTrueHd' => AudioSpatialFormat.dolbyTrueHd,
        'dtsHdMa' => AudioSpatialFormat.dtsHdMa,
        'dts' => AudioSpatialFormat.dts,
        'dolbyDigitalPlus' => AudioSpatialFormat.dolbyDigitalPlus,
        'surround71' => AudioSpatialFormat.surround71,
        'surround51' => AudioSpatialFormat.surround51,
        _ => AudioSpatialFormat.stereo,
      };

  @override
  Future<void> applySettings(PlayerAudioVideoSettings settings) async {
    await _method.invokeMethod('configure', {
      'audioPassthrough': settings.audioPassthrough,
      'matchContentFrameRate': settings.matchContentFrameRate,
      'enableDolbyVision': settings.enableDolbyVision,
      'bufferDurationMs': settings.bufferDurationMs,
      'enableLiveTimeshift': settings.enableLiveTimeshift,
    });
  }

  @override
  Future<void> open(IptvItem item) async {
    await _method.invokeMethod('open', {
      'url': item.streamUrl,
      'isLive': item.contentType == MediaContentType.live,
      'isDirectLiveMpegTs': LiveStreamTransportPolicy.isDirectLiveMpegTs(
        item.streamUrl,
        isLive: item.contentType == MediaContentType.live,
      ),
      'userAgent': item.userAgent,
      'referrer': item.referrer,
      'drmScheme': item.drm?.scheme,
      'drmLicenseUrl': item.drm?.licenseUrl,
    });
  }

  @override
  Future<void> play() => _method.invokeMethod('play');

  @override
  Future<void> pause() => _method.invokeMethod('pause');

  @override
  Future<void> seekRelative(Duration delta) async {
    await _method.invokeMethod('seekRelative', {'deltaMs': delta.inMilliseconds});
  }

  @override
  Future<void> jumpToLive() async {
    await _method.invokeMethod('jumpToLive');
  }

  @override
  Future<void> seek(Duration position) =>
      _method.invokeMethod('seek', {'positionMs': position.inMilliseconds});

  @override
  Future<void> seekPrecisely(Duration position) => _method.invokeMethod(
        'seekPrecise',
        {'positionMs': position.inMilliseconds},
      );

  @override
  Future<void> setVolume(double volume) => _method.invokeMethod('setVolume', {'volume': volume});

  @override
  Future<void> setPlaybackSpeed(double speed) => _method.invokeMethod('setPlaybackSpeed', {'speed': speed});

  @override
  Future<void> selectAudioTrack(String trackId) =>
      _method.invokeMethod('selectAudioTrack', {'trackId': trackId});

  @override
  Future<void> selectSubtitleTrack(String trackId) =>
      _method.invokeMethod('selectSubtitleTrack', {'trackId': trackId});

  @override
  Future<Map<String, dynamic>> queryHardwareCapabilities() async {
    final res = await _method.invokeMethod<Map>('getCapabilities');
    return Map<String, dynamic>.from(res ?? {});
  }

  @override
  Widget buildVideoSurface(BuildContext context) {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return const AndroidView(
        viewType: 'auratv/media3_surface',
        creationParamsCodec: StandardMessageCodec(),
      );
    }
    return const SizedBox.shrink();
  }

  @override
  Future<void> dispose() async {
    await _eventSub?.cancel();
    await _method.invokeMethod('release');
    await _stateCtrl.close();
    await _telemetryCtrl.close();
    await _audioTracksCtrl.close();
    await _subTracksCtrl.close();
  }
}
