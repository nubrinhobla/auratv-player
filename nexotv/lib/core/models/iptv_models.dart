enum MediaContentType { live, movie, series }

enum DynamicRangeType { sdr, hdr10, hdr10Plus, hlg, dolbyVision }

enum AudioSpatialFormat {
  stereo,
  surround51,
  surround71,
  dolbyDigitalPlus,
  dolbyAtmos,
  dolbyTrueHd,
  dts,
  dtsHdMa,
}

class DrmConfig {
  final String scheme; // widevine, clearkey, playready
  final String licenseUrl;
  final Map<String, String> headers;

  const DrmConfig({
    required this.scheme,
    required this.licenseUrl,
    this.headers = const {},
  });
}

class IptvItem {
  final String id;
  final String title;
  final String streamUrl;
  final String groupTitle;
  final MediaContentType contentType;
  final String? logoUrl;
  final String? backdropUrl;
  final String? tvgId;
  final String? synopsis;
  final String? userAgent;
  final String? referrer;
  final DrmConfig? drm;
  final List<String> qualityBadges; // e.g., ["4K", "Dolby Vision", "Atmos"]
  final int? catchupDays;
  final String? catchupType; // default, append, shift, flussonic, xc
  final String? catchupSource;
  final String? sourceProfileId;
  final int addedTimestamp;
  final List<String> castNames;
  final String? director;
  final double rating;
  final String? seriesId;
  final String? seriesTitle;
  final int? seasonNumber;
  final int? episodeNumber;
  final String? episodeTitle;

  const IptvItem({
    required this.id,
    required this.title,
    required this.streamUrl,
    required this.groupTitle,
    this.contentType = MediaContentType.live,
    this.logoUrl,
    this.backdropUrl,
    this.tvgId,
    this.synopsis,
    this.userAgent,
    this.referrer,
    this.drm,
    this.qualityBadges = const [],
    this.catchupDays,
    this.catchupType,
    this.catchupSource,
    this.sourceProfileId,
    this.addedTimestamp = 0,
    this.castNames = const [],
    this.director,
    this.rating = 0.0,
    this.seriesId,
    this.seriesTitle,
    this.seasonNumber,
    this.episodeNumber,
    this.episodeTitle,
  });

  IptvItem copyWith({
    String? streamUrl,
    String? synopsis,
    String? backdropUrl,
    String? logoUrl,
    List<String>? qualityBadges,
    int? addedTimestamp,
    List<String>? castNames,
    String? director,
    double? rating,
  }) =>
      IptvItem(
        id: id,
        title: title,
        streamUrl: streamUrl ?? this.streamUrl,
        groupTitle: groupTitle,
        contentType: contentType,
        logoUrl: logoUrl ?? this.logoUrl,
        backdropUrl: backdropUrl ?? this.backdropUrl,
        tvgId: tvgId,
        synopsis: synopsis ?? this.synopsis,
        userAgent: userAgent,
        referrer: referrer,
        drm: drm,
        qualityBadges: qualityBadges ?? this.qualityBadges,
        catchupDays: catchupDays,
        catchupType: catchupType,
        catchupSource: catchupSource,
        sourceProfileId: sourceProfileId,
        addedTimestamp: addedTimestamp ?? this.addedTimestamp,
        castNames: castNames ?? this.castNames,
        director: director ?? this.director,
        rating: rating ?? this.rating,
        seriesId: seriesId,
        seriesTitle: seriesTitle,
        seasonNumber: seasonNumber,
        episodeNumber: episodeNumber,
        episodeTitle: episodeTitle,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'streamUrl': streamUrl,
        'groupTitle': groupTitle,
        'contentType': contentType.name,
        'logoUrl': logoUrl,
        'backdropUrl': backdropUrl,
        'tvgId': tvgId,
        'synopsis': synopsis,
        'userAgent': userAgent,
        'referrer': referrer,
        'qualityBadges': qualityBadges,
        'catchupDays': catchupDays,
        'catchupType': catchupType,
        'catchupSource': catchupSource,
        'sourceProfileId': sourceProfileId,
        'addedTimestamp': addedTimestamp,
        'castNames': castNames,
        'director': director,
        'rating': rating,
        'seriesId': seriesId,
        'seriesTitle': seriesTitle,
        'seasonNumber': seasonNumber,
        'episodeNumber': episodeNumber,
        'episodeTitle': episodeTitle,
      };

