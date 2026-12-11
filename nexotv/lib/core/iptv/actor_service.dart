import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/iptv_models.dart';

class ActorProfileInfo {
  final String name;
  final String? photoUrl;
  final String? bio;
  final Set<String> knownTitlesNormalized;

  const ActorProfileInfo({
    required this.name,
    this.photoUrl,
    this.bio,
    this.knownTitlesNormalized = const {},
  });
}

/// Serviço gratuito (sem API key) para buscar fotos reais de atores e filmografia
/// via Wikipedia/Wikimedia (PT e EN) e cruzar com todos os filmes/séries da lista IPTV.
class ActorService {
  static final Map<String, String?> _photoCache = {};
  static final Map<String, ActorProfileInfo> _profileCache = {};

  static String normalizeTitle(String raw) {
    var s = raw.toLowerCase();
    s = s.replaceAll(RegExp(r'\[[^\]]*\]|\([^\)]*\)'), ' ');
    s = s.replaceAll(
      RegExp(r'\b(4k|uhd|fhd|hd|sd|dublado|legendado|dual|audio|nacional|cam|ts|h265|hevc|hdr|lancamento|lançamento)\b'),
      ' ',
    );
    s = s
        .replaceAll('á', 'a')
        .replaceAll('à', 'a')
        .replaceAll('â', 'a')
        .replaceAll('ã', 'a')
        .replaceAll('é', 'e')
        .replaceAll('ê', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ô', 'o')
        .replaceAll('õ', 'o')
        .replaceAll('ú', 'u')
        .replaceAll('ç', 'c');
    s = s.replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
    return s;
  }

  static Future<String?> fetchActorPhoto(String actorName) async {
    final clean = actorName.trim();
    if (clean.isEmpty) return null;
    if (_photoCache.containsKey(clean)) return _photoCache[clean];

    for (final lang in const ['en', 'pt']) {
      try {
        final slug = Uri.encodeComponent(clean.replaceAll(' ', '_'));
        final uri = Uri.parse('https://$lang.wikipedia.org/api/rest_v1/page/summary/$slug');
        final res = await http.get(
          uri,
          headers: const {'User-Agent': 'Nexo TV/1.3 (IPTV Player)'},
        ).timeout(const Duration(seconds: 5));
        if (res.statusCode == 200) {
          final map = jsonDecode(res.body);
          if (map is Map) {
            final thumb = map['thumbnail'];
            if (thumb is Map && thumb['source'] is String) {
              final url = thumb['source'] as String;
              _photoCache[clean] = url;
              return url;
            }
          }
        }
      } catch (_) {}
    }

    _photoCache[clean] = null;
    return null;
  }

  static Future<ActorProfileInfo> fetchActorProfile(String actorName) async {
    final clean = actorName.trim();
    if (_profileCache.containsKey(clean)) return _profileCache[clean]!;

    String? photoUrl = await fetchActorPhoto(clean);
    String? bio;
    final titles = <String>{};

    for (final lang in const ['pt', 'en']) {
      try {
        final slug = Uri.encodeComponent(clean.replaceAll(' ', '_'));
        final sumUri = Uri.parse('https://$lang.wikipedia.org/api/rest_v1/page/summary/$slug');
        final sumRes = await http.get(
          sumUri,
          headers: const {'User-Agent': 'Nexo TV/1.3 (IPTV Player)'},
        ).timeout(const Duration(seconds: 5));
        if (sumRes.statusCode == 200) {
          final map = jsonDecode(sumRes.body);
          if (map is Map) {
            bio ??= map['extract'] as String?;
            final thumb = map['thumbnail'];
            if (photoUrl == null && thumb is Map && thumb['source'] is String) {
              photoUrl = thumb['source'] as String;
            }
          }
        }

        // Busca links da página do ator (filmes e séries na filmografia)
        final linksUri = Uri.parse(
          'https://$lang.wikipedia.org/w/api.php?action=query&titles=$slug&prop=links&pllimit=500&format=json',
        );
        final linksRes = await http.get(
          linksUri,
          headers: const {'User-Agent': 'Nexo TV/1.3 (IPTV Player)'},
        ).timeout(const Duration(seconds: 6));
        if (linksRes.statusCode == 200) {
          final decoded = jsonDecode(linksRes.body);
          if (decoded is Map && decoded['query'] is Map) {
            final pages = (decoded['query'] as Map)['pages'];
            if (pages is Map) {
              for (final p in pages.values) {
                if (p is Map && p['links'] is List) {
                  for (final link in p['links'] as List) {
                    if (link is Map && link['title'] is String) {
                      final norm = normalizeTitle(link['title'] as String);
                      if (norm.length >= 3) {
                        titles.add(norm);
                      }
                    }
                  }
                }
              }
            }
          }
        }
      } catch (_) {}
    }

    final info = ActorProfileInfo(
      name: clean,
      photoUrl: photoUrl,
      bio: bio,
      knownTitlesNormalized: titles,
    );
    _profileCache[clean] = info;
    return info;
  }

  /// Cruza o ator com TODOS os filmes e séries da lista IPTV do usuário:
  /// 1) Match direto em `castNames` ou `synopsis` já carregados
  /// 2) Match exato de título normalizado contra a filmografia pública do ator
  static ({List<IptvItem> movies, List<SeriesShow> series}) matchInCatalog({
    required String actorName,
    required Set<String> knownTitlesNormalized,
    required List<IptvItem> allItems,
    required List<SeriesShow> allSeries,
  }) {
    final lowerActor = actorName.trim().toLowerCase();
    final matchedMovies = <IptvItem>[];
    final seenMovieNorm = <String>{};

    for (final m in allItems) {
      if (m.contentType != MediaContentType.movie) continue;
      final inCast = m.castNames.any((c) => c.toLowerCase() == lowerActor) ||
          (m.synopsis?.toLowerCase().contains(lowerActor) ?? false);
      final norm = normalizeTitle(m.title);
      final inFilmography = norm.length >= 3 && knownTitlesNormalized.contains(norm);
      if (inCast || inFilmography) {
        if (seenMovieNorm.add('${m.id}|$norm')) {
          matchedMovies.add(m);
        }
      }
    }

    final matchedSeries = <SeriesShow>[];
    for (final s in allSeries) {
      final inCast = s.castNames.any((c) => c.toLowerCase() == lowerActor) ||
          (s.synopsis?.toLowerCase().contains(lowerActor) ?? false);
      final norm = normalizeTitle(s.title);
      final inFilmography = norm.length >= 3 && knownTitlesNormalized.contains(norm);
      if (inCast || inFilmography) {
        matchedSeries.add(s);
      }
    }

    return (movies: matchedMovies, series: matchedSeries);
  }
}
