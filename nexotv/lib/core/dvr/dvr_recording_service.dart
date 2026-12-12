import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/iptv_models.dart';
import '../storage/playlist_repository.dart';
import 'dvr_models.dart';
import 'dvr_storage_manager.dart';

/// Seleciona uma variante HLS de menor impacto para reduzir a disputa de banda
/// com o player quando o canal está sendo assistido durante a gravação.
String? selectDvrHlsVariant(
  List<String> lines, {
  int maxBandwidth = 4500000,
}) {
  String? bestUnderLimit;
  var bestUnderLimitBandwidth = -1;
  String? lowestBandwidthVariant;
  var lowestBandwidth = 1 << 62;

  for (var index = 0; index < lines.length; index++) {
    final line = lines[index];
    if (!line.startsWith('#EXT-X-STREAM-INF') || index + 1 >= lines.length) continue;
    final variant = lines[index + 1].trim();
    if (variant.isEmpty || variant.startsWith('#')) continue;
    final match = RegExp(r'BANDWIDTH=(\d+)').firstMatch(line);
    final bandwidth = int.tryParse(match?.group(1) ?? '') ?? 0;

    if (bandwidth < lowestBandwidth) {
      lowestBandwidth = bandwidth;
      lowestBandwidthVariant = variant;
    }
    if (bandwidth <= maxBandwidth && bandwidth > bestUnderLimitBandwidth) {
      bestUnderLimitBandwidth = bandwidth;
      bestUnderLimit = variant;
    }
  }
  return bestUnderLimit ?? lowestBandwidthVariant;
}

/// Motor de gravação DVR robusto para Windows e Android TV 14:
/// - Grava sem recodificação; em HLS seleciona perfil compatível com o limite de banda do DVR.
/// - Suporta Master Playlist HLS (.m3u8), deduplicação de segmentos e streams MPEG-TS diretos com reconexão.
/// - No Android TV 14, ativa um Foreground Service (`dataSync`) nativo para o sistema operacional nunca
///   interromper gravações em segundo plano.
/// - Agendador automático integrado ao Guia EPG com margem de segurança (pre/post padding).
class DvrController extends StateNotifier<List<DvrRecording>> {
  static const _storageKey = 'nexotv_dvr_recordings_v1';
  static const _androidServiceChannel = MethodChannel('auratv/dvr_service');

  final int Function() _getStartMarginMinutes;
  final int Function() _getEndMarginMinutes;
  final Map<String, _ActiveRecorderJob> _activeJobs = {};
  final Set<String> _launchingIds = <String>{};
  Timer? _schedulerTimer;
  final Map<String, DateTime> _lastProgressStateAt = {};
  final Map<String, DateTime> _lastProgressPersistAt = {};
  final Map<String, int> _latestProgressBytes = {};

  static int _defaultStartMargin() => 1;
  static int _defaultEndMargin() => 2;

