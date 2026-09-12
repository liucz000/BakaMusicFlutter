String formatMvQualityLabel(String label, {String? key}) {
  final value = '${key ?? ''} $label'.toLowerCase();
  if (value.contains('自动') ||
      value.contains('自動') ||
      RegExp(r'\b(auto|automatic)\b').hasMatch(value)) {
    return 'AUTO';
  }
  if (RegExp(r'\b(4k|uhd|2160p)\b').hasMatch(value)) {
    return '4K';
  }
  if (RegExp(r'\b1080p\b').hasMatch(value)) {
    return '1080P';
  }
  if (RegExp(r'\b720p\b').hasMatch(value)) return '720P';
  if (RegExp(r'\b480p\b').hasMatch(value)) return '480P';
  if (RegExp(r'\b360p\b').hasMatch(value)) return '360P';
  return label.replaceAllMapped(
    RegExp(r'(\d+)\s*[pP](?![A-Za-z])'),
    (match) => '${match.group(1)}P',
  );
}

String formatMvSpeedLabel(double speed) =>
    '${speed == speed.roundToDouble() ? speed.toInt() : speed}x';
