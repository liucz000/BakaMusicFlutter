final _automaticQuality = RegExp(r'\b(auto|automatic)\b');
final _highFrameRateQuality = RegExp(
  r'hfr|高帧率|高幀率|(?:^|[^0-9])60\s*(fps|帧|幀)?',
);
final _ultraHdQuality = RegExp(r'4k|uhd|2160p');
final _sd480Quality = RegExp(r'\b480p\b');
final _sd360Quality = RegExp(r'\b360p\b');
final _resolutionQuality = RegExp(r'(\d+)\s*[pP](?![A-Za-z])');

String formatMvQualityLabel(String label, {String? key}) {
  final value = '${key ?? ''} $label'.toLowerCase();
  if (value.contains('自动') ||
      value.contains('自動') ||
      _automaticQuality.hasMatch(value)) {
    return 'AUTO';
  }
  // Premium names and HDR/HFR distinguish profiles at the same resolution.
  if (label.contains('臻品') || label.contains('杜比')) return label;
  final hfr = _highFrameRateQuality.hasMatch(value);
  final hdr = value.contains('hdr');
  final suffix = '${hfr ? ' 60' : ''}${hdr ? ' HDR' : ''}';
  if (_ultraHdQuality.hasMatch(value)) return '4K$suffix';
  if (value.contains('8k') || value.contains('4320p')) return '8K$suffix';
  if (value.contains('dolby_vision')) return 'Dolby Vision';
  if (value.trim() == 'hdr') return 'HDR';
  if (value.contains('1080p')) {
    return '1080P${value.contains('1080p+') ? '+' : ''}$suffix';
  }
  if (value.contains('720p')) return '720P$suffix';
  if (_sd480Quality.hasMatch(value)) return '480P';
  if (_sd360Quality.hasMatch(value)) return '360P';
  return label.replaceAllMapped(
    _resolutionQuality,
    (match) => '${match.group(1)}P',
  );
}

String formatMvSpeedLabel(double speed) =>
    '${speed == speed.roundToDouble() ? speed.toInt() : speed}x';
