String formatMvQualityLabel(String label, {String? key}) {
  final value = '${key ?? ''} $label'.toLowerCase();
  if (value.contains('自动') ||
      value.contains('自動') ||
      RegExp(r'\b(auto|automatic)\b').hasMatch(value)) {
    return 'AUTO';
  }
  // Premium names and HDR/HFR distinguish profiles at the same resolution.
  if (label.contains('臻品') || label.contains('杜比')) return label;
  final hfr = RegExp(r'hfr|高帧率|高幀率|(?:^|[^0-9])60\s*(fps|帧|幀)?')
      .hasMatch(value);
  final hdr = value.contains('hdr');
  final suffix = '${hfr ? ' 60' : ''}${hdr ? ' HDR' : ''}';
  if (RegExp(r'4k|uhd|2160p').hasMatch(value)) return '4K$suffix';
  if (value.contains('8k') || value.contains('4320p')) return '8K$suffix';
  if (value.contains('dolby_vision')) return 'Dolby Vision';
  if (value.trim() == 'hdr') return 'HDR';
  if (value.contains('1080p')) {
    return '1080P${value.contains('1080p+') ? '+' : ''}$suffix';
  }
  if (value.contains('720p')) return '720P$suffix';
  if (RegExp(r'\b480p\b').hasMatch(value)) return '480P';
  if (RegExp(r'\b360p\b').hasMatch(value)) return '360P';
  return label.replaceAllMapped(
    RegExp(r'(\d+)\s*[pP](?![A-Za-z])'),
    (match) => '${match.group(1)}P',
  );
}

String formatMvSpeedLabel(double speed) =>
    '${speed == speed.roundToDouble() ? speed.toInt() : speed}x';
