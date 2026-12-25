/// Playback decisions shared by the series player UI and its tests.
class SeriesPlaybackPolicy {
  static const Duration introButtonWindow = Duration(seconds: 110);
  static const Duration introSkipTarget = Duration(seconds: 90);

  /// IPTV catalogs rarely provide per-episode intro markers. Offer a short,
  /// user-triggered skip only near the beginning of a series episode; never
  /// seek automatically or show the control for movies/live TV.
  static bool shouldShowSkipIntro({
    required bool isSeries,
    required Duration position,
    required Duration duration,
    required bool alreadySkipped,
  }) {
    return isSeries &&
        !alreadySkipped &&
        position >= const Duration(seconds: 5) &&
        position < introSkipTarget &&
        position < introButtonWindow &&
        duration > introSkipTarget + const Duration(seconds: 3);
  }

  static Duration? skipIntroTarget({
    required Duration position,
    required Duration duration,
  }) {
    if (position >= introSkipTarget ||
        duration <= introSkipTarget + const Duration(seconds: 3)) {
      return null;
    }
    return introSkipTarget;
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
