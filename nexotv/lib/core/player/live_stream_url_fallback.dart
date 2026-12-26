/// Builds a same-channel HLS URL for Xtream live endpoints that currently use
/// MPEG-TS. The credentials/path are preserved and never logged by this helper.
class LiveStreamUrlFallback {
  static String? xtreamTsToHls(String rawUrl) {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }

    final segments = uri.pathSegments;
    if (segments.length < 4 ||
        segments[segments.length - 4].toLowerCase() != 'live') {
      return null;
    }

    final streamName = segments.last;
    if (!RegExp(r'^\d+\.ts$', caseSensitive: false).hasMatch(streamName)) {
      return null;
    }

    final hlsSegments = [...segments];
    hlsSegments[hlsSegments.length - 1] =
        streamName.replaceFirst(RegExp(r'\.ts$', caseSensitive: false), '.m3u8');
    return uri.replace(pathSegments: hlsSegments).toString();
  }
}
