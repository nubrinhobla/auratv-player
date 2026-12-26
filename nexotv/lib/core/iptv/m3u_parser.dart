import '../models/iptv_models.dart';

/// Parser universal de listas M3U/M3U8 compatível com todos os formatos IPTV:
/// - #EXTINF, #EXTGRP, #EXTVLCOPT, #KODIPROP (DRM), catchup/catchup-source
/// - Classificação rigorosa por prioridade:
///   1) Caminho explícito da URL (/live/, /movie/, /vod/, /series/)
///   2) Canais 24h / TV ao Vivo (nunca caem em Séries!)
///   3) Episódios de Séries (S01E02 / T01E02 / 1x02 / Temporada X)
///   4) Filmes VOD (.mp4/.mkv/.avi ou grupos de filmes)
class M3uParser {
  static final RegExp _attrRegex = RegExp(r'([a-zA-Z0-9_-]+)="([^"]*)"');

  static final RegExp _strictEpisodeRegex = RegExp(
    r'(\b[ST]\d{1,2}\s*[-_.]?\s*E\d{1,3}\b|\b\d{1,2}x\d{1,3}\b|\bTEMPORADA\s*\d{1,2}\s*[-–|]?\s*EP|\bEPIS[OÓ]DIO\s*\d{1,3}\b)',
    caseSensitive: false,
  );

  static final RegExp _looseEpRegex = RegExp(
    r'(\bEP\.?\s*\d{1,3}\b|\bE\d{2,3}\b)',
    caseSensitive: false,
  );

  static final RegExp _vodExtRegex = RegExp(
    r'\.(mp4|mkv|avi|mov|m4v|wmv|flv|webm)(\?.*)?$',
    caseSensitive: false,
  );

  static final RegExp _liveExtRegex = RegExp(
    r'\.(ts|m3u8|m3u)(\?.*)?$',
    caseSensitive: false,
  );

  static final RegExp _live24hRegex = RegExp(
    r'(\b24\s*h[sr]?s?\b|\b24/7\b|\b24\s*horas\b|\bcanais\b|\bcanal\b|\btv\s+ao\s+vivo\b|\babertos\b|\besportes\b|\bnot[ií]cias\b|\bppv\b|\bjogos\s+do\s+dia\b|\bpluto\b|\bsamsung\s*tv\b|\br[aá]dio\b)',
    caseSensitive: false,
  );

  static final RegExp _movieGroupRegex = RegExp(
    r'(\bfilmes?\b|\bmovies?\b|\bvod\b|\bcinema\b|\blan[çc]amentos?\b|\ba[çc][ãa]o\b|\bcom[eé]dia\b|\bdrama\b|\bterror\b|\bsuspense\b|\bfic[çc][ãa]o\b|\banima[çc][ãa]o\b|\binfantil\b|\bdocument[aá]rios?\b|\baventura\b|\bromance\b|\bguerra\b|\bfaroeste\b|\bnacionais\b|\badultos?\b|\b\+18\b|\boscar\b|\bmarvel\b|\bdc\b|\bher[oó]is\b)',
    caseSensitive: false,
  );

  static final RegExp _seriesGroupRegex = RegExp(
    r'(\bs[eé]ries?\b|\bnovelas?\b|\bdoramas?\b|\banimes?\b|\bnetflix\b|\bprime\s*video\b|\bamazon\b|\bdisney\b|\bapple\s*tv\b|\bhbo\b|\bmax\b|\bparamount\b|\bgloboplay\b|\bcrunchyroll\b|\bstar\+?\b)',
    caseSensitive: false,
  );

  static String? _cleanLogo(String? raw) {
    if (raw == null) return null;
    final t = raw.trim();
    if (t.isEmpty || t.toLowerCase() == 'null' || t.toLowerCase() == 'n/a') {
      return null;
    }
    if (!t.startsWith('http://') && !t.startsWith('https://')) {
      return null;
    }
    return t;
  }

