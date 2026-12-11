import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../dvr/dvr_storage_manager.dart';

/// Serviço de Backup e Sincronização Completa do Nexo TV:
/// Exporta e restaura listas IPTV (M3U/Xtream/Stalker), perfis com PIN, favoritos,
/// histórico "Continuar Assistindo" e configurações de EPG/DVR via:
/// 1. Arquivo local / HD externo (`nexotv_backup.json`)
/// 2. WebDAV (Nextcloud, Koofr, pCloud, NAS Synology/TrueNAS)
/// 3. GitHub Gist privado (sincronização gratuita entre Windows e Android TV 14)
class BackupSyncService {
  static const _keysToBackup = [
    'nexotv_profiles_v1',
    'nexotv_users_v1',
    'nexotv_active_user_v1',
    'nexotv_epg_url_v1',
    'nexotv_dvr_custom_dir_v1',
  ];

  static Future<String> createBackupJson() async {
    final prefs = await SharedPreferences.getInstance();
    final data = <String, dynamic>{};
    for (final k in _keysToBackup) {
      final v = prefs.getString(k);
      if (v != null) data[k] = v;
    }
    final envelope = {
      'app': 'Nexo TV',
      'schemaVersion': 1,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'data': data,
    };
    return const JsonEncoder.withIndent('  ').convert(envelope);
  }

  static Future<int> restoreFromBackupJson(String rawJson) async {
    final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
    final data = Map<String, dynamic>.from(decoded['data'] as Map);
    final prefs = await SharedPreferences.getInstance();
    int restoredKeys = 0;
    for (final k in _keysToBackup) {
      final v = data[k];
      if (v is String) {
        await prefs.setString(k, v);
        restoredKeys++;
      }
    }
    return restoredKeys;
  }

  static Future<String> exportToLocalFile({String? customDirectory}) async {
    final dirPath = customDirectory ?? await DvrStorageManager.getActiveDvrPath();
    final file = File('$dirPath${Platform.pathSeparator}nexotv_backup.json');
    final payload = await createBackupJson();
    await file.writeAsString(payload, flush: true);
    return file.path;
  }

  static Future<int> importFromLocalFile(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw Exception('Arquivo de backup não encontrado em $filePath');
    }
    final raw = await file.readAsString();
    return restoreFromBackupJson(raw);
  }

  /// Envia backup para um servidor WebDAV (PUT).
  static Future<void> uploadToWebDav({
    required String fileUrl,
    required String username,
    required String password,
  }) async {
    final payload = await createBackupJson();
    final auth = base64Encode(utf8.encode('$username:$password'));
    final res = await http
        .put(
          Uri.parse(fileUrl),
          headers: {
            'Authorization': 'Basic $auth',
            'Content-Type': 'application/json; charset=utf-8',
          },
          body: payload,
        )
        .timeout(const Duration(seconds: 25));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('WebDAV retornou HTTP ${res.statusCode}');
    }
  }

  /// Restaura backup de um servidor WebDAV (GET).
  static Future<int> downloadFromWebDav({
    required String fileUrl,
    required String username,
    required String password,
  }) async {
    final auth = base64Encode(utf8.encode('$username:$password'));
    final res = await http
        .get(
          Uri.parse(fileUrl),
          headers: {'Authorization': 'Basic $auth'},
        )
        .timeout(const Duration(seconds: 25));
    if (res.statusCode != 200) {
      throw Exception('Falha ao baixar do WebDAV (HTTP ${res.statusCode})');
    }
    return restoreFromBackupJson(res.body);
  }

  /// Cria ou atualiza um GitHub Gist privado com o backup do Nexo TV.
  static Future<String> uploadToGitHubGist({
    required String token,
    String? existingGistId,
  }) async {
    final payload = await createBackupJson();
    final body = jsonEncode({
      'description': 'Nexo TV Cloud Backup (Listas, Perfis e Favoritos)',
      'public': false,
      'files': {
        'nexotv_backup.json': {'content': payload},
      },
    });

    final headers = {
      'Authorization': 'Bearer $token',
      'Accept': 'application/vnd.github+json',
      'Content-Type': 'application/json',
    };

    final res = existingGistId != null && existingGistId.trim().isNotEmpty
        ? await http.patch(
            Uri.parse('https://api.github.com/gists/${existingGistId.trim()}'),
            headers: headers,
            body: body,
          )
        : await http.post(
            Uri.parse('https://api.github.com/gists'),
            headers: headers,
            body: body,
          );

    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('GitHub Gist retornou HTTP ${res.statusCode}');
    }
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    return '${decoded['id']}';
  }

  /// Restaura backup a partir de um GitHub Gist privado.
  static Future<int> downloadFromGitHubGist({
    required String token,
    required String gistId,
  }) async {
    final res = await http.get(
      Uri.parse('https://api.github.com/gists/${gistId.trim()}'),
      headers: {
        'Authorization': 'Bearer $token',
        'Accept': 'application/vnd.github+json',
      },
    );
    if (res.statusCode != 200) {
      throw Exception('Falha ao ler Gist (HTTP ${res.statusCode})');
    }
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    final files = decoded['files'] as Map<String, dynamic>;
    final content = (files['nexotv_backup.json'] as Map?)?['content'] as String?;
    if (content == null) {
      throw Exception('Arquivo nexotv_backup.json não encontrado no Gist.');
    }
    return restoreFromBackupJson(content);
  }
}
