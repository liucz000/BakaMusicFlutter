import 'models.dart';

/// Lightweight UI eligibility; the owning plugin still validates/resolves the MV.
bool hasMusicVideo(Track track) =>
    const [
      'mv',
      'mvId',
      'mvid',
      'mvHash',
      'mvVid',
      'mvCopyrightId',
      'videoId',
      'is_video',
      'bvid',
    ].any((key) {
      final value = track.raw[key];
      return value != null && value != false && value != 0 && value != '';
    });

class VideoQuality {
  const VideoQuality({
    required this.key,
    required this.label,
    this.sizeText = '',
  });
  final String key;
  final String label;
  final String sizeText;

  factory VideoQuality.fromJson(Map<String, dynamic> json) => VideoQuality(
    key: json['key'] as String,
    label: json['label'] as String? ?? json['key'] as String,
    sizeText: json['sizeText'] as String? ?? '',
  );
}

class VideoSource {
  VideoSource.fromJson(this.json)
    : url = json['url'] as String,
      headers = (json['headers'] as Map).cast<String, String>(),
      backupUrls = (json['backupUrls'] as List).cast<String>(),
      quality = json['videoQuality'] as String,
      sizeText = json['sizeText'] as String? ?? '',
      qualities = (json['availableVideoQualities'] as List)
          .map(
            (v) => VideoQuality.fromJson(Map<String, dynamic>.from(v as Map)),
          )
          .toList();

  final Map<String, dynamic> json;
  final String url;
  final Map<String, String> headers;
  final List<String> backupUrls;
  final String quality;
  String get qualityLabel {
    for (final option in qualities) {
      if (option.key == quality) return option.label;
    }
    return quality;
  }

  final String sizeText;
  final List<VideoQuality> qualities;
}
