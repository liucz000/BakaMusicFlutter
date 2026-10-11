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

LocalMetadataEntry entry(
  String id, {
  bool available = true,
  int revision = 0,
}) => LocalMetadataEntry.fromJson({
  'asset': {
    'id': id,
    'trackId': id,
    'sourceId': 's',
    'available': available,
    'metadataRevision': revision,
    'observed': {'locator': '/music/$id', 'size': 1},
  },
  'metadata': null,
  'stale': false,
});

Widget host(
  Library library,
  String id, {
  bool enabled = true,
  int revision = 0,
}) => MiuixSystemTheme(
  child: MaterialApp(
    home: LocalTrackArtwork(
      library: library,
      entry: entry(id, revision: revision),
      enabled: enabled,
    ),
  ),
);

void main() {
  testWidgets('recreated rows reuse resolved covers in their first frame', (
    tester,
  ) async {
    final library = Library();
    await tester.pumpWidget(host(library, 'a'));
    library.pending['a']!.complete('file:///cover-a.png');
    await tester.pump();
    expect(
      tester.widget<TrackArtwork>(find.byType(TrackArtwork)).url,
      'file:///cover-a.png',
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(host(library, 'a'));
    expect(
      tester.widget<TrackArtwork>(find.byType(TrackArtwork)).url,
      'file:///cover-a.png',
    );
    expect(library.reads, ['a']);
    library.pending.remove('a');
    await tester.pumpWidget(host(library, 'a', revision: 1));
    expect(
      tester.widget<TrackArtwork>(find.byType(TrackArtwork)).url,
      'file:///cover-a.png',
    );
    library.pending['a']!.complete('file:///cover-new.png');
    await tester.pump();
    await tester.pump();
    expect(
      tester.widget<TrackArtwork>(find.byType(TrackArtwork)).url,
      'file:///cover-new.png',
    );
    expect(library.reads, ['a', 'a']);
  });
  testWidgets(
    'concurrent rows share one native cover read and failures retry',
    (tester) async {
      final library = Library();
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: Column(
              children: [
                LocalTrackArtwork(library: library, entry: entry('a')),
                LocalTrackArtwork(library: library, entry: entry('a')),
              ],
            ),
          ),
        ),
      );
      expect(library.reads, ['a']);
      library.pending['a']!.completeError(StateError('temporary'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      library.pending.remove('a');
      await tester.pumpWidget(host(library, 'a'));
      expect(library.reads, ['a', 'a']);
      library.pending['a']!.complete(null);
      await tester.pump();
    },
  );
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
