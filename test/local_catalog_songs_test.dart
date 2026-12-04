import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/local_music/local_catalog_controls.dart';
import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'local_track_list_test.dart' show IndexedArtworkLibrary;

class _Songs extends IndexedArtworkLibrary {
  final indexScopes = <Map<String, Object?>>[];
  final playbackScopes = <Map<String, Object?>>[];

  List<String> _ids(Map<String, Object?> scope) => scope['query'] == 'missing'
      ? []
      : scope['sort'] == 'titleDesc' || scope['sort'] == 'playCountDesc'
      ? ['c', 'b', 'a']
      : ['a', 'b', 'c'];

  @override
  Future<Map<String, dynamic>> browseIndex(Map<String, Object?> scope) async {
    indexScopes.add(Map.of(scope));
    return {
      'entries': [
        for (final id in _ids(scope))
          {'assetId': id, 'sourceId': 's', 'title': id},
      ],
      'sections': <String, int>{},
      if (scope['sort'] == 'playCountDesc')
        'playCounts': {'track-c': 2, 'track-b': 1},
    };
  }

  @override
  Future<LocalPlaylistPlayback> browsePlayback({
    String? source,
    String? query,
    Map<String, Object?>? scope,
  }) async {
    playbackScopes.add(Map.of(scope!));
    return LocalPlaylistPlayback.fromJson({
      'tracks': [
        for (final id in _ids(scope))
          {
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
          },
      ],
      'skipped': 1,
    });
  }
}

class _RejectSortStore extends InMemorySharedPreferencesStore {
  _RejectSortStore() : super.withData({});

  @override
  Future<bool> setValue(String type, String key, Object value) async =>
      key == 'flutter.local.catalog.songs.sort'
      ? false
      : super.setValue(type, key, value);
}

