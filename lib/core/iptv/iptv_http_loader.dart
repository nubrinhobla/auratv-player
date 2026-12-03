import 'dart:convert';
import 'dart:io';

/// Carregador HTTP/Arquivo otimizado para servidores IPTV reais:
/// - Usa User-Agent compatível com painéis IPTV (evita bloqueio HTTP 403 do Dart default)
/// - Aceita certificados HTTPS auto-assinados comuns em provedores IPTV
/// - Suporta listas grandes (até 120s de timeout), redirecionamentos, .gz e arquivos locais (.m3u/.m3u8)
/// - Decodifica UTF-8 com fallback seguro para Latin-1/Windows-1252 (acentos em português)
class IptvHttpLoader {
  static Future<String> loadTextSource(String rawInput) async {
    final source = rawInput.trim().replaceAll('"', '');
    if (source.isEmpty) {
      throw Exception('Informe uma URL HTTP/HTTPS ou caminho de arquivo .m3u/.m3u8.');
    }

    // Suporte a arquivo local no Windows / Android (ex: C:\Users\...\lista.m3u)
    if (!source.startsWith('http://') && !source.startsWith('https://')) {
      final file = File(source);
      if (!await file.exists()) {
        throw Exception('Arquivo local não encontrado: $source');
      }
      final bytes = await file.readAsBytes();
      return _decodeBytes(bytes, source);
    }

    final uri = Uri.tryParse(source);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw Exception('URL inválida: $source');
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 25)
      ..idleTimeout = const Duration(seconds: 60)
      ..badCertificateCallback = (cert, host, port) => true;

    try {
      final request = await client.getUrl(uri).timeout(const Duration(seconds: 25));
      request.followRedirects = true;
      request.maxRedirects = 8;
      request.headers.set(HttpHeaders.userAgentHeader, 'VLC/3.0.20 LibVLC/3.0.20');
      request.headers.set(HttpHeaders.acceptHeader, '*/*');

      final response = await request.close().timeout(const Duration(seconds: 120));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('Servidor retornou HTTP ${response.statusCode}');
      }

      final chunks = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 120))) {
        chunks.addAll(chunk);
      }
      return _decodeBytes(chunks, source);
    } finally {
      client.close(force: true);
    }
  }

  static String _decodeBytes(List<int> bytes, String sourceHint) {
    if (bytes.isEmpty) {
      throw Exception('O servidor retornou uma lista vazia (0 bytes).');
    }

    List<int> payload = bytes;
    final isGzip = sourceHint.toLowerCase().endsWith('.gz') ||
        (bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b);
    if (isGzip) {
      payload = gzip.decode(bytes);
    }

    try {
      return utf8.decode(payload);
    } catch (_) {
      return latin1.decode(payload, allowInvalid: true);
    }
  }
}
