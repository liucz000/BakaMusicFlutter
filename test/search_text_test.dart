import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/rust/search_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('native folding preserves ASCII and contextual Unicode casing', () {
    for (final (input, expected) in [
      ('LIVE 100%_\\\u0000', 'live 100%_\\\u0000'),
      ('ΣΟΣ', 'σος'),
      ('İ I ı i', 'i\u0307 i ı i'),
      ('Cafe\u0301', 'cafe\u0301'),
    ]) {
      expect(NativeSearchText.fold(input), expected);
      expect(NativeSearchText.simplified(input), input);
    }
  });

  test(
    'search accepts either script and mixed input without rewriting tracks',
    () {
      for (final title in ['後來的愛與樂', '后来的爱与乐']) {
        final track = Track(
          id: 'original',
          providerId: 'local',
          title: title,
          artists: ['周杰倫'],
          album: '葉惠美',
        );
        for (final query in [
          '后来',
          '後來',
          '後来',
          '爱与乐',
          '愛与樂',
          '周杰伦',
          '周杰倫',
          '叶惠美',
          '葉惠美',
        ]) {
          expect(collectionTrackMatches(track, query), isTrue, reason: query);
        }
        expect(collectionTrackMatches(track, '不存在'), isFalse);
        expect(collectionTrackMatches(track, ''), isTrue);
        expect(track.title, title);
        expect(track.id, 'original');
      }
    },
  );

  test('native folding retains literal punctuation and non-Chinese text', () {
    expect(NativeSearchText.fold('愛%_歌 LIVE🎵'), '爱%_歌 live🎵');
    expect(NativeSearchText.simplified('愛%_歌 LIVE🎵'), '爱%_歌 LIVE🎵');
    expect(NativeSearchText.fold('頭髮'), NativeSearchText.fold('头发'));
    expect(NativeSearchText.fold('薴苧苎'), '苎苎苎');
    expect(NativeSearchText.fold(''), '');
    expect(NativeSearchText.fold('愛\u0000樂'), '爱\u0000乐');
    expect(NativeSearchText.fold('Café カタカナ'), 'café カタカナ');
    for (var index = 0; index < 2100; index++) {
      expect(NativeSearchText.fold('愛樂$index'), '爱乐$index');
    }
    expect(NativeSearchText.fold('愛樂0'), '爱乐0');
  });
}