Widget _host(
  _Songs library, {
  String? source = 's',
  Future<void> Function(List<Track>, {int startIndex})? playQueue,
}) => MiuixSystemTheme(
  child: MaterialApp(
    home: Scaffold(
      body: LocalTrackList(
        library: library,
        source: source,
        allSources: source == null,
        pinnedSearch: true,
        collapsibleSearch: true,
        onPlay: (_) async {},
        onPlayQueue: playQueue,
      ),
    ),
  ),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final sort in ['titleDesc', 'playCountDesc']) {
    for (final source in <String?>['s', null]) {
      testWidgets(
        'saved song order reaches browsing and row playback: $source / $sort',
        (tester) async {
          SharedPreferences.setMockInitialValues({
            'local.catalog.songs.sort': sort,
          });
          final library = _Songs();
          final queues = <(List<Track>, int)>[];
          await tester.pumpWidget(
            _host(
              library,
              source: source,
              playQueue: (tracks, {int startIndex = 0}) async {
                queues.add((tracks, startIndex));
              },
            ),
          );
          await tester.pumpAndSettle();
          expect(library.indexScopes.last['sort'], sort);
          expect(library.indexScopes.last['source'], source);
          expect(
            tester
                .widgetList<MusicTrackTile>(find.byType(MusicTrackTile))
                .map((w) => w.track.id),
            ['track-c', 'track-b', 'track-a'],
          );

          expect(find.byTooltip('播放全部'), findsNothing);
          expect(find.byTooltip('播放搜索结果'), findsNothing);
          expect(queues, isEmpty);
          expect(library.playbackScopes, isEmpty);

          final row = find.byWidgetPredicate(
            (widget) =>
                widget is MusicTrackTile && widget.track.id == 'track-b',
          );
          await tester.ensureVisible(row);
          await tester.tap(row);
          await tester.pumpAndSettle();
          expect(queues, hasLength(1));
          expect(queues.last.$1.map((track) => track.id), [
            'track-c',
            'track-b',
            'track-a',
          ]);
          expect(queues.last.$2, 1);
          expect(library.playbackScopes, hasLength(1));
          for (final scope in library.playbackScopes) {
            expect(scope['sort'], sort);
            if (sort == 'playCountDesc') {
              expect(scope['playCounts'], {'track-c': 2, 'track-b': 1});
            }
            expect(scope['source'], source);
            expect(scope['query'], isNull);
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('clearing and closing empty search restore the original scope', (
    tester,
  ) async {
    final library = _Songs();
    await tester.pumpWidget(_host(library));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    final toggle = find.byKey(const ValueKey('local-song-search-toggle'));
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'missing');
    await tester.pumpAndSettle();
    expect(library.indexScopes.last['query'], 'missing');
    expect(find.byType(MusicTrackTile), findsNothing);
    await tester.tap(find.byTooltip('清除'));
    await tester.pumpAndSettle();
    expect(library.indexScopes.last['query'], isNull);
    expect(find.byType(MusicTrackTile), findsNWidgets(3));
    await tester.enterText(find.byType(TextField), 'missing');
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(library.indexScopes.last['query'], isNull);
    expect(find.byType(MusicTrackTile), findsNWidgets(3));
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '',
    );
    await tester.enterText(find.byType(TextField), 'missing');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '');
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(library.indexScopes.last['query'], isNull);
    expect(find.byType(MusicTrackTile), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('play count choice saves and reloads across entries', (
    tester,
  ) async {
    final library = _Songs();
    await tester.pumpWidget(_host(library));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('local-songs-sort')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('播放次数 · 从多到少'));
    await tester.pumpAndSettle();
    expect(await LocalCatalogPreferences.read('songs'), 'playCountDesc');
    expect(library.indexScopes.last['sort'], 'playCountDesc');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_host(library, source: null));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<LocalCatalogSortMenu>(find.byType(LocalCatalogSortMenu))
          .value,
      'playCountDesc',
    );
    expect(library.indexScopes.last['sort'], 'playCountDesc');
    expect(tester.takeException(), isNull);
  });

  testWidgets('song layout persists across entries independently of sorting', (
    tester,
  ) async {
    final library = _Songs();
    await tester.pumpWidget(_host(library));
    await tester.pumpAndSettle();
    final regularHeight = tester
        .getSize(find.byType(MusicTrackTile).first)
        .height;
    await tester.tap(find.byKey(const ValueKey('local-songs-layout')));
    await tester.pumpAndSettle();
    expect(await LocalCatalogPreferences.readLayout('songs'), 'compact');
    expect(await LocalCatalogPreferences.read('songs'), 'title');
    expect(
      tester.getSize(find.byType(MusicTrackTile).first).height,
      lessThan(regularHeight),
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_host(library, source: null));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<LocalCatalogLayoutMenu>(find.byType(LocalCatalogLayoutMenu))
          .value,
      'compact',
    );
    expect(
      tester
          .widgetList<MusicTrackTile>(find.byType(MusicTrackTile))
          .every((row) => row.compact),
      isTrue,
    );
    await tester.tap(find.byKey(const ValueKey('local-songs-layout')));
    await tester.pumpAndSettle();
    expect(await LocalCatalogPreferences.readLayout('songs'), 'list');
    expect(
      tester.getSize(find.byType(MusicTrackTile).first).height,
      regularHeight,
    );
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final width in [390.0, 844.0]) {
    testWidgets('song toolbar order and editor placement at $width pixels', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final library = _Songs();
      await tester.pumpWidget(_host(library));
      await tester.pumpAndSettle();
      final count = find.text('3 首歌曲');
      final search = find.byKey(const ValueKey('local-song-search-toggle'));
      final layout = find.byKey(const ValueKey('local-songs-layout'));
      final sort = find.byKey(const ValueKey('local-songs-sort'));
      final controls = [count, search, layout, sort];
      for (var i = 0; i < controls.length - 1; i++) {
        expect(
          tester.getCenter(controls[i]).dx,
          lessThan(tester.getCenter(controls[i + 1]).dx),
        );
      }
      expect(find.byType(TextField), findsNothing);
      await tester.tap(search);
      await tester.pumpAndSettle();
      final field = tester.getRect(find.byType(TextField));
      for (final control in controls) {
        expect(field.top, greaterThanOrEqualTo(tester.getRect(control).bottom));
      }
      expect(library.playbackScopes, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'rejected sort save preserves the displayed and persisted order',
    (tester) async {
      final previous = SharedPreferencesStorePlatform.instance;
      SharedPreferencesStorePlatform.instance = _RejectSortStore();
      addTearDown(() => SharedPreferencesStorePlatform.instance = previous);
      final library = _Songs();
      await tester.pumpWidget(_host(library));
      await tester.pumpAndSettle();
      final requests = library.indexScopes.length;
      tester
          .widget<LocalCatalogSortMenu>(find.byType(LocalCatalogSortMenu))
          .onChanged('titleDesc');
      await tester.pumpAndSettle();
      expect(find.text('无法保存排序，请重试'), findsOneWidget);
      expect(
        tester
            .widget<LocalCatalogSortMenu>(find.byType(LocalCatalogSortMenu))
            .value,
        'title',
      );
      expect(library.indexScopes, hasLength(requests));
      expect(await LocalCatalogPreferences.read('songs'), 'title');
      expect(tester.takeException(), isNull);
    },
  );
}
