import 'dart:async';
import 'dart:io';
import 'package:flutter/widgets.dart';
import '../models/iptv_models.dart';
import 'windows_mpv_engine.dart';
import 'android_tv_media3_engine.dart';

class PlaybackState {
  final bool isPlaying;
  final bool isBuffering;
  final Duration position;
  final Duration duration;
  final String? errorMessage;
  final bool isEnded;
  final int timeshiftBufferSeconds;
  final int timeshiftBehindSeconds;

  const PlaybackState({
    this.isPlaying = false,
    this.isBuffering = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.errorMessage,
    this.isEnded = false,
    this.timeshiftBufferSeconds = 0,
    this.timeshiftBehindSeconds = 0,
  });
}

abstract class AuraPlayerEngine {
  Stream<PlaybackState> get stateStream;
  Stream<StreamTelemetry> get telemetryStream;
  Stream<List<MediaTrackOption>> get audioTracksStream;
  Stream<List<MediaTrackOption>> get subtitleTracksStream;

  String get engineName;

  Future<void> initialize(PlayerAudioVideoSettings settings);
  Future<void> open(IptvItem item);
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> seekPrecisely(Duration position);
  Future<void> seekRelative(Duration delta);
  Future<void> jumpToLive();
  Future<void> setVolume(double volume);
  Future<void> setPlaybackSpeed(double speed);
  Future<void> selectAudioTrack(String trackId);
  Future<void> selectSubtitleTrack(String trackId);
  Future<void> applySettings(PlayerAudioVideoSettings settings);
  Future<Map<String, dynamic>> queryHardwareCapabilities();
  Widget buildVideoSurface(BuildContext context);
  Future<void> dispose();

  /// Seleciona automaticamente o melhor motor nativo para a plataforma:
  /// - Windows: libmpv (media_kit) com gpu-next, D3D11/Vulkan HDR e WASAPI exclusive passthrough
  /// - Android TV 14: AndroidX Media3 (ExoPlayer) com Dolby Vision, HDR10+, HDMI Atmos/TrueHD/DTS e Match Frame Rate
  static AuraPlayerEngine createForCurrentPlatform(
    PlayerAudioVideoSettings settings,
  ) {
    if (Platform.isAndroid) {
      return AndroidTvMedia3Engine();
    }
    return WindowsMpvEngine();
  }
}
