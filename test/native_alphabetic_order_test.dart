import 'dart:isolate';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/collection_order.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('large custom order keeps original tracks and excludes raw payloads', () async {
    final port = ReceivePort();
    addTearDown(port.close);
    final tracks = List.generate(
      6000,
      (i) => Track(
        providerId: 'fixture',
        id: i.isEven ? i : '$i',
        title: 'Song $i',
        // A worker must receive identities only, never this unsendable payload.
        raw: {'port': port},
      ),
    );
    final unloaded = '["fixture","unloaded"]';
    final saved = [
      unloaded,
      ...tracks.reversed.map(NativeCollectionOrder.identity),
      NativeCollectionOrder.identity(tracks.first),
    ];
    final result = await NativeCollectionOrder.resolveAsync(saved, tracks);
    expect(result.order.first, unloaded);
    expect(result.order, hasLength(6001));
    expect(result.tracks, tracks.reversed);
    expect(result.tracks.first, same(tracks.last));
    expect(result.tracks.last, same(tracks.first));
    expect(tracks.first.id, 0);
    expect(tracks.last.id, '5999');
  });

  test(
    'native alphabetic order preserves Unicode groups and stable ties',
    () async {
      final labels = ['张三', 'alice', '  Alpha', '八', '9音乐', '😀', '爱', 'alice'];
      final before = List.of(labels);
      final result = await NativeCollectionOrder.alphabetic(labels);
      expect(result.indices, [6, 1, 7, 2, 3, 0, 4, 5]);
      expect(result.sections, {'A': 0, 'B': 4, 'Z': 5, '#': 6});
      expect(labels, before);
      final empty = await NativeCollectionOrder.alphabetic([]);
      expect(empty.indices, isEmpty);
      expect(empty.sections, isEmpty);
    },
  );

  test(
    'native alphabetic sections retain the first index for all groups',
    () async {
      final labels = [
        for (var code = 90; code >= 65; code--) String.fromCharCode(code),
        '#',
        '9music',
        '😀',
        'a',
      ];
      final result = await NativeCollectionOrder.alphabetic(labels);
      expect(result.indices, [
        25,
        29,
        for (var index = 24; index >= 0; index--) index,
        26,
        27,
        28,
      ]);
      expect(result.sections, {
        'A': 0,
        for (var code = 66; code <= 90; code++)
          String.fromCharCode(code): code - 64,
        '#': 27,
      });
    },
  );
}
