import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:http/http.dart' as http;

import '../models/iptv_models.dart';

class DownloadTaskControl {
  bool _paused = false;
  bool _cancelled = false;
  Completer<void>? _resumeCompleter;
  Object? _abortOwner;
  void Function()? _abort;

  bool get isPaused => _paused;
  bool get isCancelled => _cancelled;

  void pause() {
    if (_cancelled || _paused) return;
    _paused = true;
    _resumeCompleter = Completer<void>();
  }

  void resume() {
    if (_cancelled || !_paused) return;
    _paused = false;
    final completer = _resumeCompleter;
    _resumeCompleter = null;
    if (completer != null && !completer.isCompleted) completer.complete();
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _paused = false;
    final completer = _resumeCompleter;
    _resumeCompleter = null;
    if (completer != null && !completer.isCompleted) completer.complete();
    _abort?.call();
  }

  Future<void> waitUntilResumed() async {
    while (_paused && !_cancelled) {
      await _resumeCompleter?.future;
    }
    throwIfCancelled();
  }

  void throwIfCancelled() {
    if (_cancelled) throw const DownloadCancelledException();
  }

  void bindAbort(Object owner, void Function() abort) {
    _abortOwner = owner;
    _abort = abort;
  }

  void unbindAbort(Object owner) {
    if (!identical(_abortOwner, owner)) return;
    _abortOwner = null;
    _abort = null;
  }
}

class DownloadCancelledException implements Exception {
  const DownloadCancelledException();
}

/// Downloads a VOD response without transcoding. Supports direct files and
/// unencrypted, finite HLS playlists made of MPEG-TS segments. It deliberately
/// refuses live playlists, DRM, encrypted HLS, and fragmented-MP4 playlists.
class VideoDownloadService {
  static const _playbackUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 NexoTV/1.0';
  static const _fallbackUserAgents = <String>[
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    'VLC/3.0.20 LibVLC/3.0.20',
  ];

