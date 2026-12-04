import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scroll_to_index/scroll_to_index.dart';

import 'support/local_collection_setup.dart';

LocalMetadataEntry _entry(String id) => LocalMetadataEntry.fromJson({
  'asset': {
    'id': id,
    'trackId': 'track-$id',
    'sourceId': 's',
    'available': true,
    'metadataRevision': 0,
    'observed': {'locator': '$id.flac', 'size': 1, 'modifiedMs': 0},
  },
  'metadata': null,
  'stale': true,
  'favorite': false,
});

class _RangeSelectionLibrary extends Fake implements LocalLibraryService {
  @override
  Future<LocalSource> source(String id) async => LocalSource.fromJson({
    'id': id,
    'label': 'Fixture',
    'kind': 'directory',
    'grantRef': 'fixture',
    'availability': 'available',
    'generation': '1',
  });

  @override
  Future<Map<String, dynamic>> browseIndex(Map<String, Object?> scope) async =>
      {
        'entries': [
          for (var i = 0; i < 120; i++)
            {
              'assetId': '$i',
              'trackId': 'track-$i',
              'sourceId': 's',
              'title': 'Song $i',
            },
        ],
        'sections': <String, int>{},
      };

  @override
  Future<List<LocalMetadataEntry>> metadataByIds(List<String> ids) async =>
      ids.map(_entry).toList();

  @override
  Future<String?> resolveArtwork(String assetId) async => null;
}

void main() {
  setUpAll(initializeLocalCollectionPlayer);

  testWidgets('local range selection and clearing use frozen list order', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (_) async => null,
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: Scaffold(
            body: LocalTrackList(
              library: _RangeSelectionLibrary(),
              source: 's',
              collectionDetail: true,
              detailCount: 120,
              onPlay: (_) async {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    CollectionView view() =>
        tester.widget<CollectionView>(find.byType(CollectionView));
    view().onSelectionStart!();
    await tester.pumpAndSettle();
    expect(view().selectedCount, 0);
    expect(view().selecting, isTrue);
    expect(view().tracks.map((track) => track.id), contains('track-10'));

    Future<void> swipe(String id) async {
      final row = find.byWidgetPredicate(
        (widget) => widget is MusicTrackTile && widget.track.id == 'track-$id',
      );
      final scrolling = view().controller!.scrollToIndex(
        int.parse(id),
        preferPosition: AutoScrollPosition.begin,
      );
      await tester.pumpAndSettle();
      await scrolling;
      expect(view().selecting, isTrue);
      expect(row, findsOneWidget);
      await tester.drag(row, const Offset(-48, 0));
      await tester.pumpAndSettle();
    }

    await swipe('10');
    expect(view().selectedCount, 1);
    await swipe('20');
    expect(view().selectedCount, 11);

    await swipe('10');
    await swipe('20');
    expect(view().selectedCount, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}
