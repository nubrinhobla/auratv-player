enum DvrStatus { scheduled, recording, completed, failed, cancelled }

class DvrRecording {
  final String id;
  final String channelId;
  final String channelTitle;
  final String programTitle;
  final String streamUrl;
  final String? userAgent;
  final String? referrer;
  final DateTime startTime;
  final DateTime endTime;
  final String? filePath;
  final int bytesWritten;
  final DvrStatus status;
  final String? errorMessage;

  const DvrRecording({
    required this.id,
    required this.channelId,
    required this.channelTitle,
    required this.programTitle,
    required this.streamUrl,
    required this.startTime,
    required this.endTime,
    this.userAgent,
    this.referrer,
    this.filePath,
    this.bytesWritten = 0,
    this.status = DvrStatus.scheduled,
    this.errorMessage,
  });

  String get formattedSize {
    if (bytesWritten >= 1024 * 1024 * 1024) {
      return '${(bytesWritten / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    return '${(bytesWritten / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  DvrRecording copyWith({
    String? filePath,
    int? bytesWritten,
    DvrStatus? status,
    String? errorMessage,
    DateTime? endTime,
  }) =>
      DvrRecording(
        id: id,
        channelId: channelId,
        channelTitle: channelTitle,
        programTitle: programTitle,
        streamUrl: streamUrl,
        userAgent: userAgent,
        referrer: referrer,
        startTime: startTime,
        endTime: endTime ?? this.endTime,
        filePath: filePath ?? this.filePath,
        bytesWritten: bytesWritten ?? this.bytesWritten,
        status: status ?? this.status,
        errorMessage: errorMessage,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'channelId': channelId,
        'channelTitle': channelTitle,
        'programTitle': programTitle,
        'streamUrl': streamUrl,
        'userAgent': userAgent,
        'referrer': referrer,
        'startTime': startTime.toIso8601String(),
        'endTime': endTime.toIso8601String(),
        'filePath': filePath,
        'bytesWritten': bytesWritten,
        'status': status.name,
        'errorMessage': errorMessage,
      };

  factory DvrRecording.fromJson(Map<String, dynamic> json) => DvrRecording(
        id: json['id'] as String,
        channelId: json['channelId'] as String,
        channelTitle: json['channelTitle'] as String,
        programTitle: json['programTitle'] as String,
        streamUrl: json['streamUrl'] as String,
        userAgent: json['userAgent'] as String?,
        referrer: json['referrer'] as String?,
        startTime: DateTime.parse(json['startTime'] as String),
        endTime: DateTime.parse(json['endTime'] as String),
        filePath: json['filePath'] as String?,
        bytesWritten: (json['bytesWritten'] as num?)?.toInt() ?? 0,
        status: DvrStatus.values.firstWhere(
          (e) => e.name == json['status'],
          orElse: () => DvrStatus.completed,
        ),
        errorMessage: json['errorMessage'] as String?,
      );
}