  static Future<Directory> resolveDirectory(String configuredPath) async {
    Directory? base;
    if (configuredPath.trim().isNotEmpty) {
      base = Directory(configuredPath.trim());
    } else if (Platform.isWindows) {
      base = await getDownloadsDirectory();
    }
    base ??= await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}NexoTV_Downloads');
    await dir.create(recursive: true);
    return dir;
  }

  static Future<File> download(
    IptvItem item, {
    required String directory,
    required ValueChanged<double> onProgress,
    DownloadTaskControl? control,
  }) async {
    if (item.contentType == MediaContentType.live) {
      throw const VideoDownloadException('Downloads estão disponíveis somente para filmes e episódios.');
    }
    if (item.drm != null) {
      throw const VideoDownloadException('Este vídeo usa DRM e não pode ser salvo pelo Nexo TV.');
    }

    final taskControl = control ?? DownloadTaskControl();
    taskControl.throwIfCancelled();
    final client = http.Client();
    final headers = <String, String>{
      'User-Agent': (item.userAgent?.trim().isNotEmpty ?? false)
          ? item.userAgent!.trim()
          : _playbackUserAgent,
      'Accept': '*/*',
    };
    if (item.referrer?.trim().isNotEmpty ?? false) headers['Referer'] = item.referrer!.trim();
    final targetDir = Directory(directory);
    await targetDir.create(recursive: true);
    final safeName = _safeFileName(item.title);
    final initialUri = Uri.parse(item.streamUrl);
    final uriExt = _extension(initialUri.path);
    if (uriExt == '.m3u8') {
      client.close();
      return _downloadHls(initialUri, headers, targetDir, safeName, onProgress, taskControl);
    }

    taskControl.bindAbort(client, client.close);
    try {
      final response = await _sendWithUserAgentFallback(client, initialUri, headers, taskControl);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (response.statusCode == 403) {
          throw const VideoDownloadException(
            'HTTP 403: o servidor recusou o download. O Nexo TV tentou os cabeçalhos usados na reprodução e alternativas comuns; se o vídeo continua tocando, o provedor pode bloquear downloads diretos ou exigir uma autorização específica.',
          );
        }
        throw VideoDownloadException('O servidor respondeu HTTP ${response.statusCode}.');
      }

      final iterator = StreamIterator<List<int>>(response.stream.timeout(const Duration(seconds: 60)));
      final firstChunks = <List<int>>[];
      var sniff = <int>[];
      try {
        while (sniff.length < 256) {
          await taskControl.waitUntilResumed();
          if (!await iterator.moveNext()) break;
          await taskControl.waitUntilResumed();
          final chunk = iterator.current;
          firstChunks.add(chunk);
          if (sniff.length < 256) sniff.addAll(chunk.take(256 - sniff.length));
        }
      } catch (_) {
        await iterator.cancel();
        rethrow;
      }
      if (String.fromCharCodes(sniff).trimLeft().startsWith('#EXTM3U') ||
          _looksLikePlaylist(response.headers, initialUri)) {
        await iterator.cancel();
        taskControl.unbindAbort(client);
        client.close();
        return await _downloadHls(initialUri, headers, targetDir, safeName, onProgress, taskControl);
      }
      final contentType = (response.headers['content-type'] ?? '').toLowerCase();
      final preview = String.fromCharCodes(sniff).trimLeft().toLowerCase();
      if (contentType.contains('text/html') || contentType.contains('application/json') ||
          preview.startsWith('<!doctype html') || preview.startsWith('<html')) {
        await iterator.cancel();
        throw const VideoDownloadException('O provedor retornou uma página de erro em vez do vídeo.');
      }

      final extension = _extensionFromHeaders(response.headers) ?? uriExt ?? '.mp4';
      final destination = await _uniqueFile(targetDir, '$safeName$extension');
      final partial = File('${destination.path}.part');
      final sink = partial.openWrite();
      var sinkClosed = false;
      var received = 0;
      try {
        onProgress(0);
        for (final chunk in firstChunks) {
          await taskControl.waitUntilResumed();
          sink.add(chunk);
          received += chunk.length;
        }
        final length = response.contentLength ?? 0;
        if (length > 0) onProgress((received / length).clamp(0, 1).toDouble());
        while (true) {
          await taskControl.waitUntilResumed();
          if (!await iterator.moveNext()) break;
          await taskControl.waitUntilResumed();
          final chunk = iterator.current;
          sink.add(chunk);
          received += chunk.length;
          if (length > 0) onProgress((received / length).clamp(0, 1).toDouble());
        }
        await sink.close();
        sinkClosed = true;
        taskControl.throwIfCancelled();
        final saved = await partial.rename(destination.path);
        onProgress(1);
        return saved;
      } catch (_) {
        if (!sinkClosed) {
          try { await sink.close(); } catch (_) {}
        }
        if (await partial.exists()) await partial.delete();
        if (taskControl.isCancelled) throw const DownloadCancelledException();
        rethrow;
      } finally {
        await iterator.cancel();
      }
    } catch (_) {
      if (taskControl.isCancelled) throw const DownloadCancelledException();
      rethrow;
    } finally {
      taskControl.unbindAbort(client);
      client.close();
    }
  }

  static Future<http.StreamedResponse> _sendWithUserAgentFallback(
    http.Client client,
    Uri uri,
    Map<String, String> headers,
    DownloadTaskControl control,
  ) async {
    final userAgents = <String>[
      headers['User-Agent'] ?? _playbackUserAgent,
      ..._fallbackUserAgents,
    ].toSet().toList();
    http.StreamedResponse? response;
    for (var i = 0; i < userAgents.length; i++) {
      final requestHeaders = Map<String, String>.from(headers)
        ..['User-Agent'] = userAgents[i];
      // On retry, try a same-origin Referer for hosts that reject hotlink-like
      // requests; never fabricate one when the playlist supplied an explicit value.
      if (i > 0 && !requestHeaders.containsKey('Referer') && uri.hasAuthority) {
        requestHeaders['Referer'] = '${uri.scheme}://${uri.authority}/';
      }
      await control.waitUntilResumed();
      final request = http.Request('GET', uri)..headers.addAll(requestHeaders);
      response = await client.send(request).timeout(const Duration(seconds: 45));
      if (response.statusCode != 403 || i == userAgents.length - 1) return response;
      // Cancel the rejected response body and release its connection before retrying.
      await response.stream.listen((_) {}).cancel();
    }
    return response!;
  }

  static bool _looksLikePlaylist(Map<String, String> headers, Uri uri) {
    final type = (headers['content-type'] ?? '').toLowerCase();
    return uri.path.toLowerCase().endsWith('.m3u8') ||
        type.contains('mpegurl') ||
        type.contains('vnd.apple.mpegurl');
  }

  static Future<File> _downloadHls(
    Uri initialUri,
    Map<String, String> headers,
    Directory directory,
    String safeName,
    ValueChanged<double> onProgress,
    DownloadTaskControl control,
  ) async {
    final client = http.Client();
    control.bindAbort(client, client.close);
    try {
      var loadedPlaylist = await _getPlaylist(client, initialUri, headers, control);
      var playlistUri = loadedPlaylist.uri;
      var playlist = loadedPlaylist.text;
      // Resolve a master playlist to its highest-bandwidth variant.
      for (var level = 0; level < 4; level++) {
        final variants = _parseVariants(playlist, playlistUri);
        if (variants.isEmpty) break;
        variants.sort((a, b) => b.bandwidth.compareTo(a.bandwidth));
        loadedPlaylist = await _getPlaylist(client, variants.first.uri, headers, control);
        playlistUri = loadedPlaylist.uri;
        playlist = loadedPlaylist.text;
      }

      if (!playlist.contains('#EXT-X-ENDLIST')) {
        throw const VideoDownloadException('A URL aponta para uma transmissão ao vivo, não para um vídeo finalizado.');
      }
      if (playlist.contains('#EXT-X-MAP:')) {
        throw const VideoDownloadException('Este HLS usa segmentos fMP4, formato ainda não suportado para download.');
      }
      for (final line in playlist.split('\n')) {
        if (line.trim().startsWith('#EXT-X-KEY:') &&
            !line.toUpperCase().contains('METHOD=NONE')) {
          throw const VideoDownloadException('Este HLS é criptografado/DRM e não pode ser salvo pelo Nexo TV.');
        }
        if (line.trim().startsWith('#EXT-X-BYTERANGE:')) {
          throw const VideoDownloadException('Este HLS usa byte ranges e não pode ser baixado neste formato.');
        }
      }

      final segments = <Uri>[];
      for (final raw in playlist.split('\n')) {
        final line = raw.trim();
        if (line.isEmpty || line.startsWith('#')) continue;
        segments.add(playlistUri.resolve(line));
      }
      if (segments.isEmpty) throw const VideoDownloadException('A playlist HLS não contém segmentos de vídeo.');

      final destination = await _uniqueFile(directory, '$safeName.ts');
      final partial = File('${destination.path}.part');
      final sink = partial.openWrite();
      var sinkClosed = false;
      try {
        for (var i = 0; i < segments.length; i++) {
          final response = await _sendWithUserAgentFallback(client, segments[i], headers, control);
          if (response.statusCode < 200 || response.statusCode >= 300) {
            final message = response.statusCode == 403
                ? 'HTTP 403: o provedor recusou o download de segmentos HLS; pode bloquear gravação/download direto.'
                : 'Falha ao baixar segmento ${i + 1}/${segments.length}: HTTP ${response.statusCode}.';
            throw VideoDownloadException(message);
          }
          final iterator = StreamIterator<List<int>>(
            response.stream.timeout(const Duration(seconds: 90)),
          );
          try {
            while (true) {
              await control.waitUntilResumed();
              if (!await iterator.moveNext()) break;
              await control.waitUntilResumed();
              sink.add(iterator.current);
            }
          } finally {
            await iterator.cancel();
          }
          onProgress((i + 1) / segments.length);
        }
        await sink.close();
        sinkClosed = true;
        control.throwIfCancelled();
        return await partial.rename(destination.path);
      } catch (_) {
        if (!sinkClosed) {
          try { await sink.close(); } catch (_) {}
        }
        if (await partial.exists()) await partial.delete();
        if (control.isCancelled) throw const DownloadCancelledException();
        rethrow;
      }
    } catch (_) {
      if (control.isCancelled) throw const DownloadCancelledException();
      rethrow;
    } finally {
      control.unbindAbort(client);
      client.close();
    }
  }

  static Future<_LoadedPlaylist> _getPlaylist(
    http.Client client,
    Uri uri,
    Map<String, String> headers,
    DownloadTaskControl control,
  ) async {
    final streamed = await _sendWithUserAgentFallback(client, uri, headers, control);
    final response = await http.Response.fromStream(streamed);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      if (response.statusCode == 403) {
        throw const VideoDownloadException(
          'HTTP 403: o provedor recusou o acesso à playlist HLS; pode bloquear downloads diretos.',
        );
      }
      throw VideoDownloadException('Não foi possível abrir a playlist HLS (HTTP ${response.statusCode}).');
    }
    final text = response.body;
    if (!text.trimLeft().startsWith('#EXTM3U')) {
      throw const VideoDownloadException('A resposta do servidor não é uma playlist HLS válida.');
    }
    return _LoadedPlaylist(text, response.request?.url ?? uri);
  }

  static List<_HlsVariant> _parseVariants(String playlist, Uri base) {
    final lines = playlist.split('\n');
    final variants = <_HlsVariant>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (!line.startsWith('#EXT-X-STREAM-INF:')) continue;
      final match = RegExp(r'BANDWIDTH=(\d+)').firstMatch(line);
      final bandwidth = int.tryParse(match?.group(1) ?? '') ?? 0;
      for (var next = i + 1; next < lines.length; next++) {
        final candidate = lines[next].trim();
        if (candidate.isEmpty || candidate.startsWith('#')) continue;
        variants.add(_HlsVariant(bandwidth, base.resolve(candidate)));
        break;
      }
    }
    return variants;
  }

  static Future<File> _uniqueFile(Directory dir, String name) async {
    final safe = _safeFileName(name);
    var file = File('${dir.path}${Platform.pathSeparator}$safe');
    if (!await file.exists()) return file;
    final dot = safe.lastIndexOf('.');
    final stem = dot > 0 ? safe.substring(0, dot) : safe;
    final ext = dot > 0 ? safe.substring(dot) : '';
    for (var i = 2; i < 10000; i++) {
      file = File('${dir.path}${Platform.pathSeparator}$stem ($i)$ext');
      if (!await file.exists()) return file;
    }
    throw const VideoDownloadException('Não foi possível criar um nome de arquivo exclusivo.');
  }

  static String _safeFileName(String value) {
    final normalized = value
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim()
        .replaceAll(RegExp(r'[. ]+$'), '');
    return normalized.isEmpty ? 'video' : normalized.substring(0, math.min(120, normalized.length));
  }

  static String? _extensionFromHeaders(Map<String, String> headers) {
    final disposition = headers['content-disposition'];
    if (disposition != null) {
      final match = RegExp(r'filename\*?=(?:UTF-8\x27\x27)?"?([^";]+)', caseSensitive: false).firstMatch(disposition);
      final ext = match?.group(1)?.split('.').last;
      if (ext != null && RegExp(r'^[a-zA-Z0-9]{2,5}$').hasMatch(ext)) return '.$ext';
    }
    final type = (headers['content-type'] ?? '').split(';').first.toLowerCase();
    const types = {
      'video/mp4': '.mp4',
      'video/x-matroska': '.mkv',
      'video/mpeg': '.mpg',
      'video/mp2t': '.ts',
      'video/quicktime': '.mov',
      'video/x-msvideo': '.avi',
    };
    return types[type];
  }

  static String? _extension(String path) {
    final last = path.split('/').last;
    final dot = last.lastIndexOf('.');
    if (dot < 0) return null;
    final ext = last.substring(dot).toLowerCase();
    return RegExp(r'^\.(mp4|mkv|avi|mov|mpg|mpeg|ts|m4v|webm|m3u8)$').hasMatch(ext) ? ext : null;
  }
}

class _HlsVariant {
  final int bandwidth;
  final Uri uri;
  const _HlsVariant(this.bandwidth, this.uri);
}

class _LoadedPlaylist {
  final String text;
  final Uri uri;
  const _LoadedPlaylist(this.text, this.uri);
}

class VideoDownloadException implements Exception {
  final String message;
  const VideoDownloadException(this.message);
  @override
  String toString() => message;
}
