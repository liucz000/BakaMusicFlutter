import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/features/local_music/local_browse_page.dart';
import 'package:baka_music/features/local_music/local_listen_page.dart';
import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_music_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'local_browse_page_test.dart' show BrowseLibrary;
import 'support/local_collection_setup.dart';

class HomeCollectionLibrary extends BrowseLibrary {
  final limits = <(String, int)>[];
  final artworkMembers = <String>[];
  @override
  Future<List<LocalCollectionSummary>> collectionIndex(
    String kind, {
    String? source,
    int limit = 50000,
  }) {
    limits.add((kind, limit));
    return super.collectionIndex(kind, source: source, limit: limit);
  }

  @override
  Future<List<LocalMetadataEntry>> metadataByIds(List<String> ids) async {
    artworkMembers.addAll(ids);
    return [];
  }

  @override
  Future<List<LocalMetadataEntry>> allMetadataPage({
    String? query,
    String? afterId,
    int limit = 50,
  }) async => [
    LocalMetadataEntry.fromJson({
      'asset': {
        'id': 'asset-a',
        'trackId': 'track-a',
        'sourceId': 'a',
        'available': true,
        'metadataRevision': 0,
        'observed': {
          'locator': 'original/song.flac',
          'size': 1,
          'modifiedMs': 0,
        },
      },
      'metadata': {
        'status': 'parsed',
        'title': 'Real song',
        'artists': ['same'],
      },
      'stale': false,
    }),
  ];
}

class HomeCollectionSession extends ChangeNotifier
    implements LocalMusicSession {
  HomeCollectionSession(this.library, this.selected);
  @override
  final HomeCollectionLibrary library;
  @override
  final LocalSource selected;
  @override
  int get revision => 0;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(initializeLocalCollectionPlayer);
  for (final kind in [LocalBrowseKind.artists, LocalBrowseKind.albums]) {
    testWidgets(
      'home ${kind.value} shows real collections and opens exact shared detail',
      (tester) async {
        final library = HomeCollectionLibrary();
        final session = HomeCollectionSession(
          library,
          await library.source('a'),
        );
        addTearDown(session.dispose);
        final future = Future.value(session);
        var plays = 0;
        Widget host({
          double scale = 1,
          Brightness brightness = Brightness.light,
        }) => MiuixTheme(
          data: brightness == Brightness.dark
              ? MiuixThemeData.dark()
              : MiuixThemeData.light(),
          child: MaterialApp(
            theme: ThemeData(brightness: brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: LocalListenPage(
              session: future,
              onOpenLibrary: () {},
              onSearchLibrary: () {},
              onAddDirectory: () async {},
              onPlay: (_, _) async => plays++,
            ),
          ),
        );
        await tester.pumpWidget(host());
        await tester.pumpAndSettle();
        final key = kind == LocalBrowseKind.artists
            ? ('local-home-artist', 'b', 'same')
            : (
                'local-home-album',
                'b',
                '{"kind":"asset","sourceId":"b","assetId":"asset-b"}',
              );
        final target = find.byKey(ValueKey(key));
        await tester.scrollUntilVisible(
          target,
          240,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('继续听'), findsNothing);
        expect(
          find.byKey(const ValueKey('local-home-playback-control')),
          findsNothing,
        );
        expect(library.limits, containsAll([('albums', 24), ('artists', 12)]));
        expect(library.artworkMembers, contains('asset-b'));
        expect(plays, 0);
        await tester.tap(target);
        await tester.pumpAndSettle();
        final detail = tester.widget<LocalTrackList>(
          find.byType(LocalTrackList),
        );
        expect(detail.source, 'b');
        expect(detail.collectionDetail, isTrue);
        expect(find.byType(CollectionView), findsOneWidget);
        if (kind == LocalBrowseKind.artists) {
          expect(detail.artist, 'same');
        }
        if (kind == LocalBrowseKind.albums) {
          expect(detail.album!.candidate.sourceId, 'b');
        }
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(target, findsOneWidget);
        expect(plays, 0);

        final heading = find
            .ancestor(of: find.text(kind.label), matching: find.byType(Row))
            .first;
        final all = find.descendant(of: heading, matching: find.text('全部'));
        await tester.ensureVisible(all);
        await tester.tap(all);
        await tester.pumpAndSettle();
        expect(
          tester.widget<LocalBrowsePage>(find.byType(LocalBrowsePage)).kind,
          kind,
        );
        expect(plays, 0);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        for (final size in [const Size(320, 900), const Size(844, 390)]) {
          await tester.binding.setSurfaceSize(size);
          for (final brightness in Brightness.values) {
            await tester.pumpWidget(host(scale: 2, brightness: brightness));
            await tester.pumpAndSettle();
            await tester.scrollUntilVisible(
              target,
              160,
              scrollable: find.byType(Scrollable).first,
            );
            expect(tester.takeException(), isNull);
          }
        }
        await tester.binding.setSurfaceSize(null);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
