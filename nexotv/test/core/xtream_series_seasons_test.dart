import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexotv_player/core/iptv/xtream_client.dart';
import 'package:nexotv_player/core/models/iptv_models.dart';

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

  test('fetchSeries aceita campo id alternativo e limpa /get.php da URL base', () async {
    final requested = <String>[];
    final client = XtreamClient(
      serverUrl: 'http://painel.exemplo:8080/get.php?username=u&password=p',
      username: 'u',
      password: 'p',
      textFetcher: (url) async {
        requested.add(url);
        if (url.contains('action=get_series_categories')) {
          return jsonEncode([
            {'category_id': '10', 'category_name': 'Drama'}
          ]);
        }
        return jsonEncode([
          {'id': 4521, 'title': 'Série XUI', 'category_id': '10'},
          {'name': 'Sem ID inválido'},
        ]);
      },
    );

    expect(client.baseUrl, 'http://painel.exemplo:8080');
    final shows = await client.fetchSeries(profileId: 'xt_1');
    expect(shows.length, 1);
    expect(shows.single.xtreamSeriesId, '4521');
    expect(shows.single.title, 'Série XUI');
    expect(shows.single.groupTitle, 'Drama');
    expect(requested.last, startsWith('http://painel.exemplo:8080/player_api.php?'));
  });

  test('SeriesShow preserva temporadas e episódios ao salvar e ler do cache JSON', () {
    const original = SeriesShow(
      id: 'm3u_show_1',
      title: 'Minha Série M3U',
      groupTitle: 'Séries',
      seasons: [
        SeriesSeason(
          seasonNumber: 1,
          title: 'Temporada 1',
          episodes: [
            SeriesEpisode(
              id: 'ep_1',
              seasonNumber: 1,
              episodeNumber: 1,
              title: 'Piloto',
              streamUrl: 'http://srv/series/1.mp4',
            ),
          ],
        ),
      ],
    );

    final restored = SeriesShow.fromJson(
      jsonDecode(jsonEncode(original.toJson())) as Map<String, dynamic>,
    );
    expect(restored.seasons.length, 1);
    expect(restored.seasons.single.episodes.length, 1);
    expect(restored.seasons.single.episodes.single.title, 'Piloto');
    expect(restored.seasons.single.episodes.single.streamUrl, 'http://srv/series/1.mp4');
  });
}
