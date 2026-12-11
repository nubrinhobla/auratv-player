import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/iptv_models.dart';
import 'video_download_service.dart';

enum DownloadStatus { queued, downloading, paused, completed, failed }

class ManagedDownload {
  final String id;
  final IptvItem item;
  final DownloadStatus status;
  final double progress;
  final String? filePath;
  final String? error;
  final DateTime createdAt;

  const ManagedDownload({
    required this.id,
    required this.item,
    required this.status,
    required this.progress,
    required this.createdAt,
    this.filePath,
    this.error,
  });

  bool get isActive => status == DownloadStatus.queued ||
      status == DownloadStatus.downloading || status == DownloadStatus.paused;

  ManagedDownload copyWith({
    DownloadStatus? status,
    double? progress,
    String? filePath,
    String? error,
    bool clearError = false,
  }) =>
      ManagedDownload(
        id: id,
        item: item,
        status: status ?? this.status,
        progress: progress ?? this.progress,
        createdAt: createdAt,
        filePath: filePath ?? this.filePath,
        error: clearError ? null : (error ?? this.error),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'item': item.toJson(),
        'status': status.name,
        'progress': progress,
        'filePath': filePath,
        'createdAt': createdAt.toIso8601String(),
      };

  factory ManagedDownload.fromJson(Map<String, dynamic> json) => ManagedDownload(
        id: json['id'] as String,
        item: IptvItem.fromJson(Map<String, dynamic>.from(json['item'] as Map)),
        status: DownloadStatus.values.firstWhere(
          (value) => value.name == json['status'],
          orElse: () => DownloadStatus.completed,
        ),
        progress: (json['progress'] as num?)?.toDouble() ?? 1,
        filePath: json['filePath'] as String?,
        createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
      );
}

class DownloadManagerState {
  final List<ManagedDownload> downloads;

  const DownloadManagerState({this.downloads = const []});

  DownloadManagerState copyWith({List<ManagedDownload>? downloads}) =>
      DownloadManagerState(downloads: downloads ?? this.downloads);
}

class DownloadManagerNotifier extends StateNotifier<DownloadManagerState> {
  static const _storageKey = 'nexotv_completed_video_downloads_v1';

  final Map<String, DownloadTaskControl> _controls = {};
  final Map<String, DateTime> _lastProgressUpdate = {};
  final List<String> _queue = [];
  late final Future<void> _ready;
  bool _queueRunning = false;

  DownloadManagerNotifier() : super(const DownloadManagerState()) {
    _ready = _loadCompleted();
  }

