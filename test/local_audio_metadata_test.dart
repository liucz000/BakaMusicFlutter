import 'package:baka_music/services/local_library_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('old metadata leaves album artist and sequence unknown', () {
    final metadata = LocalAudioMetadata.fromJson({
      'status': 'parsed',
      'artists': ['Guest'],
      'album': 'Compilation',
    });
    expect(metadata.artists, ['Guest']);
    expect(metadata.albumArtists, isEmpty);
    expect(metadata.releaseDate, isNull);
    expect(metadata.recordingDate, isNull);
    expect(metadata.originalReleaseDate, isNull);
    expect(metadata.discNumber, isNull);
    expect(metadata.trackNumber, isNull);
  });

  test('album context is retained independently with immutable artist lists', () {
    final artists = ['Various Artists'];
    final metadata = LocalAudioMetadata.fromJson({
      'status': 'parsed',
      'artists': ['Guest'],
      'album': 'Compilation',
      'albumArtists': artists,
      'releaseDate': '2026-09-28',
      'recordingDate': '1999',
      'originalReleaseDate': '2000-01',
      'discNumber': 2,
      'trackNumber': 7,
    });
    artists.clear();
    expect(metadata.albumArtists, ['Various Artists']);
    expect(metadata.artists, ['Guest']);
    expect(metadata.releaseDate, '2026-09-28');
    expect(metadata.recordingDate, '1999');
    expect(metadata.originalReleaseDate, '2000-01');
    expect(metadata.discNumber, 2);
    expect(metadata.trackNumber, 7);
    expect(() => metadata.albumArtists.add('Other'), throwsUnsupportedError);
  });
}
