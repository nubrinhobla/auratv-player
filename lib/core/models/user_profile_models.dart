class WatchProgress {
  final String itemId;
  final int positionMs;
  final int durationMs;
  final DateTime updatedAt;

  const WatchProgress({
    required this.itemId,
    required this.positionMs,
    required this.durationMs,
    required this.updatedAt,
  });

  double get ratio => durationMs > 0 ? (positionMs / durationMs).clamp(0.0, 1.0) : 0.0;
  bool get isResumable => positionMs >= 10000 && (durationMs <= 0 || ratio < 0.95);

  Map<String, dynamic> toJson() => {
        'itemId': itemId,
        'positionMs': positionMs,
        'durationMs': durationMs,
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory WatchProgress.fromJson(Map<String, dynamic> json) => WatchProgress(
        itemId: json['itemId'] as String,
        positionMs: (json['positionMs'] as num?)?.toInt() ?? 0,
        durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
        updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '') ?? DateTime.now(),
      );
}

class UserProfile {
  final String id;
  final String name;
  final int colorValue;
  final bool isKids;
  final String? pinCode; // PIN opcional de 4 dígitos
  final List<String> favoriteIds;
  final Map<String, WatchProgress> watchHistory;

  const UserProfile({
    required this.id,
    required this.name,
    required this.colorValue,
    this.isKids = false,
    this.pinCode,
    this.favoriteIds = const [],
    this.watchHistory = const {},
  });

  bool get hasPin => pinCode != null && pinCode!.length == 4;

  UserProfile copyWith({
    String? name,
    int? colorValue,
    bool? isKids,
    String? pinCode,
    List<String>? favoriteIds,
    Map<String, WatchProgress>? watchHistory,
  }) =>
      UserProfile(
        id: id,
        name: name ?? this.name,
        colorValue: colorValue ?? this.colorValue,
        isKids: isKids ?? this.isKids,
        pinCode: pinCode ?? this.pinCode,
        favoriteIds: favoriteIds ?? this.favoriteIds,
        watchHistory: watchHistory ?? this.watchHistory,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'colorValue': colorValue,
        'isKids': isKids,
        'pinCode': pinCode,
        'favoriteIds': favoriteIds,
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
      watchHistory: hist,
    );
  }
}
