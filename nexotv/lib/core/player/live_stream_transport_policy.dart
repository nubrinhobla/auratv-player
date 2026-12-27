/// Network options for live transports that need special handling.
///
/// Direct live MPEG-TS providers may close an HTTP response before the end of an
/// otherwise endless stream. HLS playlists and VOD have different EOF/segment
/// semantics, so the streamed-HTTP reconnect option must stay scoped to direct
/// live TS URLs only.
class LiveStreamTransportPolicy {
  static const String directLiveTsAvOptions =
      'reconnect=1,reconnect_streamed=1,reconnect_delay_max=1';
  static const String defaultAvOptions =
      'reconnect=1,reconnect_streamed=0,reconnect_delay_max=7';

  static bool isDirectLiveMpegTs(String rawUrl, {required bool isLive}) {
    if (!isLive) return false;
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }

    final query = uri.queryParameters;
    // Respect an explicit HLS format declaration even if a provider's route is
    // otherwise ambiguous. Xtream/Stalker-style sources commonly use extension.
    final declaredFormat = (query['extension'] ??
            query['format'] ??
            query['output'] ??
            '')
        .toLowerCase();
    if (declaredFormat == 'm3u8' || declaredFormat == 'hls') return false;
    if (declaredFormat == 'ts' || declaredFormat == 'mpegts') return true;

    return uri.path.toLowerCase().endsWith('.ts');
  }

  static String avOptionsFor(String rawUrl, {required bool isLive}) =>
      isDirectLiveMpegTs(rawUrl, isLive: isLive)
          ? directLiveTsAvOptions
          : defaultAvOptions;
}
