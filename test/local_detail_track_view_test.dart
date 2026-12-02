import 'dart:async';

import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'local_track_list_test.dart' show IndexedArtworkLibrary, Library, entry;
import 'support/local_collection_setup.dart';

class _IndexedLibrary extends IndexedArtworkLibrary {
  final pageStarted = Completer<void>();
  final releasePage = Completer<void>();

  @override
  Map<String, dynamic> index() => {
    'entries': List.generate(
      1000,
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
    if (int.parse(ids.first) >= 50 && !releasePage.isCompleted) {
      if (!pageStarted.isCompleted) pageStarted.complete();
      await releasePage.future;
    }
    return ids.map(entry).toList();
  }
}

void main() {
  setUpAll(initializeLocalCollectionPlayer);

  for (final indexed in [false, true]) {
    testWidgets(
      'local detail retains 1000 tracks on UI rebuild: indexed=$indexed',
      (tester) async {
        final library = indexed
            ? _IndexedLibrary()
            : (Library()..favorites.addAll(List.generate(1000, (i) => '$i')));
        if (library is _IndexedLibrary) {
          addTearDown(() {
            if (!library.releasePage.isCompleted) {
              library.releasePage.complete();
            }
          });
        }
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              home: LocalTrackList(
                library: library,
                source: indexed ? 's' : null,
                collectionDetail: true,
                onPlay: (_) async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        CollectionView view() =>
            tester.widget<CollectionView>(find.byType(CollectionView));
        final original = view().tracks;
        expect(original, hasLength(1000));
        for (var rebuild = 0; rebuild < 20; rebuild++) {
          view().onSearch!();
          await tester.pump();
          expect(view().tracks, same(original));
          expect(view().tracks.last, same(original.last));
        }
        activeLanguage = 'en';
        addTearDown(() => activeLanguage = 'zh-Hans');
        view().onSearch!();
        await tester.pump();
        expect(view().tracks, isNot(same(original)));
        expect(view().tracks.first.title, tr('未读取标题'));
        activeLanguage = 'zh-Hans';
        view().onSearch!();
        await tester.pump();
        if (library is _IndexedLibrary) {
          final placeholder = original[50];
          expect(placeholder.title, 'Song 50');
          view().onAlphabeticSelect!(50);
          await tester.pumpAndSettle();
          expect(library.pageStarted.isCompleted, isTrue);
          library.releasePage.complete();
          await tester.pumpAndSettle();
          expect(view().tracks[50], isNot(same(placeholder)));
          expect(view().tracks[50].title, isNot('Song 50'));
          expect(view().tracks[50].id, 'track-50');
          expect(view().tracks[50].raw['assetId'], '50');
          final hydrated = view().tracks;
          view().onSearch!();
          await tester.pump();
          expect(view().tracks, same(hydrated));
        }
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
      },
    );
  }
}
