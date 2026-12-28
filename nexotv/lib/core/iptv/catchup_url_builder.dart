import '../models/iptv_models.dart';

/// Construtor universal de URLs de Catch-Up / Programação Retroativa (Replay & Start-Over):
/// Suporta todos os protocolos padrão da indústria IPTV:
/// 1. Xtream Codes Timeshift (`/timeshift/user/pass/durationMin/YYYY-MM-DD:HH-mm/streamId.ext`)
///    — funciona tanto via perfil Xtream quanto extraindo credenciais direto da URL `/live/user/pass/id.ts`
/// 2. M3U `catchup="append"` / `catchup="default"` com `catchup-source` (`${start}`, `${end}`, `${duration}`, `{utc}`, `{Y}-{m}-{d}`)
/// 3. Flussonic / Shift (`index-{utc}-{duration}.m3u8` ou `?utc=...&lutc=...`)
class CatchupUrlBuilder {
  static bool hasCatchupSupport(IptvItem channel) {
    return (channel.catchupDays ?? 0) > 0 ||
        (channel.catchupSource != null && channel.catchupSource!.isNotEmpty) ||
        (channel.catchupType != null && channel.catchupType!.isNotEmpty);
  }

  static int retentionDays(IptvItem channel) {
    if (!hasCatchupSupport(channel)) return 0;
    return (channel.catchupDays ?? 3).clamp(1, 30).toInt();
  }

  static bool canReplay(IptvItem channel, EpgProgram program, DateTime now) {
    final days = retentionDays(channel);
    if (days == 0) return false;
    final oldestAllowed = now.subtract(Duration(days: days));
    return program.start.isAfter(oldestAllowed) && program.start.isBefore(now);
  }

  static String? buildReplayUrl({
    required IptvItem channel,
    required EpgProgram program,
    PlaylistProfile? profile,
  }) {
    final startLocal = program.start.toLocal();
    final startUtc = program.start.toUtc();
    final endUtc = program.end.toUtc();
    final startEpoch = startUtc.millisecondsSinceEpoch ~/ 1000;
    final endEpoch = endUtc.millisecondsSinceEpoch ~/ 1000;
    final durationSec = (endEpoch - startEpoch).clamp(60, 86400);
    final durationMin = (durationSec / 60).ceil();

    // Xtream's /timeshift path uses a wall-clock timestamp, not an epoch/UTC
    // timestamp. EPG entries are converted to device-local time by the XMLTV
    // parser; formatting them as UTC shifts Brazilian programs by three hours
    // (the failure seen as 00:00 becoming 03:00 in the request URL).
    final startFormatted =
        '${startLocal.year.toString().padLeft(4, '0')}-'
        '${startLocal.month.toString().padLeft(2, '0')}-'
        '${startLocal.day.toString().padLeft(2, '0')}:'
        '${startLocal.hour.toString().padLeft(2, '0')}-'
        '${startLocal.minute.toString().padLeft(2, '0')}';

    // 1. Xtream Codes Timeshift (via perfil Xtream)
    if (profile != null &&
        profile.type == 'xtream' &&
        profile.username != null &&
        profile.password != null &&
        channel.id.startsWith('xt_live_')) {
      final streamId = channel.id.replaceFirst('xt_live_', '');
      final base = profile.url.endsWith('/')
          ? profile.url.substring(0, profile.url.length - 1)
          : profile.url;
      return '$base/timeshift/${Uri.encodeComponent(profile.username!)}/${Uri.encodeComponent(profile.password!)}/$durationMin/$startFormatted/$streamId.ts';
    }

    // 2. M3U catchup-source template (default / append)
    final type = (channel.catchupType ?? '').toLowerCase();
    final source = channel.catchupSource;
    if (source != null && source.isNotEmpty) {
      final rendered = _renderTemplate(
        source,
        startUtc: startUtc,
        endUtc: endUtc,
        startEpoch: startEpoch,
        endEpoch: endEpoch,
        durationSec: durationSec,
        durationMin: durationMin,
      );
      if (type == 'append') {
        final sep = channel.streamUrl.contains('?') && rendered.startsWith('?')
            ? '&${rendered.substring(1)}'
            : rendered;
        return '${channel.streamUrl}$sep';
      }
      final renderedUri = Uri.tryParse(rendered);
      if (renderedUri != null && renderedUri.hasScheme) return rendered;
      final liveUri = Uri.tryParse(channel.streamUrl);
      return liveUri?.resolve(rendered).toString() ?? rendered;
    }

    // 3. Xtream Codes Timeshift extraído direto da URL `/live/user/pass/streamId.ext` (funciona em M3U!)
    final xtreamArchiveUri = _buildXtreamArchiveUri(
      channel.streamUrl,
      durationMin: durationMin,
      startFormatted: startFormatted,
    );
    if (xtreamArchiveUri != null &&
        (type.isEmpty || type == 'xc' || type == 'default')) {
      return xtreamArchiveUri;
    }

    // 4. Flussonic / Shift fallback
    if (type == 'flussonic' || type == 'fs') {
      final uri = Uri.parse(channel.streamUrl);
      final newPath = uri.path.replaceFirst(
        RegExp(r'/(index|mono|video)\.m3u8$'),
        '/index-$startEpoch-$durationSec.m3u8',
      );
      return uri.replace(path: newPath).toString();
    }

    if (type == 'shift') {
      final sep = channel.streamUrl.contains('?') ? '&' : '?';
      final nowEpoch = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      return '${channel.streamUrl}${sep}utc=$startEpoch&lutc=$nowEpoch';
    }

    // Para canais demonstrativos locais
    if (channel.id.startsWith('demo_')) {
      return channel.streamUrl;
    }

    return null;
  }

