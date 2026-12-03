import 'dart:convert';
import 'package:http/http.dart' as http;
import 'iptv_http_loader.dart';
import '../models/iptv_models.dart';

/// Cliente completo da API Xtream Codes (Live, Filmes VOD, Séries e XMLTV EPG).
class XtreamClient {
  final String baseUrl;
  final String username;
  final String password;
  final http.Client _http;

  XtreamClient({
    required String serverUrl,
    required this.username,
    required this.password,
    http.Client? httpClient,
  })  : baseUrl = serverUrl.endsWith('/')
            ? serverUrl.substring(0, serverUrl.length - 1)
            : serverUrl,
        _http = httpClient ?? http.Client();

  Uri _apiUri(String? action, [Map<String, String>? extra]) {
    final params = <String, String>{
      'username': username,
      'password': password,
      if (action != null) 'action': action,
      ...?extra,
    };
    return Uri.parse('$baseUrl/player_api.php').replace(queryParameters: params);
  }

  String get xmltvEpgUrl =>
      '$baseUrl/xmltv.php?username=${Uri.encodeComponent(username)}&password=${Uri.encodeComponent(password)}';

  Future<Map<String, dynamic>> authenticate() async {
    final res = await _http.get(_apiUri(null)).timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw Exception('Falha na autenticação Xtream (HTTP ${res.statusCode})');
    }
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<List<IptvItem>> fetchLiveStreams({String preferredExt = 'ts'}) async {
    final catsRes = await _http.get(_apiUri('get_live_categories'));
    final streamsRes = await _http.get(_apiUri('get_live_streams'));

    final catMap = <String, String>{};
    if (catsRes.statusCode == 200) {
      for (final c in (jsonDecode(catsRes.body) as List)) {
        catMap['${c['category_id']}'] = '${c['category_name']}';
      }
    }

    if (streamsRes.statusCode != 200) return [];
    final list = jsonDecode(streamsRes.body) as List;
    return list.map((raw) {
      final streamId = '${raw['stream_id']}';
      final name = '${raw['name'] ?? 'Canal'}';
      final catName = catMap['${raw['category_id']}'] ?? 'TV ao Vivo';
      return IptvItem(
        id: 'xt_live_$streamId',
        title: name,
        streamUrl: '$baseUrl/live/$username/$password/$streamId.$preferredExt',
        groupTitle: catName,
        contentType: MediaContentType.live,
        logoUrl: raw['stream_icon'] as String?,
        tvgId: raw['epg_channel_id'] as String?,
        catchupDays: int.tryParse('${raw['tv_archive_duration'] ?? ''}'),
      );
    }).toList();
  }

  Future<List<IptvItem>> fetchVodMovies() async {
    final catsRes = await _http.get(_apiUri('get_vod_categories'));
    final vodRes = await _http.get(_apiUri('get_vod_streams'));

    final catMap = <String, String>{};
    if (catsRes.statusCode == 200) {
      for (final c in (jsonDecode(catsRes.body) as List)) {
        catMap['${c['category_id']}'] = '${c['category_name']}';
      }
    }

    if (vodRes.statusCode != 200) return [];
    final list = jsonDecode(vodRes.body) as List;
    return list.map((raw) {
      final streamId = '${raw['stream_id']}';
      final ext = '${raw['container_extension'] ?? 'mkv'}';
      final name = '${raw['name'] ?? 'Filme'}';
      return IptvItem(
        id: 'xt_vod_$streamId',
        title: name,
        streamUrl: '$baseUrl/movie/$username/$password/$streamId.$ext',
        groupTitle: catMap['${raw['category_id']}'] ?? 'Filmes',
        contentType: MediaContentType.movie,
        logoUrl: raw['stream_icon'] as String?,
        backdropUrl: raw['stream_icon'] as String?,
      );
    }).toList();
  }


