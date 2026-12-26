import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/download/download_manager.dart';
import '../../core/download/video_download_service.dart';
import '../../core/models/iptv_models.dart';
import '../../core/storage/playlist_repository.dart';
import '../../core/theme/apple_tv_theme.dart';

class VideoDownloadsScreen extends ConsumerWidget {
  final ValueChanged<IptvItem> onPlayDownload;

  const VideoDownloadsScreen({
    super.key,
    required this.onPlayDownload,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(downloadManagerProvider);
    final manager = ref.read(downloadManagerProvider.notifier);
    final active = state.downloads.where((d) => d.isActive).toList();
    final failed = state.downloads.where((d) => d.status == DownloadStatus.failed).toList();
    final completed = state.downloads.where((d) => d.status == DownloadStatus.completed).toList();

    return FocusTraversalGroup(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(48, 54, 48, 56),
        children: [
          Text('Downloads', style: Theme.of(context).textTheme.displayMedium),
          const SizedBox(height: 8),
          const Text(
            'Filmes e episódios concluídos ficam salvos neste aparelho para assistir offline. Um download é processado por vez.',
            style: TextStyle(color: AppleTvColors.textSecondary),
          ),
          const SizedBox(height: 28),
          if (state.downloads.isEmpty)
            _emptyLibrary(context),
          if (active.isNotEmpty) ...[
            Text('Em andamento (${active.length})',
                style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 12),
            for (var i = 0; i < active.length; i++)
              _DownloadTile(
                download: active[i],
                autofocus: i == 0,
                onPause: () => manager.pause(active[i].id),
                onResume: () async {
                  final directory = await _downloadDirectory(ref);
                  if (context.mounted) {
                    manager.resume(active[i].id, directory: directory);
                  }
                },
                onStop: () => manager.stop(active[i].id),
              ),
            const SizedBox(height: 24),
          ],
          if (failed.isNotEmpty) ...[
            Text('Falharam (${failed.length})',
                style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 12),
            for (final task in failed)
              _DownloadTile(
                download: task,
                onRetry: () async {
                  final directory = await _downloadDirectory(ref);
                  manager.retry(task.id, directory: directory);
                },
                onStop: () => manager.stop(task.id),
              ),
            const SizedBox(height: 24),
          ],
          if (completed.isNotEmpty) ...[
            Text('Disponíveis offline (${completed.length})',
                style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 12),
            for (var i = 0; i < completed.length; i++)
              _DownloadTile(
                download: completed[i],
                autofocus: active.isEmpty && failed.isEmpty && i == 0,
                onPlay: () => onPlayDownload(manager.playableItem(completed[i])),
                onDelete: () => manager.deleteCompleted(completed[i].id),
              ),
          ],
        ],
      ),
    );
  }

  Widget _emptyLibrary(BuildContext context) => Container(
        padding: const EdgeInsets.all(30),
        decoration: BoxDecoration(
          color: AppleTvColors.elevatedCard,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppleTvColors.glassBorder),
        ),
        child: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.download_for_offline_outlined, size: 38, color: AppleTvColors.hdrCyan),
            SizedBox(height: 14),
            Text('Sua biblioteca offline está vazia',
                style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
            SizedBox(height: 6),
            Text('Abra um filme ou episódio e escolha “Baixar”. Você poderá pausar ou parar por aqui.',
                style: TextStyle(color: AppleTvColors.textSecondary)),
          ],
        ),
      );

  Future<String> _downloadDirectory(WidgetRef ref) async {
    final settings = ref.read(appStateProvider).avSettings;
    final directory = await VideoDownloadService.resolveDirectory(settings.videoDownloadDirectory);
    return directory.path;
  }
}

class _DownloadTile extends StatelessWidget {
  final ManagedDownload download;
  final bool autofocus;
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final VoidCallback? onStop;
  final VoidCallback? onRetry;
  final VoidCallback? onPlay;
  final VoidCallback? onDelete;

  const _DownloadTile({
    required this.download,
    this.autofocus = false,
    this.onPause,
    this.onResume,
    this.onStop,
    this.onRetry,
    this.onPlay,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final status = switch (download.status) {
      DownloadStatus.queued => 'Na fila',
      DownloadStatus.downloading => download.progress > 0
          ? 'Baixando ${(download.progress * 100).round()}%'
          : 'Conectando…',
      DownloadStatus.paused => 'Pausado • ${(download.progress * 100).round()}%',
      DownloadStatus.completed => 'Disponível offline',
      DownloadStatus.failed => 'Falhou: ${download.error ?? "erro desconhecido"}',
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        color: AppleTvColors.elevatedCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppleTvColors.glassBorder),
      ),
      child: Row(
        children: [
          Container(
            width: 56,
            height: 70,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFF101116),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              download.item.contentType == MediaContentType.series
                  ? Icons.tv_rounded
                  : Icons.movie_rounded,
              color: AppleTvColors.hdrCyan,
              size: 28,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(download.item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 5),
                Text(
                  '${download.item.contentType == MediaContentType.series ? "Série" : "Filme"} • $status',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: download.status == DownloadStatus.failed
                        ? AppleTvColors.liveRed
                        : AppleTvColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
                if (download.status == DownloadStatus.downloading) ...[
                  const SizedBox(height: 10),
                  LinearProgressIndicator(
                    value: download.progress > 0 ? download.progress : null,
                    minHeight: 5,
                    backgroundColor: Colors.white12,
                    color: AppleTvColors.hdrCyan,
                  ),
                ],
                if (download.status == DownloadStatus.completed && download.filePath != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    _fileSize(download.filePath!),
                    style: const TextStyle(color: AppleTvColors.textSecondary, fontSize: 11),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 14),
          if (onPause != null)
            FilledButton.tonalIcon(
              autofocus: autofocus,
              onPressed: onPause,
              icon: const Icon(Icons.pause_rounded),
              label: const Text('Pausar'),
            ),
          if (onResume != null)
            FilledButton.tonalIcon(
              autofocus: autofocus,
              onPressed: onResume,
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Retomar'),
            ),
          if (onRetry != null)
            FilledButton.tonalIcon(
              autofocus: autofocus,
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Tentar'),
            ),
          if (onPlay != null)
            FilledButton.icon(
              autofocus: autofocus,
              onPressed: onPlay,
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Assistir'),
            ),
          if (onStop != null)
            TextButton.icon(
              onPressed: onStop,
              icon: const Icon(Icons.stop_rounded),
              label: const Text('Parar'),
            ),
          if (onDelete != null)
            IconButton(
              tooltip: 'Excluir download',
              onPressed: onDelete,
              icon: const Icon(Icons.delete_outline_rounded, color: Colors.white70),
            ),
        ],
      ),
    );
  }

  static String _fileSize(String path) {
    try {
      final length = File(path).lengthSync();
      if (length >= 1024 * 1024 * 1024) return '${(length / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
      return '${(length / (1024 * 1024)).toStringAsFixed(0)} MB';
    } catch (_) {
      return 'Arquivo local';
    }
  }
}