  /// Lista ordenada de variações da MESMA gravação. Servidores IPTV divergem em
  /// fuso horário, extensão (.ts/.m3u8) e caminho (/timeshift, /archive); o
  /// player tenta cada uma até uma funcionar, em vez de desistir na primeira.
  static List<String> replayFallbackUrls(String rawReplayUrl) {
    final candidates = <String>[];
    void add(String? url) {
      if (url == null || url.isEmpty) return;
      if (!candidates.contains(url)) candidates.add(url);
    }

    add(rawReplayUrl);
    add(alternateXtreamReplayUrl(rawReplayUrl));

    final uri = Uri.tryParse(rawReplayUrl);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      final segments = uri.pathSegments;
      final last = segments.isNotEmpty ? segments.last.toLowerCase() : '';
      final streamMatch = RegExp(r'^(\d+)\.(ts|m3u8)$').firstMatch(last);
      if (streamMatch != null) {
        final streamId = streamMatch.group(1)!;
        final currentExt = streamMatch.group(2)!.toLowerCase();
        final otherExt = currentExt == 'ts' ? 'm3u8' : 'ts';
        final swapped = [...segments];
        swapped[swapped.length - 1] = '$streamId.$otherExt';
        add(uri.replace(pathSegments: swapped).toString());
      }
    }

