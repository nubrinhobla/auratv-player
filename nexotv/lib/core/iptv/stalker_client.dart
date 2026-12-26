import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/iptv_models.dart';

/// Cliente nativo para portais Stalker / Ministra (autenticação por MAC Address).
/// Realiza handshake MAG250, obtém token Bearer, lista gêneros/canais ao vivo e VOD,
/// e resolve URLs temporárias via `create_link` sob demanda.
class StalkerClient {
  final String portalUrl;
  final String macAddress;
  final http.Client _http;
  String? _token;

  StalkerClient({
    required String portalUrl,
    required String macAddress,
    http.Client? httpClient,
  })  : portalUrl = _normalizePortalUrl(portalUrl),
        macAddress = macAddress.trim().toUpperCase(),
        _http = httpClient ?? http.Client();

  static String _normalizePortalUrl(String raw) {
    final trimmed = raw.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.endsWith('portal.php') || trimmed.endsWith('load.php')) {
      return trimmed;
    }
    if (trimmed.endsWith('/c')) {
      return '${trimmed.substring(0, trimmed.length - 2)}/portal.php';
    }
    return '$trimmed/portal.php';
  }

  Map<String, String> _headers() => {
        'User-Agent':
            'Mozilla/5.0 (QtEmbedded; U; Linux; C) AppleWebKit/533.3 (KHTML, like Gecko) MAG200 stbapp ver: 2 rev: 250 Safari/533.3',
        'X-User-Agent': 'Model: MAG250; Link: WiFi',
        'Cookie':
            'mac=${Uri.encodeComponent(macAddress)}; stb_lang=pt; timezone=America%2FSao_Paulo',
        if (_token != null) 'Authorization': 'Bearer $_token',
      };

  Future<String> handshake() async {
    final uri = Uri.parse(portalUrl).replace(queryParameters: {
      'type': 'stb',
      'action': 'handshake',
      'token': '',
      'JsHttpRequest': '1-xml',
    });
    final res = await _http
        .get(uri, headers: _headers())
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw Exception('Falha no handshake Stalker (HTTP ${res.statusCode})');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final token = (data['js'] as Map?)?['token'] as String?;
    if (token == null || token.isEmpty) {
      throw Exception('Portal Stalker não retornou token válido para o MAC informado.');
    }
    _token = token;
    return token;
  }

  Future<List<IptvItem>> fetchLiveChannels() async {
    if (_token == null) await handshake();

    final genreMap = <String, String>{};
    final genresUri = Uri.parse(portalUrl).replace(queryParameters: {
      'type': 'itv',
      'action': 'get_genres',
      'JsHttpRequest': '1-xml',
    });
    final genresRes = await _http
        .get(genresUri, headers: _headers())
        .timeout(const Duration(seconds: 15));
    if (genresRes.statusCode == 200) {
      final js = (jsonDecode(genresRes.body) as Map)['js'];
      if (js is List) {
        for (final g in js) {
          genreMap['${g['id']}'] = '${g['title'] ?? 'TV ao Vivo'}';
        }
      }
    }

    final channelsUri = Uri.parse(portalUrl).replace(queryParameters: {
      'type': 'itv',
      'action': 'get_all_channels',
      'JsHttpRequest': '1-xml',
    });
    final chRes = await _http
        .get(channelsUri, headers: _headers())
        .timeout(const Duration(seconds: 25));
    if (chRes.statusCode != 200) {
      throw Exception('Erro ao listar canais Stalker (HTTP ${chRes.statusCode})');
    }

    final js = (jsonDecode(chRes.body) as Map)['js'];
    final dataList = (js is Map ? js['data'] : js) as List? ?? [];

    return dataList.map((raw) {
      final cmd = '${raw['cmd'] ?? ''}'.replaceFirst('ffmpeg ', '').trim();
      final id = '${raw['id'] ?? ''}';
      final genre = genreMap['${raw['tv_genre_id']}'] ?? 'Stalker TV';
      return IptvItem(
        id: 'stk_live_$id',
        title: '${raw['name'] ?? 'Canal $id'}',
        streamUrl: cmd,
        groupTitle: genre,
        contentType: MediaContentType.live,
        logoUrl: raw['logo'] as String?,
        tvgId: '${raw['xmltv_id'] ?? id}',
        catchupDays: int.tryParse('${raw['tv_archive_duration'] ?? ''}'),
      );
    }).toList();
  }

  /// Resolve link de reprodução temporário (`create_link`) antes de abrir o stream.
  Future<String> createStreamLink(String cmd, {String type = 'itv'}) async {
    if (_token == null) await handshake();
    final uri = Uri.parse(portalUrl).replace(queryParameters: {
      'type': type,
      'action': 'create_link',
      'cmd': cmd,
      'series': '',
      'forced_storage': 'undefined',
      'disable_ad': '0',
      'JsHttpRequest': '1-xml',
    });
    final res = await _http
        .get(uri, headers: _headers())
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) return cmd;
    final js = (jsonDecode(res.body) as Map)['js'];
    final resolved = (js is Map ? js['cmd'] : null) as String?;
    if (resolved == null || resolved.isEmpty) return cmd;
    return resolved.replaceFirst('ffmpeg ', '').trim();
  }
}