  factory IptvItem.fromJson(Map<String, dynamic> json) => IptvItem(
        id: json['id'] as String,
        title: json['title'] as String,
        streamUrl: json['streamUrl'] as String,
        groupTitle: json['groupTitle'] as String? ?? 'Geral',
        contentType: MediaContentType.values.firstWhere(
          (e) => e.name == json['contentType'],
          orElse: () => MediaContentType.live,
        ),
        logoUrl: json['logoUrl'] as String?,
        backdropUrl: json['backdropUrl'] as String?,
        tvgId: json['tvgId'] as String?,
        synopsis: json['synopsis'] as String?,
        userAgent: json['userAgent'] as String?,
        referrer: json['referrer'] as String?,
        qualityBadges: (json['qualityBadges'] as List?)?.cast<String>() ?? const [],
        catchupDays: json['catchupDays'] as int?,
        catchupType: json['catchupType'] as String?,
        catchupSource: json['catchupSource'] as String?,
        sourceProfileId: json['sourceProfileId'] as String?,
        addedTimestamp: (json['addedTimestamp'] as num?)?.toInt() ?? 0,
        castNames: (json['castNames'] as List?)?.cast<String>() ?? const [],
        director: json['director'] as String?,
        rating: (json['rating'] as num?)?.toDouble() ?? 0.0,
        seriesId: json['seriesId'] as String?,
        seriesTitle: json['seriesTitle'] as String?,
        seasonNumber: (json['seasonNumber'] as num?)?.toInt(),
        episodeNumber: (json['episodeNumber'] as num?)?.toInt(),
        episodeTitle: json['episodeTitle'] as String?,
      );
}

class EpgProgram {
  final String channelId;
  final String title;
  final String? description;
  final DateTime start;
  final DateTime end;

  const EpgProgram({
    required this.channelId,
    required this.title,
    required this.start,
    required this.end,
    this.description,
  });

  bool isAiringAt(DateTime now) => !now.isBefore(start) && now.isBefore(end);

  double progressAt(DateTime now) {
    final total = end.difference(start).inSeconds;
    if (total <= 0) return 0;
    final elapsed = now.difference(start).inSeconds.clamp(0, total);
    return elapsed / total;
  }
}

class PlaylistProfile {
  final String id;
  final String name;
  final String type; // 'm3u' or 'xtream'
  final String url;
  final String? username;
  final String? password;
  final String? epgUrl;
  final String? lastUpdatedIso;
  final List<String> excludedCategories;

  const PlaylistProfile({
    required this.id,
    required this.name,
    required this.type,
    required this.url,
    this.username,
    this.password,
    this.epgUrl,
    this.lastUpdatedIso,
    this.excludedCategories = const [],
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'type': type,
        'url': url,
        'username': username,
        'password': password,
        'epgUrl': epgUrl,
        'lastUpdatedIso': lastUpdatedIso,
        'excludedCategories': excludedCategories,
      };

  factory PlaylistProfile.fromJson(Map<String, dynamic> json) => PlaylistProfile(
        id: json['id'] as String,
        name: json['name'] as String,
        type: json['type'] as String? ?? 'm3u',
        url: json['url'] as String,
        username: json['username'] as String?,
        password: json['password'] as String?,
        epgUrl: json['epgUrl'] as String?,
        lastUpdatedIso: json['lastUpdatedIso'] as String?,
        excludedCategories: (json['excludedCategories'] as List?)?.cast<String>() ?? const [],
      );
}

class StreamTelemetry {
  final String videoCodec; // HEVC, AV1, H.264, VP9
  final int width;
  final int height;
  final double frameRate;
  final DynamicRangeType dynamicRange;
  final String audioCodec; // E-AC-3 JOC, TrueHD, AC-3, DTS-HD MA, AAC
  final int audioChannels;
  final AudioSpatialFormat spatialFormat;
  final bool passthroughActive;
  final int videoBitrateKbps;
  /// Active libmpv hardware decoder (`no` means software decoding).
  final String videoDecoder;
  final int decoderFrameDrops;

