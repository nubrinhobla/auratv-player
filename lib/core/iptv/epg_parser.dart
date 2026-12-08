import 'package:xml/xml.dart';
import '../models/iptv_models.dart';

/// Parser XMLTV leve para grade de programação (EPG) com busca de programa atual e próximo.
class XmltvEpgParser {
  static Map<String, List<EpgProgram>> parse(String xmlContent) {
    final doc = XmlDocument.parse(xmlContent);
    final byChannel = <String, List<EpgProgram>>{};

    for (final node in doc.findAllElements('programme')) {
      final channelId = node.getAttribute('channel');
      final startRaw = node.getAttribute('start');
      final stopRaw = node.getAttribute('stop');
      if (channelId == null || startRaw == null || stopRaw == null) continue;

      final start = _parseXmltvDate(startRaw);
      final end = _parseXmltvDate(stopRaw);
      if (start == null || end == null) continue;

      final title = node.getElement('title')?.innerText.trim() ?? 'Sem título';
      final desc = node.getElement('desc')?.innerText.trim();

      byChannel.putIfAbsent(channelId, () => []).add(
            EpgProgram(
              channelId: channelId,
              title: title,
              description: desc,
              start: start,
              end: end,
            ),
          );
    }

    for (final list in byChannel.values) {
      list.sort((a, b) => a.start.compareTo(b.start));
    }
    return byChannel;
  }

  /// XMLTV: YYYYMMDDHHMMSS com offset opcional (+0000, -0300 ou +00:00).
  /// O horário informado é local ao offset; convertemos primeiro para o instante UTC.
  static DateTime? _parseXmltvDate(String raw) {
    final match = RegExp(
      r'^\s*(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})(?:\s*([+-])(\d{2}):?(\d{2}))?\s*$',
    ).firstMatch(raw);
    if (match == null) return null;

    final values = [for (var i = 1; i <= 6; i++) int.tryParse(match.group(i)!)];
    if (values.any((value) => value == null)) return null;
    final year = values[0]!;
    final month = values[1]!;
    final day = values[2]!;
    final hour = values[3]!;
    final minute = values[4]!;
    final second = values[5]!;
    if (month < 1 || month > 12 || hour > 23 || minute > 59 || second > 59) return null;

    final localAsUtc = DateTime.utc(year, month, day, hour, minute, second);
    // DateTime.utc normaliza dias inválidos; rejeite em vez de deslocar o EPG silenciosamente.
    if (localAsUtc.year != year || localAsUtc.month != month || localAsUtc.day != day) return null;

    final sign = match.group(7);
    if (sign == null) return localAsUtc.toLocal();
    final offsetHours = int.tryParse(match.group(8)!) ?? 99;
    final offsetMinutes = int.tryParse(match.group(9)!) ?? 99;
    if (offsetHours > 23 || offsetMinutes > 59) return null;
    final offset = Duration(hours: offsetHours, minutes: offsetMinutes);
    final utc = sign == '+' ? localAsUtc.subtract(offset) : localAsUtc.add(offset);
    return utc.toLocal();
  }
}