  Future<List<SeriesShow>> fetchSeries({String? profileId}) async {
    final catsRes = await _http.get(_apiUri('get_series_categories'));
    final seriesRes = await _http.get(_apiUri('get_series'));

    final catMap = <String, String>{};
    if (catsRes.statusCode == 200) {
      for (final c in (jsonDecode(catsRes.body) as List)) {
        catMap['${c['category_id']}'] = '${c['category_name']}';
      }
    }

    if (seriesRes.statusCode != 200) return [];
    final list = jsonDecode(seriesRes.body) as List;
    return list.map((raw) {
      final seriesId = '${raw['series_id']}';
      final name = '${raw['name'] ?? 'Série'}';
      final catName = catMap['${raw['category_id']}'] ?? 'Séries';
      return SeriesShow(
        id: 'xt_series_$seriesId',
        title: name,
        groupTitle: catName,
        posterUrl: raw['cover'] as String?,
        backdropUrl: (raw['backdrop_path'] is List && (raw['backdrop_path'] as List).isNotEmpty)
            ? '${(raw['backdrop_path'] as List).first}'
            : raw['cover'] as String?,
        synopsis: raw['plot'] as String?,
        year: raw['releaseDate']?.toString().split('-').first,
        xtreamSeriesId: seriesId,
        sourceProfileId: profileId,
      );
    }).toList();
  }

  Future<List<SeriesSeason>> fetchSeriesSeasons(String seriesId) async {
    final rawBody = await IptvHttpLoader.loadTextSource(
      _apiUri('get_series_info', {'series_id': seriesId}).toString(),
    );
    final decoded = jsonDecode(rawBody);
    if (decoded is! Map) return [];
    final episodesRaw = decoded['episodes'];

    final seasons = <SeriesSeason>[];

    List<SeriesEpisode> parseEpList(List list, int seasonNum) {
      final eps = <SeriesEpisode>[];
      for (int i = 0; i < list.length; i++) {
        final ep = list[i];
        if (ep is! Map) continue;
        final epId = '${ep['id'] ?? ''}';
        if (epId.isEmpty) continue;
        final ext = '${ep['container_extension'] ?? 'mp4'}';
        final epNum = int.tryParse('${ep['episode_num'] ?? ''}') ?? (i + 1);
        final info = ep['info'] is Map ? ep['info'] as Map : const {};
        eps.add(
          SeriesEpisode(
            id: 'xt_ep_$epId',
            seasonNumber: seasonNum,
            episodeNumber: epNum,
            title: '${ep['title'] ?? 'Episódio $epNum'}',
            streamUrl: '$baseUrl/series/$username/$password/$epId.$ext',
            synopsis: info['plot'] as String?,
            thumbnailUrl: info['movie_image'] as String?,
            durationLabel: info['duration'] as String?,
          ),
        );
      }
      eps.sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber));
      return eps;
    }

    if (episodesRaw is Map) {
      for (final entry in episodesRaw.entries) {
        final seasonNum = int.tryParse('${entry.key}') ?? (seasons.length + 1);
        if (entry.value is List) {
          final epList = parseEpList(entry.value as List, seasonNum);
          if (epList.isNotEmpty) {
            seasons.add(SeriesSeason(
              seasonNumber: seasonNum,
              title: 'Temporada $seasonNum',
              episodes: epList,
            ));
          }
        }
      }
    } else if (episodesRaw is List) {
      // Alguns painéis Xtream retornam `episodes` como Lista de Listas (ou lista direta)
      for (int idx = 0; idx < episodesRaw.length; idx++) {
        final entry = episodesRaw[idx];
        if (entry is List) {
          final epList = parseEpList(entry, idx + 1);
          if (epList.isNotEmpty) {
            seasons.add(SeriesSeason(
              seasonNumber: idx + 1,
              title: 'Temporada ${idx + 1}',
              episodes: epList,
            ));
          }
        }
      }
      if (seasons.isEmpty && episodesRaw.isNotEmpty && episodesRaw.first is Map) {
        final epList = parseEpList(episodesRaw, 1);
        if (epList.isNotEmpty) {
          seasons.add(SeriesSeason(
            seasonNumber: 1,
            title: 'Temporada 1',
            episodes: epList,
          ));
        }
      }
    }

    seasons.sort((a, b) => a.seasonNumber.compareTo(b.seasonNumber));
    return seasons;
  }
}