  const StreamTelemetry({
    this.videoCodec = 'HEVC',
    this.width = 0,
    this.height = 0,
    this.frameRate = 0,
    this.dynamicRange = DynamicRangeType.sdr,
    this.audioCodec = 'AAC',
    this.audioChannels = 2,
    this.spatialFormat = AudioSpatialFormat.stereo,
    this.passthroughActive = false,
    this.videoBitrateKbps = 0,
    this.videoDecoder = '—',
    this.decoderFrameDrops = 0,
  });

  String get resolutionLabel {
    if (height >= 2160 || width >= 3840) return '4K UHD';
    if (height >= 1440) return '1440p';
    if (height >= 1080) return '1080p';
    if (height >= 720) return '720p';
    return height > 0 ? '${height}p' : 'Auto';
  }

  String get dynamicRangeLabel => switch (dynamicRange) {
        DynamicRangeType.dolbyVision => 'Dolby Vision',
        DynamicRangeType.hdr10Plus => 'HDR10+',
        DynamicRangeType.hdr10 => 'HDR10',
        DynamicRangeType.hlg => 'HLG',
        DynamicRangeType.sdr => 'SDR',
      };

  String get audioLabel => switch (spatialFormat) {
        AudioSpatialFormat.dolbyAtmos => 'Dolby Atmos',
        AudioSpatialFormat.dolbyTrueHd => 'Dolby TrueHD 7.1',
        AudioSpatialFormat.dtsHdMa => 'DTS-HD MA',
        AudioSpatialFormat.dts => 'DTS 5.1',
        AudioSpatialFormat.dolbyDigitalPlus => 'DD+ 5.1',
        AudioSpatialFormat.surround71 => '7.1 Surround',
        AudioSpatialFormat.surround51 => '5.1 Surround',
        AudioSpatialFormat.stereo => '2.0 Stereo',
      };
}

class MediaTrackOption {
  final String id;
  final String label;
  final String? language;
  final String? codec;
  final int? channels;
  final bool selected;

  const MediaTrackOption({
    required this.id,
    required this.label,
    this.language,
    this.codec,
    this.channels,
    this.selected = false,
  });
}

class PlayerAudioVideoSettings {
  final bool audioPassthrough; // AC-3, E-AC-3, Atmos, TrueHD, DTS, DTS-HD MA
  final bool matchContentFrameRate; // Android TV 14 23.976/24/50/60Hz switching
  final bool preferHardwareDecoding; // D3D11/Vulkan/MediaCodec 4K HEVC/AV1
  final bool enableDolbyVision;
  final bool enableHdrPassthrough;
  final bool useLibmpvFallbackOnAndroid;
  final int bufferDurationMs;
  final bool enableLiveTimeshift; // Gravação automática em buffer para pausar/voltar TV ao vivo
  final int recordingStartMarginMinutes;
  final int recordingEndMarginMinutes;
  final String preferredAudioLanguage;
  final String preferredSubtitleLanguage;
  final String autoUpdateInterval; // 'manual', 'daily', 'weekly', 'monthly'
  final bool bigPictureMode; // Tela cheia, controle remoto prioritário e mouse utilizável
  final String videoDownloadDirectory;

  const PlayerAudioVideoSettings({
    this.audioPassthrough = false,
    this.matchContentFrameRate = true,
    this.preferHardwareDecoding = true,
    this.enableDolbyVision = true,
    this.enableHdrPassthrough = true,
    this.useLibmpvFallbackOnAndroid = false,
    this.bufferDurationMs = 8000,
    this.enableLiveTimeshift = true,
    this.recordingStartMarginMinutes = 1,
    this.recordingEndMarginMinutes = 2,
    this.preferredAudioLanguage = 'Automático',
    this.preferredSubtitleLanguage = 'Desativadas',
    this.autoUpdateInterval = 'manual',
    this.bigPictureMode = false,
    this.videoDownloadDirectory = '',
  });