    return candidates;
  }

  /// Produces the UTC wall-clock variant used by Xtream servers that interpret
  /// timeshift timestamps as UTC rather than as the EPG's local wall clock.
  /// The offset is injectable so this behavior can be tested deterministically.
  static String? alternateXtreamReplayUrl(
    String rawReplayUrl, {
    Duration? localTimeZoneOffset,
  }) {
    final uri = Uri.tryParse(rawReplayUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    final segments = uri.pathSegments;
    final timestampIndex = segments.indexWhere(
      (segment) => RegExp(r'^\d{4}-\d{2}-\d{2}:\d{2}-\d{2}$')
          .hasMatch(segment),
    );
    if (timestampIndex < 0) return null;
    final match = RegExp(
      r'^(\d{4})-(\d{2})-(\d{2}):(\d{2})-(\d{2})$',
    ).firstMatch(segments[timestampIndex]);
    if (match == null) return null;
    final values = [for (var i = 1; i <= 5; i++) int.tryParse(match.group(i)!)];
    if (values.any((value) => value == null)) return null;
    final year = values[0]!;
    final month = values[1]!;
    final day = values[2]!;
    final hour = values[3]!;
    final minute = values[4]!;
    final localWall = DateTime(year, month, day, hour, minute);
    if (localWall.year != year ||
        localWall.month != month ||
        localWall.day != day ||
        localWall.hour != hour ||
        localWall.minute != minute) {
      return null;
    }
    final offset = localTimeZoneOffset ?? localWall.timeZoneOffset;
    final utcWall = DateTime.utc(year, month, day, hour, minute).subtract(offset);
    final timestamp =
        '${utcWall.year.toString().padLeft(4, '0')}-'
        '${utcWall.month.toString().padLeft(2, '0')}-'
        '${utcWall.day.toString().padLeft(2, '0')}:'
        '${utcWall.hour.toString().padLeft(2, '0')}-'
        '${utcWall.minute.toString().padLeft(2, '0')}';
    final updatedSegments = [...segments];
    updatedSegments[timestampIndex] = timestamp;
    return uri.replace(pathSegments: updatedSegments).toString();
  }

  /// Outras formas de pedir a mesma reprise em painéis Xtream.
  ///
  /// O caminho `/timeshift/user/pass/dur/start/id.ts` não é aceito por todos os
  /// servidores: muitos só respondem aos formatos de query
  /// `streaming/timeshift.php` ou `playback.php`. Devolve as alternativas na
  /// ordem em que vale tentar, sem repetir a URL original, incluindo as duas
  /// leituras de horário (local e UTC).
  static List<String> xtreamReplayUrlFallbacks(String rawReplayUrl) {
    final uri = Uri.tryParse(rawReplayUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return const [];
    }
    final segments = uri.pathSegments;
    final tsIndex =
        segments.indexWhere((segment) => segment.toLowerCase() == 'timeshift');
    if (tsIndex < 0 || segments.length < tsIndex + 6) return const [];

    final user = segments[tsIndex + 1];
    final pass = segments[tsIndex + 2];
    final duration = segments[tsIndex + 3];
    final start = segments[tsIndex + 4];
    final streamId = segments[tsIndex + 5]
        .replaceFirst(RegExp(r'\.(ts|m3u8)$', caseSensitive: false), '');
    if (streamId.isEmpty) return const [];

    final prefix = segments.take(tsIndex).map((segment) => '/$segment').join();
    final origin = '${uri.scheme}://${uri.authority}';
    final utcStart = _utcTimestampOf(start);
    final starts = <String>[
      start,
      if (utcStart != null && utcStart != start) utcStart,
    ];

    final out = <String>[];
    // 1) Mesmo caminho, horário em UTC.
    if (utcStart != null && utcStart != start) {
      final updated = [...segments];
      updated[tsIndex + 4] = utcStart;
      out.add(uri.replace(pathSegments: updated).toString());
    }
    // 1b) Mesmo caminho, trocando a extensão (.ts <-> .m3u8): alguns painéis
    // só entregam o arquivo em um dos dois formatos.
    final streamFile = segments[tsIndex + 5];
    final otherExt = streamFile.toLowerCase().endsWith('.ts') ? 'm3u8' : 'ts';
    final swapped = [...segments];
    swapped[tsIndex + 5] = '$streamId.$otherExt';
    final swappedUrl = uri.replace(pathSegments: swapped).toString();
    if (!out.contains(swappedUrl)) out.add(swappedUrl);

    // 2) Formatos de query, nos dois horários.
    for (final currentStart in starts) {
      final query = 'username=${Uri.encodeQueryComponent(user)}'
          '&password=${Uri.encodeQueryComponent(pass)}'
          '&stream=$streamId'
          '&start=${Uri.encodeQueryComponent(currentStart)}'
          '&duration=$duration';
      out.add('$origin$prefix/streaming/timeshift.php?$query');
      out.add('$origin$prefix/playback.php?$query');
    }
    return out;
  }

  /// Converte "YYYY-MM-DD:HH-mm" (horário local) para o mesmo instante em UTC.
  static String? _utcTimestampOf(String timestamp) {
    final match =
        RegExp(r'^(\d{4})-(\d{2})-(\d{2}):(\d{2})-(\d{2})$').firstMatch(timestamp);
    if (match == null) return null;
    final values = [for (var i = 1; i <= 5; i++) int.tryParse(match.group(i)!)];
    if (values.any((value) => value == null)) return null;
    final year = values[0]!;
    final month = values[1]!;
    final day = values[2]!;
    final hour = values[3]!;
    final minute = values[4]!;
    final localWall = DateTime(year, month, day, hour, minute);
    if (localWall.year != year ||
        localWall.month != month ||
        localWall.day != day ||
        localWall.hour != hour ||
        localWall.minute != minute) {
      return null;
    }
    final utcWall =
        DateTime.utc(year, month, day, hour, minute).subtract(localWall.timeZoneOffset);
    return '${utcWall.year.toString().padLeft(4, '0')}-'
        '${utcWall.month.toString().padLeft(2, '0')}-'
        '${utcWall.day.toString().padLeft(2, '0')}:'
        '${utcWall.hour.toString().padLeft(2, '0')}-'
        '${utcWall.minute.toString().padLeft(2, '0')}';
  }

  static String? _buildXtreamArchiveUri(
    String rawStreamUrl, {
    required int durationMin,
    required String startFormatted,
  }) {
    final uri = Uri.tryParse(rawStreamUrl);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.pathSegments.length < 3) {
      return null;
    }

    final segments = uri.pathSegments;
    final liveIndex = segments.lastIndexWhere(
      (segment) => segment.toLowerCase() == 'live',
    );
    final streamPathIndex = segments.length - 1;
    final streamMatch = RegExp(r'^(\d+)\.(ts|m3u8)$', caseSensitive: false)
        .firstMatch(segments[streamPathIndex]);
    if (streamMatch == null) return null;

    final credentialsStart = liveIndex >= 0 && liveIndex + 3 == streamPathIndex
        ? liveIndex + 1
        : streamPathIndex - 2;
    if (credentialsStart < 0 || credentialsStart + 2 != streamPathIndex) {
      return null;
    }

    final user = segments[credentialsStart];
    final pass = segments[credentialsStart + 1];
    final baseSegments = segments.take(liveIndex >= 0 ? liveIndex : credentialsStart);
    final extension = streamMatch.group(2)!.toLowerCase();
    return uri
        .replace(
          pathSegments: [
            ...baseSegments,
            'timeshift',
            user,
            pass,
            '$durationMin',
            startFormatted,
            '${streamMatch.group(1)}.$extension',
          ],
        )
        .toString();
  }

  /// Cria um IptvItem reproduzível (VOD seekável) para assistir um programa retroativo.
  static IptvItem? buildReplayItem({
    required IptvItem channel,
    required EpgProgram program,
    PlaylistProfile? profile,
  }) {
    final replayUrl = buildReplayUrl(
      channel: channel,
      program: program,
      profile: profile,
    );
    if (replayUrl == null || replayUrl.isEmpty) return null;
    final hh = program.start.hour.toString().padLeft(2, '0');
    final mm = program.start.minute.toString().padLeft(2, '0');
    return IptvItem(
      id: 'replay_${channel.id}_${program.start.millisecondsSinceEpoch}',
      title: '↺ Replay: ${program.title} (${channel.title} • $hh:$mm)',
      streamUrl: replayUrl,
      groupTitle: channel.groupTitle,
      contentType: MediaContentType.movie, // VOD para permitir avançar/voltar livremente na barra
      logoUrl: channel.logoUrl,
      backdropUrl: channel.backdropUrl ?? channel.logoUrl,
      synopsis: program.description,
      userAgent: channel.userAgent,
      referrer: channel.referrer,
      sourceProfileId: channel.sourceProfileId,
      qualityBadges: [...channel.qualityBadges, 'Replay'],
    );
  }

  static String _renderTemplate(
    String template, {
    required DateTime startUtc,
    required DateTime endUtc,
    required int startEpoch,
    required int endEpoch,
    required int durationSec,
    required int durationMin,
  }) {
    final nowEpoch = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    var rendered = template
        .replaceAllMapped(RegExp(r'\$\{duration:(\d+)\}|\{duration:(\d+)\}'), (match) {
          final divisor = int.tryParse(match.group(1) ?? match.group(2) ?? '') ?? 1;
          return (durationSec / (divisor <= 0 ? 1 : divisor)).floor().toString();
        })
        .replaceAllMapped(RegExp(r'\$\{offset:(\d+)\}|\{offset:(\d+)\}'), (match) {
          final divisor = int.tryParse(match.group(1) ?? match.group(2) ?? '') ?? 1;
          final offset = (nowEpoch - startEpoch).clamp(0, 1209600);
          return (offset / (divisor <= 0 ? 1 : divisor)).floor().toString();
        });
    return rendered
        .replaceAll(r'${start}', '$startEpoch')
        .replaceAll('{utc}', '$startEpoch')
        .replaceAll(r'${end}', '$endEpoch')
        .replaceAll('{utcend}', '$endEpoch')
        .replaceAll(r'${duration}', '$durationSec')
        .replaceAll('{duration}', '$durationSec')
        .replaceAll('{duration_min}', '$durationMin')
        .replaceAll(r'${timestamp}', '$nowEpoch')
        .replaceAll('{lutc}', '$nowEpoch')
        .replaceAll(r'${offset}', '${(nowEpoch - startEpoch).clamp(0, 1209600)}')
        .replaceAll('{Y}', startUtc.year.toString().padLeft(4, '0'))
        .replaceAll('{m}', startUtc.month.toString().padLeft(2, '0'))
        .replaceAll('{d}', startUtc.day.toString().padLeft(2, '0'))
        .replaceAll('{H}', startUtc.hour.toString().padLeft(2, '0'))
        .replaceAll('{M}', startUtc.minute.toString().padLeft(2, '0'))
        .replaceAll('{S}', startUtc.second.toString().padLeft(2, '0'));
  }
}