  static List<IptvItem> parse(String content) {
    final lines = content.split(RegExp(r'\r?\n'));
    final items = <IptvItem>[];

    Map<String, String> attrs = {};
    String? title;
    String? extGrp;
    String? userAgent;
    String? referrer;
    String? drmScheme;
    String? drmLicense;
    int index = 0;

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      if (line.startsWith('#EXTINF:')) {
        attrs = {};
        extGrp = null;
        for (final match in _attrRegex.allMatches(line)) {
          attrs[match.group(1)!.toLowerCase()] = match.group(2)!;
        }
        final commaIdx = line.lastIndexOf(',');
        final rawTitle = commaIdx != -1 ? line.substring(commaIdx + 1).trim() : '';
        title = rawTitle.isNotEmpty
            ? rawTitle
            : (attrs['tvg-name']?.trim().isNotEmpty == true
                ? attrs['tvg-name']!.trim()
                : 'Canal ${index + 1}');
      } else if (line.startsWith('#EXTGRP:')) {
        final g = line.substring('#EXTGRP:'.length).trim();
        if (g.isNotEmpty) extGrp = g;
      } else if (line.startsWith('#EXTVLCOPT:')) {
        final opt = line.substring('#EXTVLCOPT:'.length);
        if (opt.startsWith('http-user-agent=')) {
          userAgent = opt.substring('http-user-agent='.length).trim();
        } else if (opt.startsWith('http-referrer=')) {
          referrer = opt.substring('http-referrer='.length).trim();
        }
      } else if (line.startsWith('#KODIPROP:')) {
        final prop = line.substring('#KODIPROP:'.length);
        if (prop.startsWith('inputstream.adaptive.license_type=')) {
          drmScheme = prop.split('=').last.trim();
        } else if (prop.startsWith('inputstream.adaptive.license_key=')) {
          drmLicense = prop.substring('inputstream.adaptive.license_key='.length).trim();
        }
      } else if (!line.startsWith('#')) {
        final itemTitle = title ?? 'Stream ${index + 1}';
        final rawGroup = (attrs['group-title']?.trim().isNotEmpty == true)
            ? attrs['group-title']!.trim()
            : (extGrp ?? 'Geral');
        final type = _inferContentType(line, itemTitle, rawGroup);
        final group = rawGroup == 'Geral'
            ? switch (type) {
                MediaContentType.live => 'TV ao Vivo',
                MediaContentType.movie => 'Filmes',
                MediaContentType.series => 'Séries',
              }
            : rawGroup;
        final badges = _inferBadges(itemTitle, group);
        final logo = _cleanLogo(attrs['tvg-logo'] ?? attrs['logo']);

        items.add(
          IptvItem(
            id: attrs['tvg-id']?.isNotEmpty == true
                ? '${attrs['tvg-id']}_$index'
                : 'm3u_$index',
            title: itemTitle,
            streamUrl: line,
            groupTitle: group,
            contentType: type,
            logoUrl: logo,
            backdropUrl: logo,
            tvgId: attrs['tvg-id'],
            userAgent: userAgent,
            referrer: referrer,
            drm: (drmScheme != null && drmLicense != null)
                ? DrmConfig(scheme: drmScheme, licenseUrl: drmLicense)
                : null,
            qualityBadges: badges,
            catchupDays: int.tryParse(attrs['catchup-days'] ?? attrs['timeshift'] ?? attrs['tvg-rec'] ?? ''),
            catchupType: attrs['catchup'] ?? attrs['catchup-type'],
            catchupSource: attrs['catchup-source'],
            addedTimestamp: index + 1,
          ),
        );

        index++;
        attrs = {};
        title = null;
        extGrp = null;
        userAgent = null;
        referrer = null;
        drmScheme = null;
        drmLicense = null;
      }
    }
    return items;
  }

  static MediaContentType _inferContentType(String url, String title, String group) {
    final lowerUrl = url.toLowerCase();
    final lowerGroup = group.toLowerCase();
    final lowerTitle = title.toLowerCase();

    // 1. Caminho explícito da URL (100% confiável em servidores Xtream / Stalker / VOD)
    if (lowerUrl.contains('/live/')) return MediaContentType.live;
    if (lowerUrl.contains('/series/')) return MediaContentType.series;
    if (lowerUrl.contains('/movie/') || lowerUrl.contains('/vod/')) {
      return MediaContentType.movie;
    }

    final hasVodExt = _vodExtRegex.hasMatch(lowerUrl);
    final hasLiveExt = _liveExtRegex.hasMatch(lowerUrl);

    // 2. Canais 24h / TV ao Vivo nunca devem ser classificados como Séries
    if (!hasVodExt &&
        (_live24hRegex.hasMatch(lowerGroup) || _live24hRegex.hasMatch(lowerTitle))) {
      return MediaContentType.live;
    }

    // 3. Padrão explícito de episódio (S01E02, T01E02, 1x02, Temporada X Ep Y)
    if (_strictEpisodeRegex.hasMatch(title)) {
      return MediaContentType.series;
    }
    if (hasVodExt && _looseEpRegex.hasMatch(title)) {
      return MediaContentType.series;
    }

    // 4. Se tem extensão de arquivo de vídeo (mp4/mkv/avi/mov) sem padrão de episódio -> Filme!
    //    (Exceto se o grupo for explicitamente só de séries/novelas/doramas sem "filme")
    if (hasVodExt) {
      if (_seriesGroupRegex.hasMatch(lowerGroup) &&
          !lowerGroup.contains('filme') &&
          !lowerGroup.contains('movie')) {
        return MediaContentType.series;
      }
      return MediaContentType.movie;
    }

    // 5. Sem extensão VOD: verifica se é claramente grupo de Filmes ou Séries (e não stream .ts/.m3u8 ao vivo)
    if (!hasLiveExt) {
      if (_movieGroupRegex.hasMatch(lowerGroup)) {
        return MediaContentType.movie;
      }
      if (_seriesGroupRegex.hasMatch(lowerGroup) &&
          !lowerGroup.contains('filme') &&
          !lowerGroup.contains('movie')) {
        return MediaContentType.series;
      }
    }

    return MediaContentType.live;
  }

  static List<String> _inferBadges(String title, String group) {
    final hay = '$title $group'.toUpperCase();
    final badges = <String>[];
    if (hay.contains('4K') || hay.contains('UHD') || hay.contains('2160')) {
      badges.add('4K');
    } else if (hay.contains('FHD') || hay.contains('1080')) {
      badges.add('FHD');
    } else if (hay.contains('HD') || hay.contains('720')) {
      badges.add('HD');
    }
    if (hay.contains('DOLBY VISION') || hay.contains('[DV]')) badges.add('Dolby Vision');
    if (hay.contains('HDR10+')) {
      badges.add('HDR10+');
    } else if (hay.contains('HDR')) {
      badges.add('HDR10');
    }
    if (hay.contains('ATMOS')) badges.add('Dolby Atmos');
    if (hay.contains('7.1')) {
      badges.add('7.1');
    } else if (hay.contains('5.1')) {
      badges.add('5.1');
    }
    if (hay.contains('LEG') || hay.contains('LEGENDADO') || hay.contains('[L]')) {
      badges.add('Legendado');
    } else if (hay.contains('DUB') || hay.contains('DUBLADO')) {
      badges.add('Dublado');
    }
    return badges;
  }
}