  PlayerAudioVideoSettings copyWith({
    bool? audioPassthrough,
    bool? matchContentFrameRate,
    bool? preferHardwareDecoding,
    bool? enableDolbyVision,
    bool? enableHdrPassthrough,
    bool? useLibmpvFallbackOnAndroid,
    int? bufferDurationMs,
    bool? enableLiveTimeshift,
    int? recordingStartMarginMinutes,
    int? recordingEndMarginMinutes,
    String? preferredAudioLanguage,
    String? preferredSubtitleLanguage,
    String? autoUpdateInterval,
    bool? bigPictureMode,
    String? videoDownloadDirectory,
  }) =>
      PlayerAudioVideoSettings(
        audioPassthrough: audioPassthrough ?? this.audioPassthrough,
        matchContentFrameRate:
            matchContentFrameRate ?? this.matchContentFrameRate,
        preferHardwareDecoding:
            preferHardwareDecoding ?? this.preferHardwareDecoding,
        enableDolbyVision: enableDolbyVision ?? this.enableDolbyVision,
        enableHdrPassthrough: enableHdrPassthrough ?? this.enableHdrPassthrough,
        useLibmpvFallbackOnAndroid:
            useLibmpvFallbackOnAndroid ?? this.useLibmpvFallbackOnAndroid,
        bufferDurationMs: bufferDurationMs ?? this.bufferDurationMs,
        enableLiveTimeshift: enableLiveTimeshift ?? this.enableLiveTimeshift,
        recordingStartMarginMinutes: recordingStartMarginMinutes ?? this.recordingStartMarginMinutes,
        recordingEndMarginMinutes: recordingEndMarginMinutes ?? this.recordingEndMarginMinutes,
        preferredAudioLanguage: preferredAudioLanguage ?? this.preferredAudioLanguage,
        preferredSubtitleLanguage: preferredSubtitleLanguage ?? this.preferredSubtitleLanguage,
        autoUpdateInterval: autoUpdateInterval ?? this.autoUpdateInterval,
        bigPictureMode: bigPictureMode ?? this.bigPictureMode,
        videoDownloadDirectory: videoDownloadDirectory ?? this.videoDownloadDirectory,
      );

  Map<String, dynamic> toJson() => {
        'audioPassthrough': audioPassthrough,
        'matchContentFrameRate': matchContentFrameRate,
        'preferHardwareDecoding': preferHardwareDecoding,
        'enableDolbyVision': enableDolbyVision,
        'enableHdrPassthrough': enableHdrPassthrough,
        'useLibmpvFallbackOnAndroid': useLibmpvFallbackOnAndroid,
        'bufferDurationMs': bufferDurationMs,
        'enableLiveTimeshift': enableLiveTimeshift,
        'recordingStartMarginMinutes': recordingStartMarginMinutes,
        'recordingEndMarginMinutes': recordingEndMarginMinutes,
        'preferredAudioLanguage': preferredAudioLanguage,
        'preferredSubtitleLanguage': preferredSubtitleLanguage,
        'autoUpdateInterval': autoUpdateInterval,
        'bigPictureMode': bigPictureMode,
        'videoDownloadDirectory': videoDownloadDirectory,
      };

