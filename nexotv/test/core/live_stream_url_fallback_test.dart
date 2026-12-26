import 'package:flutter_test/flutter_test.dart';
import 'package:nexotv_player/core/player/live_stream_url_fallback.dart';

void main() {
  group('LiveStreamUrlFallback', () {
    test('converts an Xtream live TS URL to HLS and keeps query parameters', () {
      const source =
          'https://iptv.example/live/user/pass/44927.ts?token=sample';

      expect(
        LiveStreamUrlFallback.xtreamTsToHls(source),
        'https://iptv.example/live/user/pass/44927.m3u8?token=sample',
      );
    });

    test('keeps a base path before the Xtream live route', () {
      const source =
          'https://iptv.example:8443/panel/live/user/pass/44927.ts';

      expect(
        LiveStreamUrlFallback.xtreamTsToHls(source),
        'https://iptv.example:8443/panel/live/user/pass/44927.m3u8',
      );
    });

    test('does not rewrite non-Xtream or non-TS live URLs', () {
      expect(
        LiveStreamUrlFallback.xtreamTsToHls(
          'https://cdn.example/channel/44927.ts',
        ),
        isNull,
      );
      expect(
        LiveStreamUrlFallback.xtreamTsToHls(
          'https://iptv.example/live/user/pass/44927.m3u8',
        ),
        isNull,
      );
    });
  });
}
