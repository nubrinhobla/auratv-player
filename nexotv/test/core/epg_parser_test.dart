import 'package:flutter_test/flutter_test.dart';
import 'package:nexotv_player/core/iptv/epg_parser.dart';
import 'package:nexotv_player/core/models/iptv_models.dart';

void main() {
  group('XmltvEpgParser timezone handling', () {
    EpgProgram? parseStart(String raw) {
      final result = XmltvEpgParser.parse('''
        <tv>
          <programme channel="test" start="$raw" stop="20260101160000 +0000">
            <title>Programa</title>
          </programme>
        </tv>
      ''');
      final programs = result['test'];
      return programs == null || programs.isEmpty ? null : programs.first;
    }

    test('converts a negative XMLTV offset to the correct UTC instant', () {
      final program = parseStart('20260101120000 -0300');
      expect(program?.start.isAtSameMomentAs(DateTime.utc(2026, 1, 1, 15)), isTrue);
    });

    test('supports colon-separated positive offsets', () {
      final program = parseStart('20260101120000 +05:30');
      expect(program?.start.isAtSameMomentAs(DateTime.utc(2026, 1, 1, 6, 30)), isTrue);
    });

    test('keeps UTC timestamps unchanged', () {
      final program = parseStart('20260101120000 +0000');
      expect(program?.start.isAtSameMomentAs(DateTime.utc(2026, 1, 1, 12)), isTrue);
    });

    test('ignores invalid calendar dates rather than normalizing them', () {
      final program = parseStart('20260230120000 +0000');
      expect(program, isNull);
    });
  });
}