  factory PlayerAudioVideoSettings.fromJson(Map<String, dynamic> json) =>
      PlayerAudioVideoSettings(
        audioPassthrough: json['audioPassthrough'] as bool? ?? false,
        matchContentFrameRate: json['matchContentFrameRate'] as bool? ?? true,
        preferHardwareDecoding: json['preferHardwareDecoding'] as bool? ?? true,
        enableDolbyVision: json['enableDolbyVision'] as bool? ?? true,
        enableHdrPassthrough: json['enableHdrPassthrough'] as bool? ?? true,
        useLibmpvFallbackOnAndroid:
            json['useLibmpvFallbackOnAndroid'] as bool? ?? false,
        bufferDurationMs: json['bufferDurationMs'] as int? ?? 8000,
        enableLiveTimeshift: json['enableLiveTimeshift'] as bool? ?? true,
        recordingStartMarginMinutes: json['recordingStartMarginMinutes'] as int? ?? 1,
        recordingEndMarginMinutes: json['recordingEndMarginMinutes'] as int? ?? 2,
        preferredAudioLanguage: json['preferredAudioLanguage'] as String? ?? 'Automático',
        preferredSubtitleLanguage: json['preferredSubtitleLanguage'] as String? ?? 'Desativadas',
        autoUpdateInterval: json['autoUpdateInterval'] as String? ?? 'manual',
        bigPictureMode: json['bigPictureMode'] as bool? ?? false,
        videoDownloadDirectory: json['videoDownloadDirectory'] as String? ?? '',
      );
}


class SeriesEpisode {
  final String id;
  final int seasonNumber;
  final int episodeNumber;
  final String title;
  final String streamUrl;
  final String? synopsis;
  final String? thumbnailUrl;
  final String? durationLabel;
  final List<String> qualityBadges;

  const SeriesEpisode({
    required this.id,
    required this.seasonNumber,
    required this.episodeNumber,
    required this.title,
    required this.streamUrl,
    this.synopsis,
    this.thumbnailUrl,
    this.durationLabel,
    this.qualityBadges = const [],
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'seasonNumber': seasonNumber,
        'episodeNumber': episodeNumber,
        'title': title,
        'streamUrl': streamUrl,
        'synopsis': synopsis,
        'thumbnailUrl': thumbnailUrl,
        'durationLabel': durationLabel,
        'qualityBadges': qualityBadges,
      };

  factory SeriesEpisode.fromJson(Map<String, dynamic> json) => SeriesEpisode(
        id: '${json['id'] ?? ''}',
        seasonNumber: (json['seasonNumber'] as num?)?.toInt() ?? 1,
        episodeNumber: (json['episodeNumber'] as num?)?.toInt() ?? 1,
        title: json['title'] as String? ?? 'Episódio',
        streamUrl: json['streamUrl'] as String? ?? '',
        synopsis: json['synopsis'] as String?,
        thumbnailUrl: json['thumbnailUrl'] as String?,
        durationLabel: json['durationLabel'] as String?,
        qualityBadges:
            (json['qualityBadges'] as List?)?.cast<String>() ?? const [],
      );

  IptvItem toPlayableItem(
    String showTitle,
    String groupTitle, {
    String? seriesId,
    String? seriesPosterUrl,
  }) =>
      IptvItem(
        id: id,
        title: '$showTitle • T${seasonNumber.toString().padLeft(2, '0')}E${episodeNumber.toString().padLeft(2, '0')} — $title',
        streamUrl: streamUrl,
        groupTitle: groupTitle,
        contentType: MediaContentType.series,
        logoUrl: (thumbnailUrl != null && thumbnailUrl!.isNotEmpty)
            ? thumbnailUrl
            : seriesPosterUrl,
        backdropUrl: seriesPosterUrl ?? thumbnailUrl,
        synopsis: synopsis,
        qualityBadges: qualityBadges,
        seriesId: seriesId,
        seriesTitle: showTitle,
        seasonNumber: seasonNumber,
        episodeNumber: episodeNumber,
        episodeTitle: title,
      );
}

class SeriesSeason {
  final int seasonNumber;
  final String title;
  final List<SeriesEpisode> episodes;

  const SeriesSeason({
    required this.seasonNumber,
    required this.title,
    required this.episodes,
  });

  Map<String, dynamic> toJson() => {
        'seasonNumber': seasonNumber,
        'title': title,
        'episodes': episodes.map((e) => e.toJson()).toList(),
      };

