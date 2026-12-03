import '../models/iptv_models.dart';

/// Construtor de URLs de Catch-Up / Replay (até 7 dias atrás, estilo Claro TV+ / UniTV).
/// Suporta os 4 protocolos padrão da indústria IPTV:
/// 1. Xtream Codes Timeshift (`/timeshift/user/pass/duration/YYYY-MM-DD:HH-mm/streamId.ext`)
/// 2. Flussonic / Shift (`index-{utc}-{duration}.m3u8` ou `?utc=...&lutc=...`)
/// 3. M3U `catchup="append"` com `catchup-source`
/// 4. M3U `catchup="default"` com template `catchup-source` (`${start}`, `${end}`, `${duration}`)
class CatchupUrlBuilder {
  static bool canReplay(IptvItem channel, EpgProgram program, DateTime now) {
    final days = channel.catchupDays ?? 0;
    if (days <= 0) return false;
    final oldestAllowed = now.subtract(Duration(days: days.clamp(1, 7)));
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

    // 1. Xtream Codes Timeshift
    if (profile != null &&
        profile.type == 'xtream' &&
        profile.username != null &&
        profile.password != null &&
        channel.id.startsWith('xt_live_')) {
      final streamId = channel.id.replaceFirst('xt_live_', '');
      final base = profile.url.endsWith('/')
          ? profile.url.substring(0, profile.url.length - 1)
          : profile.url;
      final startFormatted =
          '${startUtc.year.toString().padLeft(4, '0')}-'
          '${startUtc.month.toString().padLeft(2, '0')}-'
          '${startUtc.day.toString().padLeft(2, '0')}:'
          '${startUtc.hour.toString().padLeft(2, '0')}-'
          '${startUtc.minute.toString().padLeft(2, '0')}';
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
      );
      if (type == 'append') {
        final sep = channel.streamUrl.contains('?') && rendered.startsWith('?')
            ? '&${rendered.substring(1)}'
            : rendered;
        return '${channel.streamUrl}$sep';
      }
      return rendered;
    }

    // 3. Flussonic / Shift fallback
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

    // Para canais demonstrativos locais, retorna o próprio stream de teste
    if (channel.id.startsWith('demo_')) {
      return channel.streamUrl;
    }

    return null;
  }

  static String _renderTemplate(
    String template, {
    required DateTime startUtc,
    required DateTime endUtc,
    required int startEpoch,
    required int endEpoch,
    required int durationSec,
  }) {
    final nowEpoch = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    return template
        .replaceAll(r'${start}', '$startEpoch')
        .replaceAll('{utc}', '$startEpoch')
        .replaceAll(r'${end}', '$endEpoch')
        .replaceAll('{utcend}', '$endEpoch')
        .replaceAll(r'${duration}', '$durationSec')
        .replaceAll('{duration}', '$durationSec')
        .replaceAll(r'${timestamp}', '$nowEpoch')
        .replaceAll('{lutc}', '$nowEpoch')
        .replaceAll(r'${offset}', '${(nowEpoch - startEpoch).clamp(0, 604800)}')
        .replaceAll('{Y}', startUtc.year.toString().padLeft(4, '0'))
        .replaceAll('{m}', startUtc.month.toString().padLeft(2, '0'))
        .replaceAll('{d}', startUtc.day.toString().padLeft(2, '0'))
        .replaceAll('{H}', startUtc.hour.toString().padLeft(2, '0'))
        .replaceAll('{M}', startUtc.minute.toString().padLeft(2, '0'))
        .replaceAll('{S}', startUtc.second.toString().padLeft(2, '0'));
  }
}
