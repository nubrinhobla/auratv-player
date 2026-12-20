import 'dart:convert';
import 'package:http/http.dart' as http;
import 'iptv_http_loader.dart';
import '../models/iptv_models.dart';

/// Cliente completo da API Xtream Codes (Live, Filmes VOD, Séries/Episódios e XMLTV EPG)
/// com parsing tolerante a tipos dinâmicos (int/String/List/Map) de painéis IPTV reais.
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

  static String? _safeStr(dynamic v) {
    if (v == null) return null;
    if (v is String) {
      final t = v.trim();
      if (t.isEmpty || t.toLowerCase() == 'null' || t.toLowerCase() == 'false' || t.toLowerCase() == 'n/a') {
        return null;
      }
      return t;
    }
    if (v is num) return v == 0 ? null : '$v';
    return null;
  }

  String? _resolveImageUrl(Map raw, List<String> keys) {
    for (final k in keys) {
      final val = raw[k];
      String? s;
      if (val is List && val.isNotEmpty) {
        s = _safeStr(val.first);
      } else {
        s = _safeStr(val);
      }
      if (s == null) continue;
      if (s.startsWith('//')) return 'https:$s';
      if (s.startsWith('/')) return '$baseUrl$s';
      if (s.startsWith('http://') || s.startsWith('https://')) return s;
    }
    return null;
  }

  static String _resolveCategory(Map raw, Map<String, String> catMap, String fallback) {
    final directId = '${raw['category_id'] ?? ''}'.trim();
    if (directId.isNotEmpty && catMap.containsKey(directId)) {
      return catMap[directId]!;
    }
    final catIds = raw['category_ids'];
    if (catIds is List) {
      for (final cid in catIds) {
        final k = '${cid ?? ''}'.trim();
        if (k.isNotEmpty && catMap.containsKey(k)) {
          return catMap[k]!;
        }
      }
    }
    final inlineName = _safeStr(raw['category_name']);
    if (inlineName != null) return inlineName;
    return fallback;
  }

  static List<Map> _extractMapList(dynamic decoded) {
    if (decoded is List) return decoded.whereType<Map>().toList();
    if (decoded is Map) return decoded.values.whereType<Map>().toList();
    return const [];
  }

  static double _parseRating(dynamic r1, dynamic r2) {
    for (final v in [r1, r2]) {
      if (v is num && v > 0) return v.toDouble();
      if (v is String) {
        final d = double.tryParse(v.trim().replaceAll(',', '.'));
        if (d != null && d > 0) return d;
      }
    }
    return 0.0;
  }

  static int _parseTimestamp(dynamic rawTs, String fallbackId) {
    if (rawTs is num) return rawTs.toInt();
    if (rawTs is String) {
      final parsed = int.tryParse(rawTs.trim());
      if (parsed != null && parsed > 0) return parsed;
    }
    return int.tryParse(fallbackId) ?? 0;
  }

  static List<String> parseCastList(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    return raw
        .split(RegExp(r'[,;|]'))
        .map((e) => e.trim())
        .where((e) => e.length >= 2)
        .toList();
  }

  static String? _safeDuration(dynamic v) {
    if (v == null) return null;
    if (v is String) {
      final t = v.trim();
      return t.isEmpty ? null : t;
    }
    if (v is num && v > 0) {
      final mins = (v > 300 ? v / 60 : v).round();
      return '$mins min';
    }
    return null;
  }

  Future<Map<String, dynamic>> authenticate() async {
    final raw = await IptvHttpLoader.loadTextSource(_apiUri(null).toString());
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw Exception('Resposta inválida do servidor Xtream.');
    }
    return Map<String, dynamic>.from(decoded);
  }

  Future<List<IptvItem>> fetchLiveStreams({
    String preferredExt = 'ts',
    String? profileId,
  }) async {
    final catMap = <String, String>{};
    final categoryOrder = <String, int>{};
    try {
      final catsRaw = await IptvHttpLoader.loadTextSource(_apiUri('get_live_categories').toString());
      final cats = jsonDecode(catsRaw);
      final categories = cats is List
          ? cats.whereType<Map>().toList()
          : cats is Map
              ? cats.values.whereType<Map>().toList()
              : const <Map>[];
      for (var index = 0; index < categories.length; index++) {
        final category = categories[index];
        final id = '${category['category_id'] ?? ''}'.trim();
        if (id.isEmpty) continue;
        catMap[id] = _safeStr(category['category_name']) ?? 'TV ao Vivo';
        categoryOrder.putIfAbsent(id, () => index);
      }
    } catch (_) {}

    final streamsRaw = await IptvHttpLoader.loadTextSource(_apiUri('get_live_streams').toString());
    final list = jsonDecode(streamsRaw);
    if (list is! List) return [];

    final indexedStreams = <({Map raw, int index})>[];
    for (var index = 0; index < list.length; index++) {
      final raw = list[index];
      if (raw is Map) indexedStreams.add((raw: raw, index: index));
    }
    if (categoryOrder.isNotEmpty) {
      int rank(Map raw) {
        final ids = <String>[
          '${raw['category_id'] ?? ''}'.trim(),
          if (raw['category_ids'] is List)
            ...(raw['category_ids'] as List).map((id) => '${id ?? ''}'.trim()),
        ].where((id) => id.isNotEmpty).toList();
        final ranks = ids.map((id) => categoryOrder[id]).whereType<int>().toList();
        return ranks.isEmpty ? 1 << 30 : ranks.reduce((a, b) => a < b ? a : b);
      }

      indexedStreams.sort((a, b) {
        final categoryCompare = rank(a.raw).compareTo(rank(b.raw));
        return categoryCompare != 0 ? categoryCompare : a.index.compareTo(b.index);
      });
    }

    return indexedStreams.map((entry) {
      final raw = entry.raw;
      final streamId = '${raw['stream_id'] ?? ''}';
      final name = _safeStr(raw['name']) ?? 'Canal $streamId';
      final catName = _resolveCategory(raw, catMap, 'TV ao Vivo');
      return IptvItem(
        id: 'xt_live_$streamId',
        title: name,
        streamUrl: '$baseUrl/live/$username/$password/$streamId.$preferredExt',
        groupTitle: catName,
        contentType: MediaContentType.live,
        sourceProfileId: profileId,
        logoUrl: _resolveImageUrl(raw, ['stream_icon', 'icon', 'logo']),
        tvgId: _safeStr(raw['epg_channel_id']),
        catchupDays: () {
          final dur = int.tryParse('${raw['tv_archive_duration'] ?? ''}');
          if (dur != null && dur > 0) return dur;
          final arch = '${raw['tv_archive'] ?? ''}'.trim();
          return (arch == '1' || arch.toLowerCase() == 'true') ? 3 : null;
        }(),
        catchupType: '${raw['tv_archive'] ?? ''}'.trim() == '1' ? 'xc' : null,
      );
    }).toList();
  }

  Future<List<IptvItem>> fetchVodMovies() async {
    final catMap = <String, String>{};
    try {
      final catsRaw = await IptvHttpLoader.loadTextSource(_apiUri('get_vod_categories').toString());
      final cats = jsonDecode(catsRaw);
      if (cats is List) {
        for (final c in cats) {
          if (c is Map) {
            catMap['${c['category_id'] ?? ''}'.trim()] = _safeStr(c['category_name']) ?? 'Filmes';
          }
        }
      }
    } catch (_) {}

    final vodRaw = await IptvHttpLoader.loadTextSource(_apiUri('get_vod_streams').toString());
    final list = _extractMapList(jsonDecode(vodRaw));
    if (list.isEmpty) return [];

    return list.map((raw) {
      final streamId = '${raw['stream_id'] ?? ''}'.trim();
      final ext = _safeStr(raw['container_extension']) ?? 'mp4';
      final name = _safeStr(raw['name']) ?? 'Filme $streamId';
      final icon = _resolveImageUrl(raw, ['stream_icon', 'cover', 'cover_big', 'poster', 'movie_image']);
      return IptvItem(
        id: 'xt_vod_$streamId',
        title: name,
        streamUrl: '$baseUrl/movie/$username/$password/$streamId.$ext',
        groupTitle: _resolveCategory(raw, catMap, 'Filmes'),
        contentType: MediaContentType.movie,
        logoUrl: icon,
        backdropUrl: icon,
        addedTimestamp: _parseTimestamp(raw['added'], streamId),
        rating: _parseRating(raw['rating'], raw['rating_5based']),
      );
    }).toList();
  }

  Future<List<SeriesShow>> fetchSeries({String? profileId}) async {
    final catMap = <String, String>{};
    try {
      final catsRaw = await IptvHttpLoader.loadTextSource(_apiUri('get_series_categories').toString());
      final cats = jsonDecode(catsRaw);
      if (cats is List) {
        for (final c in cats) {
          if (c is Map) {
            catMap['${c['category_id'] ?? ''}'.trim()] = _safeStr(c['category_name']) ?? 'Séries';
          }
        }
      }
    } catch (_) {}

    final seriesRaw = await IptvHttpLoader.loadTextSource(_apiUri('get_series').toString());
    final list = _extractMapList(jsonDecode(seriesRaw));
    if (list.isEmpty) return [];

    return list.map((raw) {
      final seriesId = '${raw['series_id'] ?? ''}'.trim();
      final name = _safeStr(raw['name']) ?? 'Série $seriesId';
      final catName = _resolveCategory(raw, catMap, 'Séries');
      final cover = _resolveImageUrl(raw, ['cover', 'stream_icon', 'poster', 'cover_big']);
      final backdrop = _resolveImageUrl(raw, ['backdrop_path', 'cover_big', 'cover']) ?? cover;
      final rel = _safeStr(raw['releaseDate'] ?? raw['release_date']);
      return SeriesShow(
        id: 'xt_series_$seriesId',
        title: name,
        groupTitle: catName,
        posterUrl: cover,
        backdropUrl: backdrop,
        synopsis: _safeStr(raw['plot']),
        year: rel != null ? rel.split('-').first : null,
        xtreamSeriesId: seriesId,
        sourceProfileId: profileId,
        addedTimestamp: _parseTimestamp(raw['last_modified'] ?? raw['added'], seriesId),
        castNames: parseCastList(_safeStr(raw['cast'])),
        director: _safeStr(raw['director']),
        rating: _parseRating(raw['rating'], raw['rating_5based']),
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
        final ext = _safeStr(ep['container_extension']) ?? 'mp4';
        final epNum = int.tryParse('${ep['episode_num'] ?? ''}') ?? (i + 1);
        final info = ep['info'] is Map ? ep['info'] as Map : const {};
        eps.add(
          SeriesEpisode(
            id: 'xt_ep_$epId',
            seasonNumber: seasonNum,
            episodeNumber: epNum,
            title: _safeStr(ep['title']) ?? 'Episódio $epNum',
            streamUrl: '$baseUrl/series/$username/$password/$epId.$ext',
            synopsis: _safeStr(info['plot']) ?? _safeStr(info['overview']) ?? _safeStr(info['description']) ?? _safeStr(ep['plot']),
            thumbnailUrl: _safeStr(info['movie_image']) ?? _safeStr(info['cover_big']) ?? _safeStr(info['still_path']) ?? _safeStr(ep['cover']),
            durationLabel: _safeDuration(info['duration'] ?? info['duration_secs']),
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

  Future<Map<String, String?>> fetchVodInfo(String vodId) async {
    final raw = await IptvHttpLoader.loadTextSource(
      _apiUri('get_vod_info', {'vod_id': vodId}).toString(),
    );
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return {};
    final info = decoded['info'];
    if (info is! Map) return {};

    String? backdrop;
    final bp = info['backdrop_path'];
    if (bp is List && bp.isNotEmpty) {
      backdrop = _safeStr(bp.first);
    } else if (bp is String) {
      backdrop = _safeStr(bp);
    }

    return {
      'synopsis': _safeStr(info['plot']) ?? _safeStr(info['description']),
      'genre': _safeStr(info['genre']),
      'releaseDate': _safeStr(info['releasedate']) ?? _safeStr(info['release_date']),
      'duration': _safeDuration(info['duration'] ?? info['duration_secs']),
      'rating': _safeStr(info['rating']),
      'director': _safeStr(info['director']),
      'cast': _safeStr(info['cast']) ?? _safeStr(info['actors']),
      'backdropUrl': backdrop ?? _safeStr(info['movie_image']) ?? _safeStr(info['cover_big']),
    };
  }
}
