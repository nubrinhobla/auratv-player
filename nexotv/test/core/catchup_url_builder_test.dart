import 'package:flutter_test/flutter_test.dart';
import 'package:nexotv_player/core/iptv/catchup_url_builder.dart';
import 'package:nexotv_player/core/models/iptv_models.dart';

void main() {
  group('CatchupUrlBuilder', () {
    final program = EpgProgram(
      channelId: 'ch1',
      title: 'Programa anterior',
      start: DateTime(2026, 12, 20, 0, 0),
      end: DateTime(2026, 12, 20, 1, 0),
    );

    test('Xtream archive URL keeps the EPG local wall-clock hour', () {
      const channel = IptvItem(
        id: 'xt_live_44927',
        title: 'Canal teste',
        streamUrl: 'https://iptv.example/live/user/pass/44927.ts?token=abc',
        groupTitle: 'Abertos',
        catchupDays: 7,
        catchupType: 'xc',
      );

      final url = CatchupUrlBuilder.buildReplayUrl(
        channel: channel,
        program: program,
      );
      final start = program.start.toLocal();
      final expectedStart =
          '${start.year.toString().padLeft(4, '0')}-'
          '${start.month.toString().padLeft(2, '0')}-'
          '${start.day.toString().padLeft(2, '0')}:'
          '${start.hour.toString().padLeft(2, '0')}-'
          '${start.minute.toString().padLeft(2, '0')}';

      expect(url, contains('/timeshift/user/pass/60/$expectedStart/44927.ts'));
      expect(url, contains('token=abc'));
    });

    test('builds UTC fallback for Xtream servers that require UTC wall time', () {
      const replayUrl =
          'http://duplex.example/timeshift/user/pass/45/2026-12-20:00-30/314584.ts?token=abc';
      final alternate = CatchupUrlBuilder.alternateXtreamReplayUrl(
        replayUrl,
        localTimeZoneOffset: const Duration(hours: -3),
      );

      expect(
        alternate,
        'http://duplex.example/timeshift/user/pass/45/2026-12-20:03-30/314584.ts?token=abc',
      );
    });

    test('does not produce UTC fallback for non-Xtream replay URLs', () {
      expect(
        CatchupUrlBuilder.alternateXtreamReplayUrl(
          'https://cdn.example/archive/1712345678.ts',
        ),
        isNull,
      );
    });

    test('builds start-over replay item for the currently airing program', () {
      final now = DateTime(2026, 12, 20, 0, 45);
      final airingProgram = EpgProgram(
        channelId: 'xt_live_314584',
        title: 'Faixa de combate',
        start: DateTime(2026, 12, 20, 0, 30),
        end: DateTime(2026, 12, 20, 1, 15),
      );
      const channel = IptvItem(
        id: 'xt_live_314584',
        title: 'Globo TV',
        streamUrl: 'http://provider.example/live/user/pass/314584.ts',
        groupTitle: 'Abertos',
        catchupDays: 1,
        catchupType: 'xc',
      );
      const profile = PlaylistProfile(
        id: 'profile-1',
        name: 'Teste',
        type: 'xtream',
        url: 'http://provider.example',
        username: 'user',
        password: 'pass',
      );

      expect(CatchupUrlBuilder.canReplay(channel, airingProgram, now), isTrue);
      final replay = CatchupUrlBuilder.buildReplayItem(
        channel: channel,
        program: airingProgram,
        profile: profile,
      );
      expect(replay, isNotNull);
      expect(replay!.contentType, MediaContentType.movie);
      expect(replay.streamUrl, contains('/timeshift/user/pass/45/'));
      expect(replay.streamUrl, contains('/314584.ts'));
    });

    test('supports M3U append templates with duration units', () {
      const channel = IptvItem(
        id: 'm3u_live_1',
        title: 'Canal template',
        streamUrl: 'https://iptv.example/live/1.ts?token=abc',
        groupTitle: 'Abertos',
        catchupDays: 5,
        catchupType: 'append',
        catchupSource: '&start={utc}&length={duration:60}',
      );

      final url = CatchupUrlBuilder.buildReplayUrl(
        channel: channel,
        program: program,
      );
      final durationMinutes = program.end.difference(program.start).inMinutes;

      expect(url, startsWith(channel.streamUrl));
      expect(url, contains('&start=${program.start.toUtc().millisecondsSinceEpoch ~/ 1000}'));
      expect(url, endsWith('&length=$durationMinutes'));
    });

    test('catchup eligibility uses channel retention and replay mode', () {
      const channel = IptvItem(
        id: 'ch1',
        title: 'Canal teste',
        streamUrl: 'https://iptv.example/live/1.ts',
        groupTitle: 'Abertos',
        catchupDays: 4,
        catchupType: 'xc',
      );
      expect(
        CatchupUrlBuilder.canReplay(channel, program, DateTime(2026, 12, 20, 2)),
        isTrue,
      );
      expect(
        CatchupUrlBuilder.canReplay(channel, program, DateTime(2026, 12, 26, 2)),
        isFalse,
      );
      expect(CatchupUrlBuilder.retentionDays(channel), 4);
      const zeroDaysChannel = IptvItem(
        id: 'ch0',
        title: 'Canal com retenção omitida',
        streamUrl: 'https://iptv.example/live/1.ts',
        groupTitle: 'Abertos',
        catchupDays: 0,
        catchupType: 'xc',
      );
      expect(CatchupUrlBuilder.retentionDays(zeroDaysChannel), 1);
    });
  });
}
