import 'package:flutter_test/flutter_test.dart';
import 'package:nexotv_player/core/iptv/catchup_url_builder.dart';

void main() {
  test('gera a troca de extensão e os formatos de query para uma reprise Xtream', () {
    final fallbacks = CatchupUrlBuilder.xtreamReplayUrlFallbacks(
      'http://srv.example:8080/timeshift/user1/pass1/60/2026-12-26:20-00/12345.ts',
    );

    expect(fallbacks, isNotEmpty);
    // Mesmo caminho, outra extensão (.ts -> .m3u8).
    expect(
      fallbacks,
      contains('http://srv.example:8080/timeshift/user1/pass1/60/2026-12-26:20-00/12345.m3u8'),
    );
    final queries = fallbacks
        .where((url) => url.contains('player_api') == false && url.contains('?'))
        .toList();
    expect(
      queries.any((url) => url.startsWith('http://srv.example:8080/streaming/timeshift.php?')),
      isTrue,
    );
    expect(
      queries.any((url) => url.startsWith('http://srv.example:8080/playback.php?')),
      isTrue,
    );
    for (final url in queries) {
      expect(url, contains('username=user1'));
      expect(url, contains('password=pass1'));
      expect(url, contains('stream=12345'));
      expect(url, contains('duration=60'));
    }
  });

  test('mantém o prefixo do caminho e o id sem extensão', () {
    final fallbacks = CatchupUrlBuilder.xtreamReplayUrlFallbacks(
      'https://painel.example/panel/timeshift/u/p/30/2026-01-02:03-04/777.m3u8',
    );
    expect(
      fallbacks.any(
        (url) => url.startsWith('https://painel.example/panel/streaming/timeshift.php?'),
      ),
      isTrue,
    );
    expect(
      fallbacks.any((url) => url.contains('stream=777')),
      isTrue,
    );
    expect(
      fallbacks,
      contains('https://painel.example/panel/timeshift/u/p/30/2026-01-02:03-04/777.ts'),
    );
  });

  test('URL que não é de reprise Xtream não gera alternativas', () {
    expect(
      CatchupUrlBuilder.xtreamReplayUrlFallbacks('http://srv/live/u/p/1.ts'),
      isEmpty,
    );
    expect(CatchupUrlBuilder.xtreamReplayUrlFallbacks('nao-e-uma-url'), isEmpty);
  });
}
