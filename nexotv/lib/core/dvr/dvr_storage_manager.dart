import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class StorageVolumeInfo {
  final String label;
  final String path;
  final int freeBytes;
  final int totalBytes;
  final bool isExternal;

  const StorageVolumeInfo({
    required this.label,
    required this.path,
    required this.freeBytes,
    required this.totalBytes,
    required this.isExternal,
  });

  String get freeGbLabel =>
      freeBytes > 0 ? '${(freeBytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB livres' : 'Disponível';
}

/// Gerencia a pasta de destino das gravações DVR no Windows (C:, D:, HDs externos)
/// e no Android TV 14 (armazenamento interno + pendrives/HDs USB via Scoped Storage).
class DvrStorageManager {
  static const _customPathKey = 'nexotv_dvr_custom_dir_v1';
  static const _channel = MethodChannel('auratv/storage');

  static Future<String> getActiveDvrPath() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_customPathKey);
    if (saved != null && saved.trim().isNotEmpty) {
      final dir = Directory(saved.trim());
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir.path;
    }
    final base = await getApplicationDocumentsDirectory();
    final defaultDir = Directory('${base.path}${Platform.pathSeparator}Nexo TV_Recordings');
    if (!await defaultDir.exists()) {
      await defaultDir.create(recursive: true);
    }
    return defaultDir.path;
  }

  static Future<void> setCustomDvrPath(String path) async {
    final dir = Directory(path.trim());
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    // Testa permissão de escrita antes de confirmar
    final probe = File('${dir.path}${Platform.pathSeparator}.nexotv_write_test');
    await probe.writeAsString('ok');
    await probe.delete();

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_customPathKey, dir.path);
  }

  static Future<List<StorageVolumeInfo>> listAvailableVolumes() async {
    if (Platform.isAndroid) {
      try {
        final raw = await _channel.invokeMethod<List>('listVolumes');
        if (raw != null && raw.isNotEmpty) {
          return raw.map((e) {
            final m = Map<String, dynamic>.from(e as Map);
            return StorageVolumeInfo(
              label: m['label'] as String? ?? 'Armazenamento',
              path: m['path'] as String,
              freeBytes: (m['freeBytes'] as num?)?.toInt() ?? 0,
              totalBytes: (m['totalBytes'] as num?)?.toInt() ?? 0,
              isExternal: m['isExternal'] == true,
            );
          }).toList();
        }
      } catch (_) {}
    }

    final volumes = <StorageVolumeInfo>[];
    final defaultPath = await getActiveDvrPath();
    volumes.add(
      StorageVolumeInfo(
        label: Platform.isWindows ? 'Pasta Padrão (Documentos)' : 'Armazenamento Interno',
        path: defaultPath,
        freeBytes: 0,
        totalBytes: 0,
        isExternal: false,
      ),
    );

    if (Platform.isWindows) {
      // Detecta unidades montadas (D:\ até Z:\) no Windows para HDs externos e partições
      for (int code = 68; code <= 90; code++) {
        final letter = String.fromCharCode(code);
        final root = Directory('$letter:\\');
        if (await root.exists()) {
          volumes.add(
            StorageVolumeInfo(
              label: 'Unidade $letter: (HD / USB)',
              path: '$letter:\\Nexo TV_Recordings',
              freeBytes: 0,
              totalBytes: 0,
              isExternal: true,
            ),
          );
        }
      }
    }
    return volumes;
  }

  /// Verifica se há pelo menos [minFreeMb] disponíveis antes/durante gravação DVR.
  static Future<bool> hasMinimumFreeSpace(String dirPath, {int minFreeMb = 500}) async {
    if (Platform.isAndroid) {
      try {
        final freeBytes = await _channel.invokeMethod<int>('getFreeBytes', {'path': dirPath});
        return freeBytes != null && freeBytes >= minFreeMb * 1024 * 1024;
      } catch (_) {
        // Não inicie uma gravação se o espaço não pôde ser verificado.
        return false;
      }
    }
    if (Platform.isWindows) {
      final drive = RegExp(r'^([A-Za-z]:)')
          .firstMatch(Directory(dirPath).absolute.path)
          ?.group(1);
      if (drive == null) return false;
      try {
        final driveRoot = '$drive\\';
        final result = await Process.run(
          'powershell.exe',
          [
            '-NoProfile',
            '-NonInteractive',
            '-Command',
            '[System.IO.DriveInfo]::new("$driveRoot").AvailableFreeSpace',
          ],
        ).timeout(const Duration(seconds: 5));
        final freeBytes = int.tryParse('${result.stdout}'.trim());
        return result.exitCode == 0 &&
            freeBytes != null &&
            freeBytes >= minFreeMb * 1024 * 1024;
      } catch (_) {
        return false;
      }
    }
    return true;
  }
}