  DvrController({
    int Function()? getStartMarginMinutes,
    int Function()? getEndMarginMinutes,
  })  : _getStartMarginMinutes = getStartMarginMinutes ?? _defaultStartMargin,
        _getEndMarginMinutes = getEndMarginMinutes ?? _defaultEndMargin,
        super(const []) {
    _loadSaved();
    _schedulerTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => _tickScheduler(),
    );
  }

  Future<void> _loadSaved() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null) return;
    final list = (jsonDecode(raw) as List)
        .map((e) => DvrRecording.fromJson(Map<String, dynamic>.from(e as Map)))
        .map((r) => r.status == DvrStatus.recording
            ? r.copyWith(status: DvrStatus.completed)
            : r)
        .toList();
    state = list;
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _storageKey,
      jsonEncode(state.map((r) => r.toJson()).toList()),
    );
  }

  bool isRecordingChannel(String channelId) => state.any(
        (r) => r.channelId == channelId && r.status == DvrStatus.recording,
      );

  Future<DvrRecording> startInstantRecording(
    IptvItem channel, {
    String? programTitle,
    Duration maxDuration = const Duration(hours: 3),
  }) async {
    final active = state.where((recording) =>
        recording.channelId == channel.id && recording.status == DvrStatus.recording).firstOrNull;
    if (active != null) return active;

    final now = DateTime.now();
    final rec = DvrRecording(
      id: 'dvr_${now.millisecondsSinceEpoch}',
      channelId: channel.id,
      channelTitle: channel.title,
      programTitle: programTitle ?? '${channel.title} (Ao Vivo)',
      streamUrl: channel.streamUrl,
      userAgent: channel.userAgent,
      referrer: channel.referrer,
      startTime: now,
      endTime: now.add(maxDuration),
      status: DvrStatus.recording,
    );

    state = [rec, ...state];
    await _persist();
    await _launchRecorder(rec);
    return rec;
  }

  Future<DvrRecording> scheduleFromEpg(
    IptvItem channel,
    EpgProgram program,
  ) async {
    final startMargin = _getStartMarginMinutes().clamp(0, 10).toInt();
    final endMargin = _getEndMarginMinutes().clamp(0, 30).toInt();
    final start = program.start.subtract(Duration(minutes: startMargin));
    final end = program.end.add(Duration(minutes: endMargin));
    final now = DateTime.now();
    final startImmediately = !start.isAfter(now);

    final rec = DvrRecording(
      id: 'dvr_${now.millisecondsSinceEpoch}',
      channelId: channel.id,
      channelTitle: channel.title,
      programTitle: program.title,
      streamUrl: channel.streamUrl,
      userAgent: channel.userAgent,
      referrer: channel.referrer,
      startTime: startImmediately ? now : start,
      endTime: end.isAfter(now) ? end : now.add(const Duration(hours: 1)),
      status: startImmediately ? DvrStatus.recording : DvrStatus.scheduled,
    );

    state = [rec, ...state];
    await _persist();
    if (startImmediately) {
      await _launchRecorder(rec);
    }
    return rec;
  }

  Future<void> stopRecording(String recordingId) async {
    final job = _activeJobs.remove(recordingId);
    await job?.stop();
    _updateRecord(
      recordingId,
      (r) => r.copyWith(status: DvrStatus.completed, endTime: DateTime.now()),
    );
    await _syncAndroidForegroundService();
  }

  Future<void> deleteRecording(String recordingId) async {
    await stopRecording(recordingId);
    final target = state.where((r) => r.id == recordingId).firstOrNull;
    if (target?.filePath != null) {
      final f = File(target!.filePath!);
      if (await f.exists()) {
        await f.delete();
      }
    }
    state = state.where((r) => r.id != recordingId).toList();
    await _persist();
  }

  void _tickScheduler() {
    final now = DateTime.now();
    for (final rec in state) {
      if (rec.status == DvrStatus.scheduled && !rec.startTime.isAfter(now)) {
        _launchRecorder(rec);
      } else if (rec.status == DvrStatus.recording && now.isAfter(rec.endTime)) {
        stopRecording(rec.id);
      }
    }
  }

  Future<void> _launchRecorder(DvrRecording rec) async {
    if (_activeJobs.containsKey(rec.id) || !_launchingIds.add(rec.id)) return;

    try {
      final dir = await _recordingsDirectory();
      // Uma parada ou exclusão pode ocorrer enquanto o volume está sendo verificado.
      final current = state.where((r) => r.id == rec.id).firstOrNull;
      if (current == null ||
          (current.status != DvrStatus.scheduled && current.status != DvrStatus.recording)) {
        return;
      }

      final safeName = rec.programTitle
          .replaceAll(RegExp(r'[^a-zA-Z0-9_ -]'), '')
          .replaceAll(' ', '_');
      final filePath = '${dir.path}${Platform.pathSeparator}${rec.id}_$safeName.ts';

      _updateRecord(
        rec.id,
        (r) => r.copyWith(filePath: filePath, status: DvrStatus.recording),
      );

      final job = _ActiveRecorderJob(
        recording: rec.copyWith(filePath: filePath),
        onProgress: (bytes) {
          _latestProgressBytes[rec.id] = bytes;
          final now = DateTime.now();
          // Evita rebuilds de toda a tela a cada bloco de poucas centenas de KB.
          // Gravação em alta taxa atualizava o provider várias vezes por segundo
          // e competia com o decode/render do vídeo ao vivo.
          final lastUiUpdate = _lastProgressStateAt[rec.id] ?? DateTime.fromMillisecondsSinceEpoch(0);
          if (now.difference(lastUiUpdate) < const Duration(seconds: 2)) return;
          _lastProgressStateAt[rec.id] = now;
          final lastPersist = _lastProgressPersistAt[rec.id] ?? DateTime.fromMillisecondsSinceEpoch(0);
          final persistProgress = now.difference(lastPersist) >= const Duration(seconds: 30);
          if (persistProgress) _lastProgressPersistAt[rec.id] = now;
          _updateRecord(
            rec.id,
            (r) => r.copyWith(bytesWritten: bytes),
            persist: persistProgress,
          );
        },
        onFinished: (error) {
          _activeJobs.remove(rec.id);
          final finalBytes = _latestProgressBytes.remove(rec.id);
          _lastProgressStateAt.remove(rec.id);
          _lastProgressPersistAt.remove(rec.id);
          _updateRecord(
            rec.id,
            (r) => r.copyWith(
              status: error == null ? DvrStatus.completed : DvrStatus.failed,
              errorMessage: error,
              bytesWritten: finalBytes ?? r.bytesWritten,
            ),
          );
          _syncAndroidForegroundService();
        },
      );
      _activeJobs[rec.id] = job;
      await _syncAndroidForegroundService();
      unawaited(job.start());
    } catch (error) {
      _updateRecord(
        rec.id,
        (r) => r.copyWith(
          status: DvrStatus.failed,
          errorMessage: 'Não foi possível iniciar a gravação: $error',
        ),
      );
      await _syncAndroidForegroundService();
    } finally {
      _launchingIds.remove(rec.id);
    }
  }

  Future<Directory> _recordingsDirectory() async {
    final path = await DvrStorageManager.getActiveDvrPath();
    final hasSpace = await DvrStorageManager.hasMinimumFreeSpace(path, minFreeMb: 500);
    if (!hasSpace) {
      throw Exception('Espaço insuficiente no destino DVR (< 500 MB livres).');
    }
    final dir = Directory(path);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<void> _syncAndroidForegroundService() async {
    if (!Platform.isAndroid) return;
    final activeCount = _activeJobs.length;
    try {
      if (activeCount > 0) {
        await _androidServiceChannel.invokeMethod('startForeground', {
          'title': 'Nexo TV DVR Gravando',
          'text': '$activeCount gravação(ões) ativa(s) em qualidade original',
        });
      } else {
        await _androidServiceChannel.invokeMethod('stopForeground');
      }
    } catch (_) {}
  }

  void _updateRecord(
    String id,
    DvrRecording Function(DvrRecording) transform, {
    bool persist = true,
  }) {
    state = state.map((r) => r.id == id ? transform(r) : r).toList();
    if (persist) unawaited(_persist());
  }

  @override
  void dispose() {
    _schedulerTimer?.cancel();
    for (final job in _activeJobs.values) {
      job.stop();
    }
    super.dispose();
  }
}

