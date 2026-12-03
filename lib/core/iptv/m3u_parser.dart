import '../models/iptv_models.dart';

/// Parser completo de listas M3U/M3U8 compatível com #EXTINF, #EXTVLCOPT,
/// #KODIPROP (DRM), catchup/catchup-source e classificação precisa de Canais, Filmes e Séries.
class M3uParser {
  static final RegExp _attrRegex = RegExp(r'([a-zA-Z0-9_-]+)="([^"]*)"');
  static final RegExp _episodeInTitleRegex = RegExp(
    r'(\b[ST]\d{1,2}\s*E\d{1,3}\b|\b\d{1,2}x\d{1,3}\b|\bEP\.?\s*\d{1,3}\b|\bTEMPORADA\s*\d{1,2}\b)',
    caseSensitive: false,
  );

  static List<IptvItem> parse(String content) {
    final lines = content.split(RegExp(r'\r?\n'));
    final items = <IptvItem>[];

    Map<String, String> attrs = {};
    String? title;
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
        for (final match in _attrRegex.allMatches(line)) {
          attrs[match.group(1)!.toLowerCase()] = match.group(2)!;
        }
        final commaIdx = line.lastIndexOf(',');
        title = commaIdx != -1 ? line.substring(commaIdx + 1).trim() : 'Canal ${index + 1}';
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
        final group = attrs['group-title']?.isNotEmpty == true
            ? attrs['group-title']!
            : 'TV ao Vivo';
        final type = _inferContentType(line, itemTitle, group);
        final badges = _inferBadges(itemTitle, group);

        items.add(
          IptvItem(
            id: attrs['tvg-id']?.isNotEmpty == true
                ? '${attrs['tvg-id']}_$index'
                : 'm3u_$index',
            title: itemTitle,
            streamUrl: line,
            groupTitle: group,
            contentType: type,
            logoUrl: attrs['tvg-logo'],
            tvgId: attrs['tvg-id'],
            userAgent: userAgent,
            referrer: referrer,
            drm: (drmScheme != null && drmLicense != null)
                ? DrmConfig(scheme: drmScheme, licenseUrl: drmLicense)
                : null,
            qualityBadges: badges,
            catchupDays: int.tryParse(attrs['catchup-days'] ?? ''),
            catchupType: attrs['catchup'],
            catchupSource: attrs['catchup-source'],
          ),
        );

        index++;
        attrs = {};
        title = null;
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

    if (lowerUrl.contains('/series/') ||
        _episodeInTitleRegex.hasMatch(title) ||
        lowerGroup.contains('série') ||
        lowerGroup.contains('serie') ||
        lowerGroup.contains('novela') ||
        lowerGroup.contains('anime') ||
        lowerGroup.contains('dorama')) {
      return MediaContentType.series;
    }

    if (lowerUrl.contains('/movie/') ||
        lowerUrl.endsWith('.mkv') ||
        lowerUrl.endsWith('.mp4') ||
        lowerUrl.endsWith('.avi') ||
        lowerGroup.contains('filme') ||
        lowerGroup.contains('vod') ||
        lowerGroup.contains('movie') ||
        lowerGroup.contains('lançamento') ||
        lowerGroup.contains('lancamento') ||
        lowerGroup.contains('cinema')) {
      return MediaContentType.movie;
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
