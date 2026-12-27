import 'package:flutter_test/flutter_test.dart';
import 'package:nexotv_player/core/player/live_stream_transport_policy.dart';

void main() {
  group('LiveStreamTransportPolicy', () {
    test('detects Xtream direct TS routes', () {
      expect(
        LiveStreamTransportPolicy.isDirectLiveMpegTs(
          'https://provider.invalid/live/private/private/123.ts',
          isLive: true,
        ),
        isTrue,
      );
    });

    test('detects Stalker-style extension=ts routes', () {
      expect(
        LiveStreamTransportPolicy.isDirectLiveMpegTs(
          'http://provider.invalid/live/play/opaque?extension=ts',
          isLive: true,
        ),
        isTrue,
      );
    });

    test('keeps explicit HLS URLs out of streamed-TS reconnect mode', () {
      expect(
        LiveStreamTransportPolicy.isDirectLiveMpegTs(
          'https://provider.invalid/live/private/123.ts?extension=m3u8',
          isLive: true,
        ),
        isFalse,
      );
      expect(
        LiveStreamTransportPolicy.isDirectLiveMpegTs(
          'https://provider.invalid/live/channel.m3u8',
          isLive: true,
        ),
        isFalse,
      );
    });

    test('does not apply direct-live reconnect to VOD or unknown formats', () {
      expect(
        LiveStreamTransportPolicy.isDirectLiveMpegTs(
          'https://provider.invalid/movie/123.ts',
          isLive: false,
        ),
        isFalse,
      );
      expect(
        LiveStreamTransportPolicy.isDirectLiveMpegTs(
          'https://provider.invalid/live/opaque',
          isLive: true,
        ),
        isFalse,
      );
    });

    test('uses streamed HTTP reconnect only for direct live TS', () {
      expect(
        LiveStreamTransportPolicy.avOptionsFor(
          'https://provider.invalid/live/123.ts',
          isLive: true,
        ),
        LiveStreamTransportPolicy.directLiveTsAvOptions,
      );
      expect(
        LiveStreamTransportPolicy.avOptionsFor(
          'https://provider.invalid/live/playlist.m3u8',
          isLive: true,
        ),
        LiveStreamTransportPolicy.defaultAvOptions,
      );
    });
  });
}
