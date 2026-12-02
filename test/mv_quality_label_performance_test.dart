import 'package:baka_music/features/mv/mv_labels.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

String _reference(String label, {String? key}) {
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

void main() {
  const labels = [
    '',
    'auto',
    'automatic',
    'AUTOMATIC',
    '自动',
    '自動',
    '臻品视听',
    '臻品',
    '1080p+',
    '1080p 60fps HDR',
    '720p60',
    '480p',
    '360p',
    '4k',
    '2160p',
    '8k',
    '4320p',
    'dolby_vision',
    'hdr',
    '540 p',
    'unknown',
    '160fps',
    '60帧',
    '高帧率',
    '1080p_60',
    'audio480px',
  ];
  const keys = <String?>[
    null,
    '',
    'auto',
    '4k_hfr',
    '1080p_hdr',
    '720p60',
    'unknown',
  ];
  test('quality labels preserve all original precedence and formatting', () {
    for (final label in labels) {
      for (final key in keys) {
        expect(
          formatMvQualityLabel(label, key: key),
          _reference(label, key: key),
          reason: '$key / $label',
        );
      }
    }
  });
  test('quality label host benchmark', () {
    int measure(String Function(String, {String? key}) format) {
      final watch = Stopwatch()..start();
      var length = 0;
      for (var i = 0; i < 50000; i++) {
        length += format(
          labels[i % labels.length],
          key: keys[i % keys.length],
        ).length;
      }
      watch.stop();
      expect(length, greaterThan(0));
      return watch.elapsedMicroseconds;
    }

    measure(_reference);
    measure(formatMvQualityLabel);
    final before = <int>[], after = <int>[];
    for (var i = 0; i < 7; i++) {
      if (i.isEven) {
        before.add(measure(_reference));
        after.add(measure(formatMvQualityLabel));
      } else {
        after.add(measure(formatMvQualityLabel));
        before.add(measure(_reference));
      }
    }
    before.sort();
    after.sort();
    debugPrint('50000 MV labels: ${before[3]} -> ${after[3]} us (median of 7)');
  }, skip: !const bool.fromEnvironment('BAKA_MV_LABEL_BENCHMARK'));
}
