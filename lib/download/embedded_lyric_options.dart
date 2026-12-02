import '../l10n/strings.dart';

enum EmbeddedLyricPart {
  original,
  translation,
  romanization;

  String get label => switch (this) {
    original => tr('原文歌词'),
    translation => tr('翻译歌词'),
    romanization => tr('音译歌词'),
  };
}

/// Ordered selected tracks. A null option in stored requests means legacy export.
class EmbeddedLyricOptions {
  const EmbeddedLyricOptions({
    this.order = const [
      EmbeddedLyricPart.romanization,
      EmbeddedLyricPart.original,
      EmbeddedLyricPart.translation,
    ],
    this.wordByWord = true,
    this.romanizationWordByWord = true,
  });

  static const legacy = EmbeddedLyricOptions(
    order: [
      EmbeddedLyricPart.romanization,
      EmbeddedLyricPart.original,
      EmbeddedLyricPart.translation,
    ],
    wordByWord: true,
    romanizationWordByWord: true,
  );

  final List<EmbeddedLyricPart> order;
  final bool wordByWord;
  final bool romanizationWordByWord;

  EmbeddedLyricOptions copyWith({
    List<EmbeddedLyricPart>? order,
    bool? wordByWord,
    bool? romanizationWordByWord,
  }) => EmbeddedLyricOptions(
    order: List.unmodifiable(order ?? this.order),
    wordByWord: wordByWord ?? this.wordByWord,
    romanizationWordByWord:
        romanizationWordByWord ?? this.romanizationWordByWord,
  );

  Map<String, Object> toJson() => {
    'order': [for (final part in order) part.name],
    'wordByWord': wordByWord,
    'romanizationWordByWord': romanizationWordByWord,
  };

  static EmbeddedLyricOptions? fromJson(Object? value) {
    if (value is! Map) return null;
    final order = value['order'];
    if (order is! List || order.isEmpty || order.length > 3) return null;
    final parts = <EmbeddedLyricPart>[];
    for (final name in order) {
      final matches = EmbeddedLyricPart.values.where(
        (part) => part.name == name,
      );
      if (matches.isEmpty || parts.contains(matches.first)) return null;
      parts.add(matches.first);
    }
    if (value['wordByWord'] is! bool ||
        value['romanizationWordByWord'] is! bool) {
      return null;
    }
    return EmbeddedLyricOptions(
      order: List.unmodifiable(parts),
      wordByWord: value['wordByWord'] as bool,
      romanizationWordByWord: value['romanizationWordByWord'] as bool,
    );
  }
}
