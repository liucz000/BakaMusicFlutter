import 'flutter_lyric_text.dart';

export 'flutter_lyric_text.dart';

/// Flutter draws both lyric surfaces; Rust supplies timing and motion values.
class KaraokeText extends FlutterLyricText {
  const KaraokeText({
    super.key,
    required super.line,
    required super.position,
    required super.style,
    required super.dimColor,
    required super.brightColor,
    super.textAlign,
    super.activity,
    super.frozenPosition,
    super.paintInk,
    super.maxLines,
  });
}
