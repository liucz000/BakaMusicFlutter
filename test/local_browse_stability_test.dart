import 'dart:async';

import 'package:baka_music/features/local_music/local_browse_page.dart';
import 'package:baka_music/features/local_music/local_collection_artwork.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'local_albums_page_test.dart' show Albums;
import 'local_track_list_test.dart' show entry;

class _Catalog extends Albums {
  final preparing = Completer<List<LocalMetadataEntry>>();
  int opens = 0;
  @override
  Future<List<LocalCollectionSummary>> collectionIndex(
    String kind, {
    String? source,
    int limit = 50000,
  }) async => [
    for (var i = 0; i < 4; i++)
      LocalCollectionSummary.fromJson({
        'key': '$i',
        'sourceId': 's',
        'sourceLabel': 'Source',
        'title': 'Collection $i',
        'trackCount': 2,
        'firstAssetId': '$i',
        'relativeDirectory': 'Collection $i',
        if (kind == 'albums')
          'album': {
            'key': '$i',
            'candidate': {
              'kind': 'tagged',
              'sourceId': 's',
              'album': 'Collection $i',
              'albumArtists': <String>[],
            },
            'displayAlbum': 'Collection $i',
            'trackCount': 2,
          },
      }),
  ];
  @override
  Future<List<LocalMetadataEntry>> metadataByIds(List<String> ids) async =>
      ids.map(entry).toList();
  Future<List<LocalMetadataEntry>> _prepare() {
    opens++;
    return preparing.future;
  }

  @override
  Future<List<LocalMetadataEntry>> albumGroupTracks(
    String source,
    String key, {
    String? afterId,
    int limit = 50,
  }) => _prepare();
  @override
  Future<List<LocalMetadataEntry>> artistTracks(
    String source,
    String artist, {
    String? afterId,
    int limit = 50,
  }) => _prepare();
  @override
  Future<List<LocalMetadataEntry>> folderTracks(
    String source,
    String folder, {
    String? afterId,
    int limit = 50,
  }) => _prepare();
}

void main() {
  for (final kind in LocalBrowseKind.values) {
    testWidgets(
      '${kind.value} keeps every card mounted while preparing details',
      (tester) async {
        final library = _Catalog();
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              home: Scaffold(
                body: LocalBrowsePage(
                  embedded: true,
                  library: library,
                  kind: kind,
                  onPlay: (_) async {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final cards = find.byType(BakaCard).evaluate().toList();
        final covers = find.byType(LocalCollectionArtwork).evaluate().toList();
        // Embedded categories share exactly the same top inset, with no empty
        // title/loading header shifting the first card in an individual tab.
        expect(tester.getTopLeft(find.byType(BakaCard).first).dy, 12);
        await tester.tap(find.text('Collection 0'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        expect(library.opens, 1);
        expect(find.byType(BakaCard).evaluate().toList(), cards);
        expect(find.byType(LocalCollectionArtwork).evaluate().toList(), covers);
        expect(
          tester
              .widgetList<BakaCard>(find.byType(BakaCard))
              .every((card) => card.onPressed != null),
          isTrue,
        );
        await tester.tap(find.text('Collection 1'));
        await tester.pump();
        expect(library.opens, 1);
        await tester.pumpWidget(const SizedBox());
        library.preparing.complete([]);
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );
  }
}
