import 'package:baka_music/l10n/catalog.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

String _referenceTranslate(
  String message,
  String language, [
  List<Object?> args = const [],
]) {
  final template = switch (language) {
    'en' => english[message] ?? message,
    'zh-Hant' => traditionalChinese[message] ?? message,
    _ => message,
  };
  return template.replaceAllMapped(RegExp(r'\{(\d+)\}'), (match) {
    final index = int.parse(match[1]!);
    return index < args.length ? '${args[index]}' : match[0]!;
  });
}

typedef _Translator = String Function(
  String message,
  String language,
  List<Object?> args,
);

void main() {
  test('all catalog messages preserve translation and interpolation', () {
    final messages = {...english.keys, ...traditionalChinese.keys};
    final argumentSets = <List<Object?>>[
      const [],
      const [null],
      const ['{1}', r'$value', '歌曲 🎵', 0, 1.25, false],
      List<Object?>.generate(32, (index) => 'argument $index'),
    ];
    for (final language in ['zh-Hans', 'en', 'zh-Hant', 'unknown']) {
      for (final message in messages) {
        for (final args in argumentSets) {
          expect(
            translate(message, language, args),
            _referenceTranslate(message, language, args),
            reason: '$language: $message, $args',
          );
        }
      }
    }
  });

  test('unknown messages preserve brace and numeric placeholder semantics', () {
    const messages = [
      '',
      '用户歌曲 🎵',
      '}',
      '{',
      '{} {title} {-1} {+1} {1.0} { 0 } {０} {١}',
      '{0} {1} {2} {0} {0001} {31} {32}',
      '{{0}} {{{1}}} {0}{1}',
      '{\n0} {0\n} {0}\n{1}',
      '{9223372036854775807}',
    ];
    for (final language in ['zh-Hans', 'en', 'zh-Hant', 'unknown']) {
      for (final message in messages) {
        for (final args in <List<Object?>>[
          const [],
          const [null, '{0} {1}', '歌曲 🎵'],
        ]) {
          expect(
            translate(message, language, args),
            _referenceTranslate(message, language, args),
          );
        }
      }
    }
  });

  test(
    'overflowing placeholder indices still throw even without arguments',
    () {
      const message = '{999999999999999999999999999999999999999999}';
      for (final language in ['zh-Hans', 'en', 'zh-Hant', 'unknown']) {
        expect(
          () => _referenceTranslate(message, language),
          throwsFormatException,
        );
        expect(() => translate(message, language), throwsFormatException);
      }
    },
  );

  test('active language and argument changes are never cached', () {
    final previousLanguage = activeLanguage;
    addTearDown(() => activeLanguage = previousLanguage);
    for (final language in ['en', 'zh-Hant', 'zh-Hans', 'unknown', 'en']) {
      activeLanguage = language;
      expect(tr('设置'), _referenceTranslate('设置', language));
      for (final value in [null, '{1}', 3, '新值']) {
        expect(
          tr('已保存 {0} 首已加载歌曲', [value]),
          _referenceTranslate('已保存 {0} 首已加载歌曲', language, [value]),
        );
      }
    }
  });

  test('manual translation benchmark against frozen original implementation', () {
    final catalogMessages = {
      ...english.keys,
      ...traditionalChinese.keys,
    }.toList();
    const languages = ['zh-Hans', 'en', 'zh-Hant'];
    const args = <Object?>['歌曲', 24, '{1}'];
    final workloads = {
      'catalog': catalogMessages,
      'placeholders': catalogMessages
          .where((message) => RegExp(r'\{\d+\}').hasMatch(message))
          .toList(),
    };
    for (final workload in workloads.entries) {
      final messages = workload.value;
      expect(messages, isNotEmpty);
      final rounds = (50 * catalogMessages.length / messages.length).ceil();
      final referenceSamples = <int>[];
      final productionSamples = <int>[];
      int run(_Translator translator) {
        var checksum = 0;
        for (var round = 0; round < rounds; round++) {
          for (final language in languages) {
            for (final message in messages) {
              checksum += translator(message, language, args).length;
            }
          }
        }
        return checksum;
      }

      final expected = run(_referenceTranslate);
      expect(run(translate), expected);
      for (var warmup = 0; warmup < 3; warmup++) {
        run(_referenceTranslate);
        run(translate);
      }
      for (var sample = 0; sample < 7; sample++) {
        final translators = sample.isEven
            ? <_Translator>[_referenceTranslate, translate]
            : <_Translator>[translate, _referenceTranslate];
        for (final translator in translators) {
          final stopwatch = Stopwatch()..start();
          final checksum = run(translator);
          stopwatch.stop();
          expect(checksum, expected);
          (translator == translate ? productionSamples : referenceSamples).add(
            stopwatch.elapsedMicroseconds,
          );
        }
      }
      referenceSamples.sort();
      productionSamples.sort();
      debugPrint(
        '${workload.key}: translations=${rounds * languages.length * messages.length}, '
        'original=${referenceSamples[referenceSamples.length ~/ 2] / 1000}ms, '
        'production=${productionSamples[productionSamples.length ~/ 2] / 1000}ms',
      );
    }
  }, skip: !const bool.fromEnvironment('BAKA_TRANSLATION_BENCHMARK'));
}
