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

  /// Busca o texto de uma URL. Em produção usa o carregador padrão (com
  /// User-Agent de player); nos testes pode ser trocado por uma função falsa.
  final Future<String> Function(String url) _fetchText;

  XtreamClient({
    required String serverUrl,
    required this.username,
    required this.password,
    http.Client? httpClient,
    Future<String> Function(String url)? textFetcher,
  })  : baseUrl = _normalizeBaseUrl(serverUrl),
        _http = httpClient ?? http.Client(),
        _fetchText = textFetcher ?? IptvHttpLoader.loadTextSource;

  /// Limpa a URL do servidor caso o usuário tenha colado `/get.php?...` ou
  /// `/player_api.php` junto com o endereço do painel.
  static String _normalizeBaseUrl(String raw) {
    final trimmed = raw.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return trimmed.endsWith('/')
          ? trimmed.substring(0, trimmed.length - 1)
          : trimmed;
    }
    final cleanSegments = [...uri.pathSegments];
    while (cleanSegments.isNotEmpty) {
      final last = cleanSegments.last.toLowerCase();
      if (last == 'player_api.php' ||
          last == 'get.php' ||
          last == 'xmltv.php' ||
          last.isEmpty) {
        cleanSegments.removeLast();
      } else {
        break;
      }
    }
    final origin = '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}';
    if (cleanSegments.isEmpty) return origin;
    return '$origin/${cleanSegments.join('/')}';
  }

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

  Future<List<IptvItem>> fetchVodMovies({String? profileId}) async {
    final catMap = <String, String>{};
    try {
      final catsRaw = await _fetchText(_apiUri('get_vod_categories').toString());
      final cats = jsonDecode(catsRaw);
      if (cats is List) {
        for (final c in cats) {
          if (c is Map) {
            catMap['${c['category_id'] ?? ''}'.trim()] = _safeStr(c['category_name']) ?? 'Filmes';
          }
        }
      }
    } catch (_) {}

    final vodRaw = await _fetchText(_apiUri('get_vod_streams').toString());
    final list = _extractMapList(jsonDecode(vodRaw));
    if (list.isEmpty) return [];

    final movies = <IptvItem>[];
    for (final raw in list) {
      final streamId = _firstNonEmpty([
        _safeStr(raw['stream_id']), _safeStr(raw['vod_id']), _safeStr(raw['id']),
      ]);
      if (streamId == null) continue;
      final extension = (_safeStr(raw['container_extension']) ?? 'mp4')
          .replaceFirst(RegExp(r'^\.+'), '').toLowerCase();
      final ext = RegExp(r'^[a-z0-9]{1,10}$').hasMatch(extension) ? extension : 'mp4';
      final name = _safeStr(raw['name']) ?? _safeStr(raw['title']) ?? 'Filme $streamId';
      final icon = _resolveImageUrl(raw, ['stream_icon', 'cover', 'cover_big', 'poster', 'movie_image']);
      // Encode each path component, not the complete URL. This keeps the
      // provider's container format and supports credentials with reserved characters.
      final base = Uri.parse(baseUrl);
      final streamUrl = base.replace(pathSegments: [
        ...base.pathSegments.where((segment) => segment.isNotEmpty),
        'movie', username, password, '$streamId.$ext',
      ]).toString();
      movies.add(IptvItem(
        id: 'xt_vod_$streamId',
        title: name,
        streamUrl: streamUrl,
        sourceProfileId: profileId,
        groupTitle: _resolveCategory(raw, catMap, 'Filmes'),
        contentType: MediaContentType.movie,
        logoUrl: icon,
        backdropUrl: icon,
        addedTimestamp: _parseTimestamp(raw['added'], streamId),
        rating: _parseRating(raw['rating'], raw['rating_5based']),
      ));
    }
    return movies;
  }

  Future<List<SeriesShow>> fetchSeries({String? profileId}) async {
    final catMap = <String, String>{};
    try {
      final catsRaw = await _fetchText(_apiUri('get_series_categories').toString());
      final cats = jsonDecode(catsRaw);
      if (cats is List) {
        for (final c in cats) {
          if (c is Map) {
            catMap['${c['category_id'] ?? ''}'.trim()] = _safeStr(c['category_name']) ?? 'Séries';
          }
        }
      }
    } catch (_) {}

    final seriesRaw = await _fetchText(_apiUri('get_series').toString());
    final list = _extractMapList(jsonDecode(seriesRaw));
    if (list.isEmpty) return [];

    final shows = <SeriesShow>[];
    for (final raw in list) {
      final seriesId = _firstNonEmpty([
        raw['series_id'],
        raw['id'],
        raw['vod_id'],
        raw['stream_id'],
      ]);
      if (seriesId == null) continue;
      final name = _safeStr(raw['name']) ?? _safeStr(raw['title']) ?? 'Série $seriesId';
      final catName = _resolveCategory(raw, catMap, 'Séries');
      final cover = _resolveImageUrl(raw, ['cover', 'stream_icon', 'poster', 'cover_big']);
      final backdrop = _resolveImageUrl(raw, ['backdrop_path', 'cover_big', 'cover']) ?? cover;
      final rel = _safeStr(raw['releaseDate'] ?? raw['release_date']);
      shows.add(
        SeriesShow(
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
        ),
      );
    }
    return shows;
  }

  Future<List<SeriesSeason>> fetchSeriesSeasons(String seriesId) async {
    final rawBody = await _fetchText(
      _apiUri('get_series_info', {'series_id': seriesId}).toString(),
    );
    final decoded = jsonDecode(rawBody);
    final episodesRaw = _extractEpisodesNode(decoded);
    if (episodesRaw == null) return [];

    final seasons = <SeriesSeason>[];

    List<SeriesEpisode> parseEpisodes(Iterable list, int seasonNum) {
      final eps = <SeriesEpisode>[];
      int index = 0;
      for (final raw in list) {
        index++;
        if (raw is! Map) continue;
        final epId = _firstNonEmpty([
          raw['id'],
          raw['episode_id'],
          raw['stream_id'],
          raw['vod_id'],
        ]);
        if (epId == null) continue;
        final ext = _safeStr(raw['container_extension']) ??
            _safeStr(raw['extension']) ??
            _safeStr(raw['ext']) ??
            'mp4';
        final epNum =
            int.tryParse('${raw['episode_num'] ?? raw['episode'] ?? raw['number'] ?? ''}') ??
                index;
        final info = raw['info'] is Map ? raw['info'] as Map : const {};
        eps.add(
          SeriesEpisode(
            id: 'xt_ep_$epId',
            seasonNumber: seasonNum,
            episodeNumber: epNum,
            title: _safeStr(raw['title']) ?? _safeStr(raw['name']) ?? 'Episódio $epNum',
            streamUrl: '$baseUrl/series/$username/$password/$epId.$ext',
            synopsis: _safeStr(info['plot']) ??
                _safeStr(info['overview']) ??
                _safeStr(info['description']) ??
                _safeStr(raw['plot']),
            thumbnailUrl: _safeStr(info['movie_image']) ??
                _safeStr(info['cover_big']) ??
                _safeStr(info['still_path']) ??
                _safeStr(raw['cover']),
            durationLabel: _safeDuration(info['duration'] ?? info['duration_secs']),
          ),
        );
      }
      eps.sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber));
      return eps;
    }

    void addSeason(int seasonNum, List<SeriesEpisode> eps) {
      if (eps.isEmpty) return;
      seasons.add(SeriesSeason(
        seasonNumber: seasonNum,
        title: 'Temporada $seasonNum',
        episodes: eps,
      ));
    }

    if (episodesRaw is Map) {
      // Formato padrão: {"1": [episódios], "2": [episódios]}
      int fallbackSeason = 1;
      for (final entry in episodesRaw.entries) {
        final seasonNum = int.tryParse('${entry.key}'.trim()) ?? fallbackSeason;
        final value = entry.value;
        if (value is List) {
          addSeason(seasonNum, parseEpisodes(value, seasonNum));
        } else if (value is Map) {
          if (value['episodes'] is List) {
            addSeason(seasonNum, parseEpisodes(value['episodes'] as List, seasonNum));
          } else if (_looksLikeEpisode(value)) {
            addSeason(seasonNum, parseEpisodes([value], seasonNum));
          } else {
            // Mapa "id do episódio -> episódio"
            addSeason(seasonNum, parseEpisodes(value.values, seasonNum));
          }
        }
        fallbackSeason++;
      }
    } else if (episodesRaw is List) {
      final isListOfLists =
          episodesRaw.isNotEmpty && episodesRaw.every((entry) => entry is List);
      if (isListOfLists) {
        // Lista de temporadas: [[episódios da 1], [episódios da 2], ...]
        for (int idx = 0; idx < episodesRaw.length; idx++) {
          addSeason(idx + 1, parseEpisodes(episodesRaw[idx] as List, idx + 1));
        }
      } else {
        // Lista plana de episódios: agrupa pelo campo "season" quando existir.
        final bySeason = <int, List<dynamic>>{};
        for (final raw in episodesRaw) {
          if (raw is! Map) continue;
          final season = int.tryParse(
                '${raw['season'] ?? raw['season_num'] ?? raw['season_number'] ?? ''}',
              ) ??
              1;
          bySeason.putIfAbsent(season, () => []).add(raw);
        }
        for (final entry in bySeason.entries) {
          addSeason(entry.key, parseEpisodes(entry.value, entry.key));
        }
      }
    }

    seasons.sort((a, b) => a.seasonNumber.compareTo(b.seasonNumber));
    return seasons;
  }

  /// Acha o nó de episódios na resposta, aceitando os formatos usados pelos
  /// painéis IPTV: {"episodes": ...}, {"data": ...}, a própria resposta sendo
  /// o mapa de temporadas, ou uma lista.
  static dynamic _extractEpisodesNode(dynamic decoded) {
    if (decoded is List) return decoded;
    if (decoded is! Map) return null;
    for (final key in const ['episodes', 'episode', 'data', 'seasons', 'season', 'results']) {
      final value = decoded[key];
      if (value is List || value is Map) return value;
    }
    final values = decoded.values;
    if (values.isNotEmpty && values.every((value) => value is List || value is Map)) {
      return decoded;
    }
    return null;
  }

  static bool _looksLikeEpisode(Map raw) =>
      raw.containsKey('id') || raw.containsKey('episode_id');

  static String? _firstNonEmpty(List<dynamic> values) {
    for (final value in values) {
      if (value == null) continue;
      final text = '$value'.trim();
      if (text.isEmpty || text.toLowerCase() == 'null') continue;
      return text;
    }
    return null;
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
