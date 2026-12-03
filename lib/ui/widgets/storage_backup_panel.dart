import 'package:flutter/material.dart';
import '../../core/dvr/dvr_storage_manager.dart';
import '../../core/storage/backup_sync_service.dart';
import '../../core/theme/apple_tv_theme.dart';

class StorageAndBackupPanel extends StatefulWidget {
  final VoidCallback onRestored;

  const StorageAndBackupPanel({super.key, required this.onRestored});

  @override
  State<StorageAndBackupPanel> createState() => _StorageAndBackupPanelState();
}

class _StorageAndBackupPanelState extends State<StorageAndBackupPanel> {
  String _activeDvrPath = 'Carregando...';
  List<StorageVolumeInfo> _volumes = const [];
  String? _feedback;

  @override
  void initState() {
    super.initState();
    _refreshVolumes();
  }

  Future<void> _refreshVolumes() async {
    final active = await DvrStorageManager.getActiveDvrPath();
    final vols = await DvrStorageManager.listAvailableVolumes();
    if (mounted) {
      setState(() {
        _activeDvrPath = active;
        _volumes = vols;
      });
    }
  }

  void _setMessage(String msg) {
    if (mounted) setState(() => _feedback = msg);
  }

  void _showCustomPathDialog() {
    final ctrl = TextEditingController(text: _activeDvrPath);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppleTvColors.cinemaSurface,
        title: const Text('Pasta Personalizada para DVR'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            labelText: 'Caminho (ex: D:\\AuraTV_DVR)',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                await DvrStorageManager.setCustomDvrPath(ctrl.text.trim());
                await _refreshVolumes();
                _setMessage('Pasta DVR atualizada com sucesso.');
              } catch (e) {
                _setMessage('Erro ao validar pasta: $e');
              }
            },
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
  }

  void _showCloudSyncDialog({required bool isGist}) {
    final urlOrTokenCtrl = TextEditingController();
    final userOrGistIdCtrl = TextEditingController();
    final passCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppleTvColors.cinemaSurface,
        title: Text(isGist ? 'Sincronizar via GitHub Gist Privado' : 'Sincronizar via WebDAV / NAS'),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: urlOrTokenCtrl,
                obscureText: isGist,
                decoration: InputDecoration(
                  labelText: isGist
                      ? 'GitHub Personal Access Token (escopo gist)'
                      : 'URL completa WebDAV (ex: https://nuvem.com/dav/auratv_backup.json)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: userOrGistIdCtrl,
                decoration: InputDecoration(
                  labelText: isGist
                      ? 'Gist ID (opcional ao enviar; obrigatório ao restaurar)'
                      : 'Usuário WebDAV',
                ),
              ),
              if (!isGist) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: passCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Senha WebDAV'),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          OutlinedButton(
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                final count = isGist
                    ? await BackupSyncService.downloadFromGitHubGist(
                        token: urlOrTokenCtrl.text.trim(),
                        gistId: userOrGistIdCtrl.text.trim(),
                      )
                    : await BackupSyncService.downloadFromWebDav(
                        fileUrl: urlOrTokenCtrl.text.trim(),
                        username: userOrGistIdCtrl.text.trim(),
                        password: passCtrl.text,
                      );
                widget.onRestored();
                _setMessage('Backup restaurado da nuvem ($count blocos aplicados).');
              } catch (e) {
                _setMessage('Erro ao restaurar: $e');
              }
            },
            child: const Text('Restaurar'),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                if (isGist) {
                  final id = await BackupSyncService.uploadToGitHubGist(
                    token: urlOrTokenCtrl.text.trim(),
                    existingGistId: userOrGistIdCtrl.text.trim(),
                  );
                  _setMessage('Backup enviado ao GitHub Gist privado (ID: $id).');
                } else {
                  await BackupSyncService.uploadToWebDav(
                    fileUrl: urlOrTokenCtrl.text.trim(),
                    username: userOrGistIdCtrl.text.trim(),
                    password: passCtrl.text,
                  );
                  _setMessage('Backup enviado ao servidor WebDAV com sucesso.');
                }
              } catch (e) {
                _setMessage('Erro ao enviar backup: $e');
              }
            },
            child: const Text('Enviar Backup'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 32),
        Text('Armazenamento DVR (HD Externo / USB)', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 8),
        Text('Destino atual: $_activeDvrPath', style: const TextStyle(color: AppleTvColors.hdrCyan)),
        const SizedBox(height: 14),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final vol in _volumes)
              ChoiceChip(
                label: Text('${vol.label} (${vol.freeGbLabel})'),
                selected: vol.path == _activeDvrPath,
                onSelected: (_) async {
                  try {
                    await DvrStorageManager.setCustomDvrPath(vol.path);
                    await _refreshVolumes();
                    _setMessage('Destino DVR alterado para ${vol.label}.');
                  } catch (e) {
                    _setMessage('Sem permissão de escrita em ${vol.path}: $e');
                  }
                },
              ),
            OutlinedButton.icon(
              onPressed: _showCustomPathDialog,
              icon: const Icon(Icons.folder_open_rounded, size: 18),
              label: const Text('Definir Pasta Manual'),
            ),
          ],
        ),
        const SizedBox(height: 32),
        Text('Backup & Sincronização na Nuvem', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 8),
        const Text(
          'Transfira suas listas M3U/Xtream/Stalker, perfis com PIN, favoritos e histórico entre Windows e Android TV 14.',
          style: TextStyle(color: AppleTvColors.textSecondary),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            FilledButton.icon(
              onPressed: () async {
                try {
                  final path = await BackupSyncService.exportToLocalFile();
                  _setMessage('Backup exportado em: $path');
                } catch (e) {
                  _setMessage('Erro ao exportar: $e');
                }
              },
              icon: const Icon(Icons.save_alt_rounded),
              label: const Text('Exportar JSON Local'),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                try {
                  final count = await BackupSyncService.importFromLocalFile(
                    '$_activeDvrPath/auratv_backup.json',
                  );
                  widget.onRestored();
                  _setMessage('Backup local restaurado ($count blocos).');
                } catch (e) {
                  _setMessage('Erro ao importar: $e');
                }
              },
              icon: const Icon(Icons.upload_file_rounded),
              label: const Text('Restaurar JSON Local'),
            ),
            OutlinedButton.icon(
              onPressed: () => _showCloudSyncDialog(isGist: false),
              icon: const Icon(Icons.cloud_sync_rounded),
              label: const Text('WebDAV / NAS'),
            ),
            OutlinedButton.icon(
              onPressed: () => _showCloudSyncDialog(isGist: true),
              icon: const Icon(Icons.code_rounded),
              label: const Text('GitHub Gist Privado'),
            ),
          ],
        ),
        if (_feedback != null) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppleTvColors.elevatedCard,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppleTvColors.glassBorder),
            ),
            child: Text(_feedback!, style: const TextStyle(color: AppleTvColors.textPrimary)),
          ),
        ],
      ],
    );
  }
}
