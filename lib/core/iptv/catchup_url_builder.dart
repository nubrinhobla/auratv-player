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

  static bool canReplay(IptvItem channel, EpgProgram program, DateTime now) {
    if (!hasCatchupSupport(channel)) return false;
    final days = (channel.catchupDays ?? 3).clamp(1, 14);
    final oldestAllowed = now.subtract(Duration(days: days));
    return program.start.isAfter(oldestAllowed) && program.start.isBefore(now);
  }

  static String? buildReplayUrl({
    required IptvItem channel,
    required EpgProgram program,
    PlaylistProfile? profile,
  }) {
    final startUtc = program.start.toUtc();
    final endUtc = program.end.toUtc();
    final startEpoch = startUtc.millisecondsSinceEpoch ~/ 1000;
    final endEpoch = endUtc.millisecondsSinceEpoch ~/ 1000;
    final durationSec = (endEpoch - startEpoch).clamp(60, 86400);
    final durationMin = (durationSec / 60).ceil();

    final startFormatted =
        '${startUtc.year.toString().padLeft(4, '0')}-'
        '${startUtc.month.toString().padLeft(2, '0')}-'
        '${startUtc.day.toString().padLeft(2, '0')}:'
        '${startUtc.hour.toString().padLeft(2, '0')}-'
        '${startUtc.minute.toString().padLeft(2, '0')}';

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
      return '$base/timeshift/${profile.username}/${profile.password}/$durationMin/$startFormatted/$streamId.ts';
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
      return rendered;
    }

    // 3. Xtream Codes Timeshift extraído direto da URL `/live/user/pass/streamId.ext` (funciona em M3U!)
    final xtMatch = RegExp(
      r'^(https?://[^/]+)/(?:live/)?([^/]+)/([^/]+)/(\d+)\.(ts|m3u8)$',
      caseSensitive: false,
    ).firstMatch(channel.streamUrl);
    if (xtMatch != null && (type.isEmpty || type == 'xc' || type == 'default')) {
      final origin = xtMatch.group(1)!;
      final user = xtMatch.group(2)!;
      final pass = xtMatch.group(3)!;
      final streamId = xtMatch.group(4)!;
      final ext = xtMatch.group(5) ?? 'ts';
      return '$origin/timeshift/$user/$pass/$durationMin/$startFormatted/$streamId.$ext';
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
    return template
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