class _ActiveRecorderJob {
  final DvrRecording recording;
  final ValueChanged<int> onProgress;
  final ValueChanged<String?> onFinished;

  bool _cancelled = false;
  int _bytesWritten = 0;
  http.Client? _http;

  _ActiveRecorderJob({
    required this.recording,
    required this.onProgress,
    required this.onFinished,
  });

  Map<String, String> get _headers => {
        'User-Agent': recording.userAgent ?? 'NexoTV-DVR/1.0',
        if (recording.referrer != null && recording.referrer!.isNotEmpty)
          'Referer': recording.referrer!,
      };

  Future<void> start() async {
    _http = http.Client();
    IOSink? sink;

    try {
      final file = File(recording.filePath!);
      final openedSink = file.openWrite(mode: FileMode.writeOnlyAppend);
      sink = openedSink;
      final isHls = recording.streamUrl.toLowerCase().contains('.m3u8');
      if (isHls) {
        await _recordHlsLoop(openedSink);
      } else {
        await _recordDirectStreamLoop(openedSink);
      }
      await openedSink.flush();
      await openedSink.close();
      onFinished(null);
    } catch (e) {
      try {
        await sink?.flush();
        await sink?.close();
      } catch (_) {}
      if (!_cancelled) {
        onFinished('$e');
      }
    } finally {
      _http?.close();
    }
  }

