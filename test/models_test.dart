import 'package:baka_music/data/model/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Track.fromJson', () {
    test('normalizes LX singerList, string album and seconds', () {
      final track = Track.fromJson({
        'id': 35847388,
        'title': 'Hello',
        'artist': 'fallback',
        'singerList': [
          {'id': 46487, 'name': 'Adele'},
        ],
        'album': '25',
        'duration': 295,
      }, platform: 'wy');

      expect(track.artists, ['Adele']);
      expect(track.album, '25');
      expect(track.durationMs, 295000);
    });

    test('accepts normalized artists, album and millisecond duration', () {
      final track = Track.fromJson({
        'id': 'song',
        'name': 'Title',
        'artists': [
          {'name': 'Artist A'},
          'Artist B',
        ],
        'album': {'name': 'Album'},
        'duration_ms': 180123,
      }, platform: 'test');

      expect(track.artists, ['Artist A', 'Artist B']);
      expect(track.album, 'Album');
      expect(track.durationMs, 180123);
    });
  });
}
