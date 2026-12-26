import 'package:flutter_test/flutter_test.dart';
import 'package:nexotv_player/core/dvr/dvr_recording_service.dart';

void main() {
  group('selectDvrHlsVariant', () {
    test('uses the highest variant under the recording bandwidth cap', () {
      final variant = selectDvrHlsVariant([
        '#EXTM3U',
        '#EXT-X-STREAM-INF:BANDWIDTH=900000,RESOLUTION=640x360',
        'low/index.m3u8',
        '#EXT-X-STREAM-INF:BANDWIDTH=3200000,RESOLUTION=1280x720',
        'medium/index.m3u8',
        '#EXT-X-STREAM-INF:BANDWIDTH=8500000,RESOLUTION=1920x1080',
        'high/index.m3u8',
      ]);

      expect(variant, 'medium/index.m3u8');
    });

    test('falls back to the lowest available variant when all exceed the cap', () {
      final variant = selectDvrHlsVariant([
        '#EXTM3U',
        '#EXT-X-STREAM-INF:BANDWIDTH=12000000',
        'high/index.m3u8',
        '#EXT-X-STREAM-INF:BANDWIDTH=6500000',
        'medium/index.m3u8',
      ]);

      expect(variant, 'medium/index.m3u8');
    });

    test('returns null for a media playlist with no variants', () {
      expect(
        selectDvrHlsVariant([
          '#EXTM3U',
          '#EXT-X-TARGETDURATION:6',
          'segment001.ts',
        ]),
        isNull,
      );
    });
  });
}