  /// Gravação nativa de HLS (.m3u8): resolve Master Playlist para a maior taxa de bits
  /// (4K/HDR/Atmos), faz polling contínuo e grava apenas segmentos novos em ordem exata.
  Future<void> _recordHlsLoop(IOSink sink) async {
    Uri playlistUri = Uri.parse(recording.streamUrl);
    final seenSegments = <String>{};
    int lastProgressReport = 0;

    while (!_cancelled && DateTime.now().isBefore(recording.endTime)) {
      final res = await _http!
          .get(playlistUri, headers: _headers)
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) {
        await Future.delayed(const Duration(seconds: 3));
        continue;
      }

      final lines = res.body.split(RegExp(r'\r?\n')).map((l) => l.trim()).toList();

      // Em gravação simultânea com reprodução, evite a variante mais pesada:
      // baixar a qualidade máxima duplicava a banda e podia derrubar o buffer
      // do player em conexões IPTV limitadas. Usa a maior variante até 4,5 Mb/s;
      // se todas forem maiores, usa a menor disponível.
      final selectedVariant = selectDvrHlsVariant(lines);
      if (selectedVariant != null) {
        playlistUri = playlistUri.resolve(selectedVariant);
        continue;
      }

      int targetDurationSec = 4;
      for (final line in lines) {
        if (line.startsWith('#EXT-X-TARGETDURATION:')) {
          targetDurationSec = int.tryParse(line.split(':').last) ?? 4;
        }
      }

      final segments = lines
          .where((l) => l.isNotEmpty && !l.startsWith('#'))
          .map((l) => playlistUri.resolve(l).toString())
          .toList();

      for (final segUrl in segments) {
        if (_cancelled || DateTime.now().isAfter(recording.endTime)) break;
        if (seenSegments.contains(segUrl)) continue;

        try {
          final segRes = await _http!
              .get(Uri.parse(segUrl), headers: _headers)
              .timeout(const Duration(seconds: 15));
          if (segRes.statusCode == 200 && segRes.bodyBytes.isNotEmpty) {
            seenSegments.add(segUrl);
            sink.add(segRes.bodyBytes);
            _bytesWritten += segRes.bodyBytes.length;
            if (_bytesWritten - lastProgressReport >= 256 * 1024) {
              lastProgressReport = _bytesWritten;
              onProgress(_bytesWritten);
            }
          }
        } catch (_) {
          // Tolera perda isolada de segmento sem derrubar a gravação
        }
      }

      // Se a playlist marcou fim de VOD (#EXT-X-ENDLIST), encerra com sucesso
      if (lines.any((l) => l.startsWith('#EXT-X-ENDLIST'))) break;

      await Future.delayed(Duration(seconds: (targetDurationSec / 2).ceil().clamp(2, 6)));
    }
    onProgress(_bytesWritten);
  }

  /// Gravação direta de MPEG-TS / HTTP contínuo com reconexão automática.
  Future<void> _recordDirectStreamLoop(IOSink sink) async {
    int retryDelaySec = 2;
    int lastProgressReport = 0;

    while (!_cancelled && DateTime.now().isBefore(recording.endTime)) {
      try {
        final req = http.Request('GET', Uri.parse(recording.streamUrl));
        req.headers.addAll(_headers);
        final streamed = await _http!.send(req).timeout(const Duration(seconds: 20));
        if (streamed.statusCode != 200) {
          throw Exception('HTTP ${streamed.statusCode}');
        }
        retryDelaySec = 2;

        await for (final chunk in streamed.stream) {
          if (_cancelled || DateTime.now().isAfter(recording.endTime)) break;
          sink.add(chunk);
          _bytesWritten += chunk.length;
          if (_bytesWritten - lastProgressReport >= 512 * 1024) {
            lastProgressReport = _bytesWritten;
            onProgress(_bytesWritten);
          }
        }
      } catch (_) {
        if (_cancelled) break;
        await Future.delayed(Duration(seconds: retryDelaySec));
        retryDelaySec = (retryDelaySec * 2).clamp(2, 15);
      }
    }
    onProgress(_bytesWritten);
  }

  Future<void> stop() async {
    _cancelled = true;
    _http?.close();
  }
}

final dvrControllerProvider =
    StateNotifierProvider<DvrController, List<DvrRecording>>((ref) => DvrController(
          getStartMarginMinutes: () => ref.read(appStateProvider).avSettings.recordingStartMarginMinutes,
          getEndMarginMinutes: () => ref.read(appStateProvider).avSettings.recordingEndMarginMinutes,
        ));
