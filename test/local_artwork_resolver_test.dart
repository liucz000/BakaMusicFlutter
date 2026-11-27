import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_media_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

class _Library extends Fake implements LocalLibraryService {
  String? artwork;
  @override
  Future<LocalMediaSource> resolveAsset(String id) async =>
      LocalMediaSource.fromJson({
        'assetId': id,
        'trackId': 'track',
        'sourceId': 'source',
        'uri': 'file:///music/song.mp3',
        'artwork': artwork,
        'metadataPersistence': 'stored',
        'metadata': {
          'status': 'parsed',
          'title': 'Song',
          'artists': <String>[],
        },
      });
}

void main() {
  test('native local artwork reaches resolved playback metadata and absent art clears old cover', () async {
    final library = _Library()..artwork = 'file:///cache/cover.png';
    final resolver = LocalMediaResolver(library);
    final track = Track(
      providerId: Track.localProviderId,
      id: 'track',
      title: 'Old',
      artwork: 'https://old.invalid/cover',
      raw: {'assetId': 'asset'},
    );
    final result = await resolver.resolveDetailed(track);
    expect(result.track.artwork, 'file:///cache/cover.png');
    expect(result.source.url, 'file:///music/song.mp3');
    library.artwork = null;
    expect((await resolver.resolveDetailed(track)).track.artwork, isNull);
  });
}
