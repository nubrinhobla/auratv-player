/// Decisions for calibrating and applying per-series intro end markers.
class SeriesPlaybackPolicy {
  static const Duration markerSetupWindow = Duration(minutes: 5);
  static const Duration minimumIntroMarker = Duration(seconds: 5);
  static const Duration minimumRemainingAfterMarker = Duration(seconds: 3);
  static const Duration hideSkipBeforeMarker = Duration(milliseconds: 300);

  /// Before a series has a saved marker, invite the viewer to tap at the exact
  /// end of its opening. This is safer than guessing a fixed number of seconds.
  static bool shouldOfferIntroCalibration({
    required bool isSeries,
    required Duration position,
    required Duration duration,
    required Duration? marker,
    required bool markerLoaded,
  }) {
    return isSeries &&
        markerLoaded &&
        marker == null &&
        position >= minimumIntroMarker &&
        position <= markerSetupWindow &&
        duration > position + minimumRemainingAfterMarker;
  }

  static bool isValidMarker({
    required Duration position,
    required Duration duration,
  }) {
    return position >= minimumIntroMarker &&
        position <= markerSetupWindow &&
        duration > position + minimumRemainingAfterMarker;
  }

  /// Show skip only when a known endpoint is ahead. The exact per-series marker
  /// is applied by the player; this method never invents a seek offset.
  static bool shouldShowSkipIntro({
    required bool isSeries,
    required Duration position,
    required Duration duration,
    required Duration? marker,
    required bool alreadySkipped,
  }) {
    if (!isSeries || alreadySkipped || marker == null) return false;
    return position >= minimumIntroMarker &&
        position < marker - hideSkipBeforeMarker &&
        duration > marker + minimumRemainingAfterMarker;
  }

  static Duration? introTarget({
    required Duration position,
    required Duration duration,
    required Duration? marker,
  }) {
    if (marker == null ||
        position >= marker ||
        duration <= marker + minimumRemainingAfterMarker) {
      return null;
    }
    return marker;
  }

  static bool shouldShowNextEpisode({
    required bool isSeries,
    required bool hasNextEpisode,
    required Duration position,
    required Duration duration,
  }) {
    if (!isSeries || !hasNextEpisode || duration <= Duration.zero) return false;
    final remaining = duration - position;
    return remaining <= const Duration(seconds: 30) &&
        remaining >= Duration.zero;
  }

  /// On engines that don't expose a dedicated end-of-media event, use the
  /// final position and stopped state as a conservative completion fallback.
  static bool reachedEpisodeEnd({
    required bool isSeries,
    required bool isPlaying,
    required bool isBuffering,
    required Duration position,
    required Duration duration,
  }) {
    if (!isSeries || isPlaying || isBuffering || duration <= Duration.zero) {
      return false;
    }
    return position >= duration - const Duration(milliseconds: 1200);
  }
}
