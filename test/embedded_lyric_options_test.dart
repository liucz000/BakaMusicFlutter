import 'package:baka_music/download/embedded_lyric_options.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('fresh and old options default to ELRC without changing content', () {
    expect(const EmbeddedLyricOptions().format, EmbeddedLyricFormat.elrc);
    final old = const EmbeddedLyricOptions(
      order: [EmbeddedLyricPart.translation, EmbeddedLyricPart.original],
      wordByWord: false,
      romanizationWordByWord: true,
    ).toJson()..remove('format');
    final restored = EmbeddedLyricOptions.fromJson(old)!;
    expect(restored.format, EmbeddedLyricFormat.elrc);
    expect(restored.order, [
      EmbeddedLyricPart.translation,
      EmbeddedLyricPart.original,
    ]);
    expect(restored.wordByWord, isFalse);
    expect(restored.romanizationWordByWord, isTrue);
  });

  test('all formats round trip and copy independently of content', () {
    const original = EmbeddedLyricOptions(
      order: [EmbeddedLyricPart.romanization, EmbeddedLyricPart.original],
      wordByWord: false,
    );
    for (final format in EmbeddedLyricFormat.values) {
      final options = original.copyWith(format: format);
      final restored = EmbeddedLyricOptions.fromJson(options.toJson())!;
      expect(restored.format, format);
      expect(restored.order, original.order);
      expect(restored.wordByWord, original.wordByWord);
      expect(restored.romanizationWordByWord, original.romanizationWordByWord);
      expect(options.copyWith(wordByWord: true).format, format);
    }
  });

  test('explicit invalid format is rejected rather than silently migrated', () {
    for (final invalid in [null, '', 'unknown', 1, true]) {
      final json = const EmbeddedLyricOptions().toJson();
      expect(
        EmbeddedLyricOptions.fromJson({...json, 'format': invalid}),
        isNull,
      );
    }
  });
}
