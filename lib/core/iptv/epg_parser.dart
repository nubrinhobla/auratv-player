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

  /// Formato XMLTV padrão: YYYYMMDDHHMMSS +0000
  static DateTime? _parseXmltvDate(String raw) {
    final clean = raw.trim();
    if (clean.length < 14) return null;
    final y = int.tryParse(clean.substring(0, 4));
    final mo = int.tryParse(clean.substring(4, 6));
    final d = int.tryParse(clean.substring(6, 8));
    final h = int.tryParse(clean.substring(8, 10));
    final mi = int.tryParse(clean.substring(10, 12));
    final s = int.tryParse(clean.substring(12, 14));
    if ([y, mo, d, h, mi, s].contains(null)) return null;
    return DateTime.utc(y!, mo!, d!, h!, mi!, s!).toLocal();
  }
}
