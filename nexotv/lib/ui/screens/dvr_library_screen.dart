import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../core/dvr/dvr_models.dart';
import '../../core/dvr/dvr_recording_service.dart';
import '../../core/models/iptv_models.dart';
import '../../core/theme/apple_tv_theme.dart';

class DvrLibraryScreen extends ConsumerWidget {
  final ValueChanged<IptvItem> onPlayRecording;

  const DvrLibraryScreen({super.key, required this.onPlayRecording});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recordings = ref.watch(dvrControllerProvider);
    final active = recordings.where((r) => r.status == DvrStatus.recording).toList();
    final scheduled = recordings.where((r) => r.status == DvrStatus.scheduled).toList();
    final completed = recordings.where((r) => r.status == DvrStatus.completed).toList();
    final fmt = DateFormat('dd/MM HH:mm');

    return FocusTraversalGroup(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(48, 56, 48, 56),
        children: [
          Text('Gravações (DVR)', style: Theme.of(context).textTheme.displayMedium),
          const SizedBox(height: 8),
          const Text(
            'Gravação nativa em qualidade original (4K, HDR, 5.1/7.1/Atmos) sem recodificação. Agende pelo Guia EPG ou grave ao vivo direto do player.',
            style: TextStyle(color: AppleTvColors.textSecondary),
          ),
          const SizedBox(height: 28),
          if (recordings.isEmpty)
            Container(
              padding: const EdgeInsets.all(32),
              decoration: BoxDecoration(
                color: AppleTvColors.elevatedCard,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppleTvColors.glassBorder),
              ),
              child: const Text(
                'Nenhuma gravação ainda. Abra qualquer canal e pressione REC no player, ou selecione um programa futuro no Guia EPG para agendar.',
                style: TextStyle(color: AppleTvColors.textSecondary, fontSize: 15),
              ),
            ),
          if (active.isNotEmpty) ...[
            Text('Gravando Agora (${active.length})',
                style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 12),
            for (int i = 0; i < active.length; i++)
              _DvrTile(
                rec: active[i],
                subtitle:
                    '${active[i].channelTitle} • ${active[i].formattedSize} gravados • até ${fmt.format(active[i].endTime)}',
                leadingColor: AppleTvColors.liveRed,
                leadingIcon: Icons.fiber_manual_record_rounded,
                action: FilledButton.tonalIcon(
                  autofocus: i == 0,
                  onPressed: () =>
                      ref.read(dvrControllerProvider.notifier).stopRecording(active[i].id),
                  icon: const Icon(Icons.stop_rounded),
                  label: const Text('Parar'),
                ),
              ),
            const SizedBox(height: 24),
          ],
          if (scheduled.isNotEmpty) ...[
            Text('Agendadas (${scheduled.length})',
                style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 12),
            for (final rec in scheduled)
              _DvrTile(
                rec: rec,
                subtitle:
                    '${rec.channelTitle} • ${fmt.format(rec.startTime)} – ${fmt.format(rec.endTime)}',
                leadingColor: AppleTvColors.accentPurple,
                leadingIcon: Icons.schedule_rounded,
                action: TextButton(
                  onPressed: () =>
                      ref.read(dvrControllerProvider.notifier).deleteRecording(rec.id),
                  child: const Text('Cancelar'),
                ),
              ),
            const SizedBox(height: 24),
          ],
          if (completed.isNotEmpty) ...[
            Text('Biblioteca Gravada (${completed.length})',
                style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 12),
            for (int i = 0; i < completed.length; i++)
              _DvrTile(
                rec: completed[i],
                subtitle:
                    '${completed[i].channelTitle} • ${fmt.format(completed[i].startTime)} • ${completed[i].formattedSize}',
                leadingColor: AppleTvColors.hdrCyan,
                leadingIcon: Icons.video_file_rounded,
                action: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FilledButton.icon(
                      autofocus: active.isEmpty && i == 0,
                      onPressed: completed[i].filePath == null
                          ? null
                          : () => onPlayRecording(
                                IptvItem(
                                  id: completed[i].id,
                                  title: completed[i].programTitle,
                                  streamUrl: completed[i].filePath!,
                                  groupTitle: 'DVR • ${completed[i].channelTitle}',
                                  contentType: MediaContentType.movie,
                                  qualityBadges: const ['DVR Original'],
                                ),
                              ),
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text('Assistir'),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: 'Excluir gravação',
                      onPressed: () =>
                          ref.read(dvrControllerProvider.notifier).deleteRecording(completed[i].id),
                      icon: const Icon(Icons.delete_outline_rounded, color: Colors.white70),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _DvrTile extends StatelessWidget {
  final DvrRecording rec;
  final String subtitle;
  final Color leadingColor;
  final IconData leadingIcon;
  final Widget action;

  const _DvrTile({
    required this.rec,
    required this.subtitle,
    required this.leadingColor,
    required this.leadingIcon,
    required this.action,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      decoration: BoxDecoration(
        color: AppleTvColors.elevatedCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppleTvColors.glassBorder),
      ),
      child: Row(
        children: [
          Icon(leadingIcon, color: leadingColor, size: 28),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  rec.programTitle,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: const TextStyle(color: AppleTvColors.textSecondary, fontSize: 13),
                ),
              ],
            ),
          ),
          action,
        ],
      ),
    );
  }
}
