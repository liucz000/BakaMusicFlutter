import 'dart:async';

import 'package:baka_music/features/local_music/local_track_artwork.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/widgets/track_artwork.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

class Library extends Fake implements LocalLibraryService {
  final reads = <String>[];
  final pending = <String, Completer<String?>>{};
  @override
  Future<String?> resolveArtwork(String id) {
    reads.add(id);
    return (pending[id] ??= Completer<String?>()).future;
  }
}

LocalMetadataEntry entry(String id, {bool available = true}) =>
    LocalMetadataEntry.fromJson({
      'asset': {
        'id': id,
        'trackId': id,
        'sourceId': 's',
        'available': available,
        'metadataRevision': 0,
        'observed': {'locator': '/music/$id', 'size': 1},
      },
      'metadata': null,
      'stale': false,
    });

Widget host(Library library, String id, {bool enabled = true}) =>
    MiuixSystemTheme(
      child: MaterialApp(
        home: LocalTrackArtwork(
          library: library,
          entry: entry(id),
          enabled: enabled,
        ),
      ),
    );

void main() {
  testWidgets('recycled cover rejects old result and rebuild does not reread', (
    tester,
  ) async {
    final library = Library();
    await tester.pumpWidget(host(library, 'a'));
    await tester.pumpWidget(host(library, 'a'));
    expect(library.reads, ['a']);
    await tester.pumpWidget(host(library, 'b'));
    library.pending['a']!.complete('file:///old.png');
    await tester.pump();
    expect(tester.widget<TrackArtwork>(find.byType(TrackArtwork)).url, isNull);
    library.pending['b']!.complete(null);
    await tester.pump();
    expect(tester.widget<TrackArtwork>(find.byType(TrackArtwork)).url, isNull);
    expect(library.reads, ['a', 'b']);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'offline rows skip native reads and failed reads keep placeholder',
    (tester) async {
      final library = Library();
      await tester.pumpWidget(host(library, 'a', enabled: false));
      expect(library.reads, isEmpty);
      await tester.pumpWidget(host(library, 'a'));
      library.pending['a']!.completeError(StateError('missing'));
      await tester.pump();
      expect(
        tester.widget<TrackArtwork>(find.byType(TrackArtwork)).url,
        isNull,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
