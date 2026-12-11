import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import '../models/iptv_models.dart';
import 'epg_parser.dart';

/// Serviço de EPG com suporte a XMLTV (.xml e .xml.gz), correspondência inteligente
/// por tvg-id ou nome do canal, e geração de grade demonstrativa para testes imediatos.
class EpgService {
  static Future<Map<String, List<EpgProgram>>> fetchAndParse(String url) async {
    final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 35));
    if (res.statusCode != 200) {
      throw Exception('Falha ao baixar XMLTV (HTTP ${res.statusCode})');
    }

    String xmlString;
    final isGzip = url.toLowerCase().endsWith('.gz') ||
        (res.bodyBytes.length >= 2 &&
            res.bodyBytes[0] == 0x1f &&
            res.bodyBytes[1] == 0x8b);

    if (isGzip) {
      final decodedBytes = gzip.decode(res.bodyBytes);
      xmlString = utf8.decode(decodedBytes, allowMalformed: true);
    } else {
      xmlString = utf8.decode(res.bodyBytes, allowMalformed: true);
    }

    return XmltvEpgParser.parse(xmlString);
  }

  /// Encontra os programas de um canal por tvgId exato ou nome normalizado.
  static List<EpgProgram> programsForChannel(
    IptvItem channel,
    Map<String, List<EpgProgram>> epgMap,
  ) {
    if (channel.tvgId != null && channel.tvgId!.isNotEmpty) {
      final direct = epgMap[channel.tvgId!];
      if (direct != null && direct.isNotEmpty) return direct;
    }
    final normTitle = _normalize(channel.title);
    for (final entry in epgMap.entries) {
      if (_normalize(entry.key) == normTitle) {
        return entry.value;
      }
    }
    return const [];
  }

  static EpgProgram? currentProgram(List<EpgProgram> programs, DateTime now) {
    for (final p in programs) {
      if (p.isAiringAt(now)) return p;
    }
    return null;
  }

  static EpgProgram? nextProgram(List<EpgProgram> programs, DateTime now) {
    for (final p in programs) {
      if (p.start.isAfter(now)) return p;
    }
    return null;
  }

  static String _normalize(String input) =>
      input.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  /// Cria uma grade EPG de demonstração ancorada no horário atual para
  /// testar a timeline visual imediatamente antes de importar uma lista XMLTV.
  static Map<String, List<EpgProgram>> buildDemoSchedule(List<IptvItem> channels) {
    final now = DateTime.now();
    final baseHour = DateTime(now.year, now.month, now.day, now.hour).subtract(
      const Duration(hours: 2),
    );

    final templates = <List<(String, int, String)>>[
      [
        ('Sessão Especial 4K HDR', 90, 'Apresentação remasterizada com alcance dinâmico estendido e áudio multicanal 5.1.'),
        ('Cinema Atmos: Horizontes', 120, 'Produção cinematográfica com mixagem espacial Dolby Atmos e imagem 4K 24fps.'),
        ('Bastidores do Cinema Moderno', 60, 'Documentário sobre color grading Dolby Vision e mixagem de som surround.'),
        ('Noite de Estreias UHD', 120, 'Seleção de títulos recentes em alta taxa de bits com áudio original e dublado.'),
        ('Clássicos Restaurados', 90, 'Obras restauradas em 4K com preservação de grão cinematográfico.'),
      ],
      [
        ('Pré-Jogo Ao Vivo', 60, 'Análise tática, escalações e aquecimento direto do estádio em 60fps.'),
        ('Transmissão Principal 4K60', 120, 'Cobertura ao vivo em Ultra HD 60 quadros por segundo com áudio imersivo.'),
        ('Mesa Redonda Pós-Jogo', 60, 'Melhores momentos, entrevistas exclusivas e estatísticas da rodada.'),
        ('Compacto Internacional', 90, 'Resumo dos principais confrontos e gols do dia em alta definição.'),
        ('Esporte em Foco', 90, 'Reportagens especiais e agenda esportiva da semana.'),
      ],
      [
        ('Jornal da Tarde Ao Vivo', 60, 'Principais manchetes do Brasil e do mundo com correspondentes ao vivo.'),
        ('Economia & Tecnologia', 60, 'Análise de mercado, inovação, streaming e tendências globais.'),
        ('Edição das 18h', 90, 'Cobertura completa do noticiário nacional, política e previsão do tempo.'),
        ('Debate Especial', 60, 'Entrevistas e análises aprofundadas sobre os temas em destaque.'),
        ('Plantão Noturno', 120, 'Atualizações em tempo real e resumo completo do dia.'),
      ],
    ];

    final map = <String, List<EpgProgram>>{};
    for (int i = 0; i < channels.length; i++) {
      final ch = channels[i];
      final key = (ch.tvgId != null && ch.tvgId!.isNotEmpty) ? ch.tvgId! : ch.id;
      final list = <EpgProgram>[];
      var cursor = baseHour.add(Duration(minutes: (i % 3) * 15));
      final slots = templates[i % templates.length];

      // Repete blocos para cobrir 14+ horas na timeline
      for (int cycle = 0; cycle < 2; cycle++) {
        for (final slot in slots) {
          final end = cursor.add(Duration(minutes: slot.$2));
          list.add(EpgProgram(
            channelId: key,
            title: slot.$1,
            description: slot.$3,
            start: cursor,
            end: end,
          ));
          cursor = end;
        }
      }
      map[key] = list;
    }
    return map;
  }
}
