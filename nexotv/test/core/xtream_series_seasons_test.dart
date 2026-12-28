import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexotv_player/core/iptv/xtream_client.dart';

XtreamClient _client(String body, {List<String>? urls}) => XtreamClient(
      serverUrl: 'http://painel.exemplo:8080',
      username: 'user1',
      password: 'pass1',
      textFetcher: (url) async {
        urls?.add(url);
        return body;
      },
    );

void main() {
  test('formato padrão: mapa de temporadas com listas de episódios', () async {
    final body = jsonEncode({
      'info': {'name': 'Série'},
      'episodes': {
        '1': [
          {
            'id': '101',
            'episode_num': 2,
            'title': 'Segundo',
            'container_extension': 'mkv',
            'info': {'plot': 'p2', 'duration': '00:45:00'},
          },
          {'id': '102', 'episode_num': 1, 'title': 'Primeiro', 'container_extension': 'mp4'},
        ],
        '2': [
          {'id': 201, 'episode_num': 1, 'title': 'T2E1'},
        ],
      },
    });
    final urls = <String>[];
    final seasons = await _client(body, urls: urls).fetchSeriesSeasons('77');

    expect(seasons.length, 2);
    expect(seasons[0].seasonNumber, 1);
    expect(seasons[0].episodes.map((e) => e.episodeNumber), [1, 2]);
    expect(
      seasons[0].episodes[0].streamUrl,
      'http://painel.exemplo:8080/series/user1/pass1/102.mp4',
    );
    expect(
      seasons[0].episodes[1].streamUrl,
      'http://painel.exemplo:8080/series/user1/pass1/101.mkv',
    );
    expect(seasons[0].episodes[1].synopsis, 'p2');
    expect(seasons[1].episodes.single.id, 'xt_ep_201');
    expect(urls.single, contains('action=get_series_info'));
    expect(urls.single, contains('series_id=77'));
  });

  test('lista plana com campo season: agrupa por temporada', () async {
    final body = jsonEncode({
      'episodes': [
        {'id': '1', 'season': 2, 'episode_num': 1, 'title': 'A'},
        {'id': '2', 'season': 1, 'episode_num': 1, 'title': 'B'},
        {'id': '3', 'season': 1, 'episode_num': 2, 'title': 'C'},
      ],
    });
    final seasons = await _client(body).fetchSeriesSeasons('5');

    expect(seasons.map((s) => s.seasonNumber), [1, 2]);
    expect(seasons[0].episodes.map((e) => e.title), ['B', 'C']);
    expect(seasons[1].episodes.single.title, 'A');
  });

  test('episódios dentro de "data", id alternativo e sem extensão', () async {
    final body = jsonEncode({
      'data': {
        '1': [
          {'episode_id': '9', 'title': 'X'},
        ],
      },
    });
    final seasons = await _client(body).fetchSeriesSeasons('5');

    expect(seasons.single.episodes.single.id, 'xt_ep_9');
    expect(
      seasons.single.episodes.single.streamUrl,
      'http://painel.exemplo:8080/series/user1/pass1/9.mp4',
    );
  });

  test('lista de listas: cada lista é uma temporada', () async {
    final body = jsonEncode({
      'episodes': [
        [
          {'id': '1', 'episode_num': 1},
        ],
        [
          {'id': '2', 'episode_num': 1},
          {'id': '3', 'episode_num': 2},
        ],
      ],
    });
    final seasons = await _client(body).fetchSeriesSeasons('5');

    expect(seasons.map((s) => s.episodes.length), [1, 2]);
  });

  test('resposta vazia ou sem episódios: nenhuma temporada', () async {
    expect(await _client(jsonEncode([])).fetchSeriesSeasons('5'), isEmpty);
    expect(await _client(jsonEncode({'user_info': {'status': 'Active'}})).fetchSeriesSeasons('5'), isEmpty);
    expect(await _client(jsonEncode({'episodes': {}})).fetchSeriesSeasons('5'), isEmpty);
  });
}