  factory SeriesSeason.fromJson(Map<String, dynamic> json) => SeriesSeason(
        seasonNumber: (json['seasonNumber'] as num?)?.toInt() ?? 1,
        title: json['title'] as String? ?? 'Temporada 1',
        episodes: (json['episodes'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => SeriesEpisode.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class SeriesShow {
  final String id;
  final String title;
  final String groupTitle;
  final String? posterUrl;
  final String? backdropUrl;
  final String? synopsis;
  final String? year;
  final List<String> qualityBadges;
  final List<SeriesSeason> seasons;
  final String? xtreamSeriesId;
  final String? sourceProfileId;
  final int addedTimestamp;
  final List<String> castNames;
  final String? director;
  final double rating;

  const SeriesShow({
    required this.id,
    required this.title,
    required this.groupTitle,
    this.posterUrl,
    this.backdropUrl,
    this.synopsis,
    this.year,
    this.qualityBadges = const [],
    this.seasons = const [],
    this.xtreamSeriesId,
    this.sourceProfileId,
    this.addedTimestamp = 0,
    this.castNames = const [],
    this.director,
    this.rating = 0.0,
  });

  /// Episodes ordered for autoplay, including season transitions.
  List<SeriesEpisode> get episodesInPlaybackOrder {
    final orderedSeasons = [...seasons]
      ..sort((a, b) => a.seasonNumber.compareTo(b.seasonNumber));
    final result = <SeriesEpisode>[];
    for (final season in orderedSeasons) {
      final episodes = [...season.episodes]
        ..sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber));
      result.addAll(episodes);
    }
    return result;
  }

  SeriesShow copyWith({
    List<SeriesSeason>? seasons,
    String? synopsis,
    String? year,
    String? backdropUrl,
    List<String>? castNames,
    String? director,
  }) =>
      SeriesShow(
        id: id,
        title: title,
        groupTitle: groupTitle,
        posterUrl: posterUrl,
        backdropUrl: backdropUrl ?? this.backdropUrl,
        synopsis: synopsis ?? this.synopsis,
        year: year ?? this.year,
        qualityBadges: qualityBadges,
        seasons: seasons ?? this.seasons,
        xtreamSeriesId: xtreamSeriesId,
        sourceProfileId: sourceProfileId,
        addedTimestamp: addedTimestamp,
        castNames: castNames ?? this.castNames,
        director: director ?? this.director,
        rating: rating,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'groupTitle': groupTitle,
        'posterUrl': posterUrl,
        'backdropUrl': backdropUrl,
        'synopsis': synopsis,
        'year': year,
        'qualityBadges': qualityBadges,
        'seasons': seasons.map((s) => s.toJson()).toList(),
        'xtreamSeriesId': xtreamSeriesId,
        'sourceProfileId': sourceProfileId,
        'addedTimestamp': addedTimestamp,
        'castNames': castNames,
        'director': director,
        'rating': rating,
      };

  factory SeriesShow.fromJson(Map<String, dynamic> json) => SeriesShow(
        id: json['id'] as String,
        title: json['title'] as String,
        groupTitle: json['groupTitle'] as String? ?? 'Séries',
        posterUrl: json['posterUrl'] as String?,
        backdropUrl: json['backdropUrl'] as String?,
        synopsis: json['synopsis'] as String?,
        year: json['year'] as String?,
        qualityBadges: (json['qualityBadges'] as List?)?.cast<String>() ?? const [],
        seasons: (json['seasons'] as List? ?? const [])
            .whereType<Map>()
            .map((s) => SeriesSeason.fromJson(Map<String, dynamic>.from(s)))
            .toList(),
        xtreamSeriesId: json['xtreamSeriesId'] as String?,
        sourceProfileId: json['sourceProfileId'] as String?,
        addedTimestamp: (json['addedTimestamp'] as num?)?.toInt() ?? 0,
        castNames: (json['castNames'] as List?)?.cast<String>() ?? const [],
        director: json['director'] as String?,
        rating: (json['rating'] as num?)?.toDouble() ?? 0.0,
      );
}