  Future<void> _loadCompleted() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final records = (jsonDecode(raw) as List)
          .map((value) => ManagedDownload.fromJson(Map<String, dynamic>.from(value as Map)))
          .where((record) => record.status == DownloadStatus.completed &&
              record.filePath != null && File(record.filePath!).existsSync())
          .toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      if (mounted) state = DownloadManagerState(downloads: records);
      if (mounted && records.length != (jsonDecode(raw) as List).length) {
        await _persistCompleted();
      }
    } catch (_) {
      await prefs.remove(_storageKey);
    }
  }

  Future<String> enqueue(IptvItem item, {required String directory}) async {
    await _ready;
    final existing = state.downloads.where((entry) => entry.item.id == item.id).firstOrNull;
    if (existing != null) {
      if (existing.status == DownloadStatus.failed) {
        await retry(existing.id, directory: directory);
      }
      return existing.id;
    }

    final now = DateTime.now();
    final id = '${item.id}_${now.microsecondsSinceEpoch}';
    final task = ManagedDownload(
      id: id,
      item: item,
      status: DownloadStatus.queued,
      progress: 0,
      createdAt: now,
    );
    state = state.copyWith(downloads: [...state.downloads, task]);
    _queue.add(id);
    unawaited(_runQueue(directory));
    return id;
  }

  Future<void> _runQueue(String directory) async {
    if (_queueRunning) return;
    _queueRunning = true;
    try {
      while (_queue.isNotEmpty) {
        final id = _queue.removeAt(0);
        final task = _find(id);
        if (task == null || task.status != DownloadStatus.queued) continue;
        final control = DownloadTaskControl();
        _controls[id] = control;
        _replace(task.copyWith(status: DownloadStatus.downloading, clearError: true));
        try {
          final file = await VideoDownloadService.download(
            task.item,
            directory: directory,
            control: control,
            onProgress: (progress) {
              if (!mounted || control.isCancelled) return;
              final now = DateTime.now();
              final previous = _lastProgressUpdate[id];
              final current = _find(id);
              if (current != null &&
                  (previous == null ||
                      now.difference(previous) >= const Duration(milliseconds: 400) ||
                      progress >= 1)) {
                _lastProgressUpdate[id] = now;
                _replace(current.copyWith(progress: progress));
              }
            },
          );
          if (!mounted || control.isCancelled) {
            if (await file.exists()) await file.delete();
            continue;
          }
          final current = _find(id);
          if (current == null) {
            if (await file.exists()) await file.delete();
            continue;
          }
          _replace(current.copyWith(
            status: DownloadStatus.completed,
            progress: 1,
            filePath: file.path,
            clearError: true,
          ));
          await _persistCompleted();
        } on DownloadCancelledException {
          // stop() removes the task and its partial file.
        } catch (error) {
          if (!mounted || control.isCancelled) continue;
          final current = _find(id);
          if (current != null) {
            _replace(current.copyWith(status: DownloadStatus.failed, error: error.toString()));
          }
        } finally {
          _controls.remove(id);
          _lastProgressUpdate.remove(id);
        }
      }
    } finally {
      _queueRunning = false;
      if (_queue.isNotEmpty && mounted) unawaited(_runQueue(directory));
    }
  }

  void pause(String id) {
    final task = _find(id);
    if (task == null || !task.isActive || task.status == DownloadStatus.paused) return;
    if (task.status == DownloadStatus.queued) _queue.remove(id);
    _controls[id]?.pause();
    _replace(task.copyWith(status: DownloadStatus.paused));
  }

  void resume(String id, {required String directory}) {
    final task = _find(id);
    if (task == null || task.status != DownloadStatus.paused) return;
    final control = _controls[id];
    if (control != null) {
      control.resume();
      _replace(task.copyWith(status: DownloadStatus.downloading));
    } else {
      _replace(task.copyWith(status: DownloadStatus.queued));
      _queue.add(id);
      unawaited(_runQueue(directory));
    }
  }

  Future<void> retry(String id, {String? directory}) async {
    final task = _find(id);
    if (task == null || task.status != DownloadStatus.failed || directory == null) return;
    _replace(task.copyWith(status: DownloadStatus.queued, progress: 0, clearError: true));
    _queue.add(id);
    unawaited(_runQueue(directory));
  }

  Future<void> stop(String id) async {
    _queue.remove(id);
    _controls[id]?.cancel();
    _controls.remove(id);
    final task = _find(id);
    if (task == null) return;
    state = state.copyWith(downloads: state.downloads.where((entry) => entry.id != id).toList());
    if (task.status == DownloadStatus.completed && task.filePath != null) {
      final file = File(task.filePath!);
      if (await file.exists()) await file.delete();
      await _persistCompleted();
    }
  }

  Future<void> deleteCompleted(String id) async {
    final task = _find(id);
    if (task == null || task.status != DownloadStatus.completed) return;
    state = state.copyWith(downloads: state.downloads.where((entry) => entry.id != id).toList());
    if (task.filePath != null) {
      final file = File(task.filePath!);
      if (await file.exists()) await file.delete();
    }
    await _persistCompleted();
  }

  IptvItem playableItem(ManagedDownload download) {
    final path = download.filePath;
    if (download.status != DownloadStatus.completed || path == null) {
      throw StateError('Este vídeo ainda não está disponível offline.');
    }
    return download.item.copyWith(streamUrl: Uri.file(path, windows: Platform.isWindows).toString());
  }

  ManagedDownload? _find(String id) =>
      state.downloads.where((entry) => entry.id == id).firstOrNull;

  void _replace(ManagedDownload updated) {
    if (!mounted) return;
    state = state.copyWith(
      downloads: [
        for (final entry in state.downloads)
          if (entry.id == updated.id) updated else entry,
      ],
    );
  }

  @override
  void dispose() {
    for (final control in _controls.values) {
      control.cancel();
    }
    _controls.clear();
    super.dispose();
  }

  Future<void> _persistCompleted() async {
    final prefs = await SharedPreferences.getInstance();
    final completed = state.downloads
        .where((entry) => entry.status == DownloadStatus.completed && entry.filePath != null)
        .map((entry) => entry.toJson())
        .toList();
    await prefs.setString(_storageKey, jsonEncode(completed));
  }
}

final downloadManagerProvider =
    StateNotifierProvider<DownloadManagerNotifier, DownloadManagerState>(
  (ref) => DownloadManagerNotifier(),
);
