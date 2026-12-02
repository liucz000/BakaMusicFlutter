import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/widgets/current_track_locator.dart';
import 'package:baka_music/widgets/music_track_row.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'local_track_list_test.dart' show IndexedArtworkLibrary;
import 'support/local_collection_setup.dart';

class _HydratingLibrary extends IndexedArtworkLibrary {
  @override
  Map<String, dynamic> index() => {
    'entries': List.generate(
      500,
      (i) => {
        'assetId': '$i',
        'trackId': 'track-$i',
        'sourceId': 's',
        'title': 'Song $i',
      },
    ),
    'sections': <String, int>{},
  };

  @override
  Future<List<LocalMetadataEntry>> metadataByIds(List<String> ids) async {
    final rows = await super.metadataByIds(ids);
    if (int.parse(ids.first) >= 50) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    return rows;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeLocalCollectionPlayer);

  testWidgets('local lazy metadata rebuilds preserve an in-flight locate', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final current = PlayerService.instance.currentTrack;
    current.value = Track(
      providerId: Track.localProviderId,
      id: 'track-400',
      title: 'Current item',
      raw: const {'assetId': '400'},
    );
    addTearDown(() => current.value = null);
    final library = _HydratingLibrary();
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: LocalTrackList(
            library: library,
            source: 's',
            collectionDetail: true,
            onPlay: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final before = tester
        .widget<CollectionView>(find.byType(CollectionView))
        .tracks;
    expect(before[400].id, 'track-400');
    expect(library.metadataReads, hasLength(1));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.my_location_rounded));
    await tester.pumpAndSettle();
    final after = tester
        .widget<CollectionView>(find.byType(CollectionView))
        .tracks;
    expect(identical(before, after), isFalse);
    expect(library.metadataReads.any((ids) => ids.contains('400')), isTrue);
    final currentTile = find.byWidgetPredicate(
      (widget) => widget is MusicTrackTile && widget.track.id == 'track-400',
    );
    expect(currentTile.hitTestable(), findsOneWidget);
    final row = tester.widget<MusicTrackRow>(
      find.descendant(of: currentTile, matching: find.byType(MusicTrackRow)),
    );
    expect(row.isCurrent, isTrue);
    expect(row.isLocated, isTrue);
    expect(
      tester
          .widget<CurrentTrackPresentation>(
            find.byType(CurrentTrackPresentation),
          )
          .isLocated(current.value!),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });
}
