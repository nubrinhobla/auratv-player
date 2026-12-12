class WatchProgress {
  final String itemId;
  final int positionMs;
  final int durationMs;
  final DateTime updatedAt;
  final bool completed;
  final String contentType; // 'movie', 'series', 'live'
  final String? title;
  final String? posterUrl;
  final String? groupTitle;
  final String? seriesId;
  final String? seriesTitle;
  final int? seasonNumber;
  final int? episodeNumber;
  final String? episodeTitle;
  final String? streamUrl;

  const WatchProgress({
    required this.itemId,
    required this.positionMs,
    required this.durationMs,
    required this.updatedAt,
    this.completed = false,
    this.contentType = 'movie',
    this.title,
    this.posterUrl,
    this.groupTitle,
    this.seriesId,
    this.seriesTitle,
    this.seasonNumber,
    this.episodeNumber,
    this.episodeTitle,
    this.streamUrl,
  });

  double get ratio => durationMs > 0 ? (positionMs / durationMs).clamp(0.0, 1.0) : 0.0;

  bool get isCompleted => completed || (durationMs > 0 && ratio >= 0.94);

  bool get isResumable => !isCompleted && positionMs >= 5000;

  bool get isSeriesEpisode =>
      contentType == 'series' || (seriesId != null && seriesId!.isNotEmpty);

  String get formattedPosition => formatMs(positionMs);
  String get formattedDuration => formatMs(durationMs);

  String get episodeTag {
    if (seasonNumber == null || episodeNumber == null) return '';
    return 'T$seasonNumber E$episodeNumber';
  }

  String get remainingLabel {
    if (isCompleted) return 'Assistido';
    if (durationMs <= 0 || durationMs <= positionMs) {
      return 'Parou em $formattedPosition';
    }
    final remMin = ((durationMs - positionMs) / 60000).ceil();
    if (remMin <= 1) return 'Falta 1 min';
    if (remMin >= 60) {
      final h = remMin ~/ 60;
      final m = remMin % 60;
      return m > 0 ? 'Faltam ${h}h ${m}min' : 'Faltam ${h}h';
    }
    return 'Faltam $remMin min';
  }

  static String formatMs(int ms) {
    if (ms <= 0) return '00:00';
    final totalSec = ms ~/ 1000;
    final h = totalSec ~/ 3600;
    final m = (totalSec % 3600) ~/ 60;
    final s = totalSec % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }

  Map<String, dynamic> toJson() => {
        'itemId': itemId,
        'positionMs': positionMs,
        'durationMs': durationMs,
        'updatedAt': updatedAt.toIso8601String(),
        'completed': completed,
        'contentType': contentType,
        'title': title,
        'posterUrl': posterUrl,
        'groupTitle': groupTitle,
        'seriesId': seriesId,
        'seriesTitle': seriesTitle,
        'seasonNumber': seasonNumber,
        'episodeNumber': episodeNumber,
        'episodeTitle': episodeTitle,
        'streamUrl': streamUrl,
      };

  factory WatchProgress.fromJson(Map<String, dynamic> json) => WatchProgress(
        itemId: json['itemId'] as String,
        positionMs: (json['positionMs'] as num?)?.toInt() ?? 0,
        durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
        updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '') ?? DateTime.now(),
        completed: json['completed'] == true,
        contentType: json['contentType'] as String? ?? 'movie',
        title: json['title'] as String?,
        posterUrl: json['posterUrl'] as String?,
        groupTitle: json['groupTitle'] as String?,
        seriesId: json['seriesId'] as String?,
        seriesTitle: json['seriesTitle'] as String?,
        seasonNumber: (json['seasonNumber'] as num?)?.toInt(),
        episodeNumber: (json['episodeNumber'] as num?)?.toInt(),
        episodeTitle: json['episodeTitle'] as String?,
        streamUrl: json['streamUrl'] as String?,
      );
}

class UserProfile {
  final String id;
  final String name;
  final int colorValue;
  final bool isKids;
  final String? pinCode; // PIN opcional de 4 dígitos
  final List<String> favoriteIds;
  final Map<String, List<String>> favoriteCollections;
  final Map<String, WatchProgress> watchHistory;

  const UserProfile({
    required this.id,
    required this.name,
    required this.colorValue,
    this.isKids = false,
    this.pinCode,
    this.favoriteIds = const [],
    this.favoriteCollections = const {},
    this.watchHistory = const {},
  });

  bool get hasPin => pinCode != null && pinCode!.length == 4;

  UserProfile copyWith({
    String? name,
    int? colorValue,
    bool? isKids,
    String? pinCode,
    List<String>? favoriteIds,
    Map<String, List<String>>? favoriteCollections,
    Map<String, WatchProgress>? watchHistory,
  }) =>
      UserProfile(
        id: id,
        name: name ?? this.name,
        colorValue: colorValue ?? this.colorValue,
        isKids: isKids ?? this.isKids,
        pinCode: pinCode ?? this.pinCode,
        favoriteIds: favoriteIds ?? this.favoriteIds,
        favoriteCollections: favoriteCollections ?? this.favoriteCollections,
        watchHistory: watchHistory ?? this.watchHistory,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'colorValue': colorValue,
        'isKids': isKids,
        'pinCode': pinCode,
        'favoriteIds': favoriteIds,
        'favoriteCollections': favoriteCollections,
        'watchHistory': watchHistory.map((k, v) => MapEntry(k, v.toJson())),
      };

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    final rawHist = json['watchHistory'] as Map? ?? const {};
    final hist = <String, WatchProgress>{};
    for (final entry in rawHist.entries) {
      hist['${entry.key}'] = WatchProgress.fromJson(
        Map<String, dynamic>.from(entry.value as Map),
      );
    }
    return UserProfile(
      id: json['id'] as String,
      name: json['name'] as String,
      colorValue: (json['colorValue'] as num?)?.toInt() ?? 0xFF0A84FF,
      isKids: json['isKids'] == true,
      pinCode: json['pinCode'] as String?,
      favoriteIds: (json['favoriteIds'] as List?)?.cast<String>() ?? const [],
      favoriteCollections: (json['favoriteCollections'] as Map?)?.map(
            (key, value) => MapEntry(
              '$key',
              (value as List?)?.cast<String>() ?? const <String>[],
            ),
          ) ??
          const {},
      watchHistory: hist,
    );
  }
}
