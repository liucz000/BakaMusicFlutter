import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/local_music/local_collection_artwork.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/widgets/track_artwork.dart';

import 'support/local_collection_setup.dart';

class Covers extends Fake implements LocalLibraryService {
  final resolved = <String>[];
  @override
  Future<String?> resolveArtwork(String assetId) async {
    resolved.add(assetId);
    return null;
  }
}

LocalMetadataEntry member(String id) => LocalMetadataEntry.fromJson({
  'asset': {
    'id': id,
    'trackId': 'track-$id',
    'sourceId': 's',
    'locator': id,
    'available': true,
    'metadataRevision': 1,
    'observed': {'locator': id, 'size': 10, 'modifiedMs': 1},
  },
  'metadata': null,
  'stale': false,
  'favorite': false,
});
void main() {
  setUpAll(initializeLocalCollectionPlayer);
  test('local overview history and totals exclude online records', () async {
    final library = await LibraryService.open();
    final local = Track.fromJson({
      'id': 'local-ui',
      'title': 'Original song',
      'assetId': 'asset-ui',
    }, providerId: Track.localProviderId);
    final online = Track.fromJson({
      'id': 'remote-ui',
      'title': 'Online song',
    }, providerId: 'fixture-online');
    await library.recordPlayed(local);
    await library.recordPlayed(online);
    await library.recordPlayStarted(local);
    await library.recordPlayStarted(online);
    await library.recordPlayStarted(online);
    await library.addListenedDuration(local, 61000);
    await library.addListenedDuration(online, 300000);
    expect((await library.history(localOnly: true)).map((t) => t.id), [
      'local-ui',
    ]);
    expect((await library.history()).length, 2);
    final stats = await library.listeningStatsSummary(localOnly: true);
    expect(stats.totalPlayCount, 1);
    expect(stats.totalListenedMs, 61000);
    expect(stats.uniqueTrackCount, 1);
    expect(stats.topTrack?.id, 'local-ui');
    expect((await library.listeningStatsSummary()).totalPlayCount, 3);
  });
  test(
    'local history persists resolved presentation and original identity',
    () async {
      final library = await LibraryService.open();
      final track = Track(
        providerId: Track.localProviderId,
        id: 'with-cover',
        title: 'Resolved title',
        artists: ['Artist'],
        album: 'Album',
        artwork: 'file:///artwork/cache.jpg',
        raw: {'assetId': 'original-asset'},
      );
      await library.recordPlayed(track);
      final stored = (await library.history(localOnly: true)).first;
      expect(stored.id, track.id);
      expect(stored.title, track.title);
      expect(stored.artists, track.artists);
      expect(stored.album, track.album);
      expect(stored.artwork, track.artwork);
      expect(stored.raw['assetId'], 'original-asset');
      await library.removeFromHistory(track);
    },
  );
  testWidgets('late representative cover cannot use the replacement library', (
    tester,
  ) async {
    final first = Covers(), second = Covers();
    final pending = Completer<List<LocalMetadataEntry>>();
    Widget host(
      LocalLibraryService library,
      String key,
      Future<List<LocalMetadataEntry>> Function() load,
    ) => MiuixSystemTheme(
      child: MaterialApp(
        home: LocalCollectionArtwork(
          library: library,
          identity: key,
          loadFirst: load,
          label: key,
        ),
      ),
    );
    await tester.pumpWidget(host(first, 'old', () => pending.future));
    await tester.pumpWidget(
      host(second, 'new', () async => [member('new-asset')]),
    );
    await tester.pumpAndSettle();
    pending.complete([member('old-asset')]);
    await tester.pumpAndSettle();
    expect(first.resolved, ['old-asset']);
    expect(second.resolved, ['new-asset']);
    expect(
      tester.widget<TrackArtwork>(find.byType(TrackArtwork)).placeholderLabel,
      'new',
    );
    expect(tester.takeException(), isNull);
  });
}
