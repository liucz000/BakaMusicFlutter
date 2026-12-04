import 'dart:async';

import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_track_list_test.dart' show Library, entry;

class _Library extends Library {
  final reads = <Map<String, Object?>>[];
  final sourceReads = <String>[];
  final metadataReads = <List<String>>[];
  List<String> ids = ['a', 'b', 'c'];
  Completer<Map<String, dynamic>>? heldIndex;

  Map<String, dynamic> index() => {
    'entries': [
      for (final id in ids) {'assetId': id, 'sourceId': 's', 'title': id},
    ],
    'sections': <String, int>{},
  };

  @override
  Future<LocalSource> source(String id) {
    sourceReads.add(id);
    return super.source(id);
  }

  @override
  Future<Map<String, dynamic>> browseIndex(Map<String, Object?> scope) async {
    reads.add(Map.of(scope));
    return heldIndex == null ? index() : heldIndex!.future;
  }

  @override
  Future<List<LocalMetadataEntry>> metadataByIds(List<String> ids) async {
    metadataReads.add(List.of(ids));
    return ids.map(entry).toList();
  }

  @override
  Future<String?> resolveArtwork(String id) async => null;

  @override
  Future<void> removeAsset({
    required String assetId,
    required String trackId,
  }) async {
    ids = ids.where((id) => id != assetId).toList();
    // Same notifications and order as LocalLibraryService._notifyAssetRemoval.
    LocalLibraryService.assetsRevision.value++;
    LocalLibraryService.favoritesRevision.value++;
    LocalLibraryService.playlistsRevision.value++;
  }
}

Widget _host(_Library library, {String? source, bool parentRevision = true}) =>
    MiuixSystemTheme(
      child: MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<int>(
            // LocalMusicSession relays the asset revision to LocalMusicView.
            valueListenable: LocalLibraryService.assetsRevision,
            builder: (_, revision, _) => LocalTrackList(
              library: library,
              source: source,
              allSources: source == null,
              revision: parentRevision ? revision : 0,
              onPlay: (_) async {},
            ),
          ),
        ),
      ),
    );

Future<void> _remove(WidgetTester tester, String id) async {
  await tester.tap(find.byKey(ValueKey('local-favorite-track-$id')));
  await tester.pumpAndSettle();
  final remove = find.byIcon(Icons.remove_circle_outline);
  await tester.scrollUntilVisible(
    remove,
    180,
    scrollable: find.byType(Scrollable).last,
  );
  await tester.ensureVisible(remove);
  await tester.tap(remove);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final parentRevision in [false, true]) {
    testWidgets('one removal refresh with parent revision $parentRevision', (
      tester,
    ) async {
      final library = _Library();
      await tester.pumpWidget(_host(library, parentRevision: parentRevision));
      await tester.pumpAndSettle();
      library.reads.clear();
      library.sourceReads.clear();
      library.metadataReads.clear();

      await _remove(tester, 'a');

      // Counts include actual production index/metadata load entrypoints.
      debugPrint(
        'removal(parent=$parentRevision): index=${library.reads.length}, '
        'source=${library.sourceReads.length}, '
        'metadata=${library.metadataReads.length}',
      );
      expect(library.reads, hasLength(1));
      expect(library.metadataReads, [
        ['b', 'c'],
      ]);
      expect(find.byKey(const ValueKey('local-track-track-a')), findsNothing);
      expect(find.byType(MusicTrackTile), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('same-frame revision burst admits one index read', (
    tester,
  ) async {
    final library = _Library();
    await tester.pumpWidget(_host(library));
    await tester.pumpAndSettle();
    library.reads.clear();

    for (var i = 0; i < 10; i++) {
      LocalLibraryService.favoritesRevision.value++;
    }
    LocalLibraryService.assetsRevision.value++;
    await tester.pumpAndSettle();

    expect(library.reads, hasLength(1));
    expect(tester.takeException(), isNull);
  });
}
