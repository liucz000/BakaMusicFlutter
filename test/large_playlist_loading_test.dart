import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/features/library/import_playlist_preview.dart';
import 'package:baka_music/features/library/music_input_page.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/rust/collection_order.dart';
import 'package:baka_music/services/collection_sort_preferences.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/local_collection_setup.dart';

const _count = 6000;
const _benchmark = bool.fromEnvironment('BAKA_LARGE_PLAYLIST_BENCHMARK');

Map<String, dynamic> _song(int i) => {
  'providerId': 'fixture',
  'kind': 'music',
  'id': i.isEven ? i : '$i',
  'title': 'Song ${i.toString().padLeft(5, '0')} 愛與樂',
  'artist': '歌手 ${i % 40}',
  'album': 'Album ${i % 80}',
  'duration': '3:42',
  'qualities': {
    '320k': {'size': 8000000},
    'flac': {'size': 30000000},
  },
  'providerData': {
    'songmid': 'MID-$i',
    'metadata': List.generate(8, (n) => 'provider-field-$i-$n'),
  },
};

Future<T> _measure<T>(String label, Future<T> Function() action) async {
  final watch = Stopwatch()..start();
  var previous = 0, maxGap = 0, ticks = 0;
  void sample() {
    final now = watch.elapsedMicroseconds;
    final gap = now - previous;
    if (gap > maxGap) maxGap = gap;
    previous = now;
    ticks++;
  }

  final timer = Timer.periodic(
    const Duration(milliseconds: 1),
    (_) => sample(),
  );
  try {
    return await action();
  } finally {
    sample();
    timer.cancel();
    debugPrint(
      '$label: total=${watch.elapsedMicroseconds} us, '
      'max UI event gap=$maxGap us, ticks=$ticks',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late String playlist;
  late MusicEntity remote;
  setUpAll(() async {
    await initializeLocalCollectionPlayer();
    final library = LibraryService.instance;
    playlist = await library.createPlaylist('6000 songs');
    final batch = (await LibraryDb.open()).database.batch();
    for (var i = 0; i < _count; i++) {
      final raw = jsonEncode(_song(i));
      batch.insert('playlist_tracks', {
        'playlist_id': playlist,
        'position': i ~/ 3 - 100,
        'provider_id': 'fixture',
        'track_key': jsonEncode(['music', _song(i)['id']]),
        'track_json': raw,
      });
      batch.insert('favorites', {
        'provider_id': 'fixture',
        'track_key': jsonEncode(['music', _song(i)['id']]),
        'track_json': raw,
        'added_at': i ~/ 3,
      });
    }
    await batch.commit(noResult: true);
    final bridge = RustBridge.instance;
    await bridge.importPlugin('large-playlist.js', '''
// @baka-provider 2
function songs(offset,limit){return Array.from({length:Math.min(limit,6000-offset)},(_,n)=>{const i=offset+n;return {id:i%2?String(i):i,title:'Song '+i,artist:'Artist '+i,duration:222,providerData:{fields:Array.from({length:16},(_,n)=>'field-'+i+'-'+n)}};});}
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.large.fixture',sourceId:'large.v1',name:'Large fixture',author:'Fixture author',version:'2.0.0',capabilities:['collections.members','links.resolve']},handlers:{
collections:{members:async({entity,cursor,limit})=>{const offset=cursor==null?0:Number(cursor);return {items:songs(offset,limit),nextCursor:offset+limit>=6000?null:String(offset+limit),total:6000,entity:{...entity,title:entity.id==='large-import'?'Imported 6000':'Remote 6000',worksNum:6000}};}},
links:{resolve:async()=>({id:'large-import',type:'sheet',title:'Imported 6000'})}
}};
''');
    remote = MusicEntity(
      providerId: bridge.pluginCatalog.last.id,
      kind: SearchKind.sheet,
      raw: const {'id': 1},
    );
  });

  test('6000 saved songs retain order, raw metadata and scalar IDs', () async {
    final tracks = await LibraryService.instance.playlistTracks(playlist);
    expect(tracks, hasLength(_count));
    for (var i = 0; i < _count; i++) {
      expect(tracks[i].raw['providerData'], _song(i)['providerData']);
      expect(tracks[i].id, i.isEven ? i : '$i');
    }
    final favorites = await LibraryService.instance.favorites();
    expect(favorites, hasLength(_count));
    expect(favorites.take(3).map((t) => t.id), ['5997', 5998, '5999']);
    expect(favorites.map((t) => t.id).toSet(), tracks.map((t) => t.id).toSet());
  });

  test('import conversion excludes unrelated sheet state and keeps provider fields', () async {
    final port = ReceivePort();
    addTearDown(port.close);
    final items = List.generate(_count, _song);
    final tracks = await decodeImportedPlaylistTracks({
      'ownerId': 'fixture',
      'musicList': items,
      'unrelatedState': port,
    });
    expect(tracks, hasLength(_count));
    for (var i = 0; i < tracks.length; i++) {
      expect(
        tracks[i].toPluginJson()['providerData'],
        items[i]['providerData'],
      );
      expect(tracks[i].providerId, 'fixture');
      expect(tracks[i].durationMs, 222000);
    }
  });

  test(
    '6000 remote songs retain metadata, pagination and provider IDs',
    () async {
      final discovery = PluginDiscovery(RustBridge.instance);
      var entity = remote;
      final tracks = <Track>[];
      String? cursor;
      bool end = false;
      do {
        final page = await discovery.collection(entity, cursor);
        entity = page.$1;
        tracks.addAll(page.$2);
        end = page.$3;
        cursor = page.$4;
        expect(page.$2.length, lessThanOrEqualTo(100));
      } while (cursor != null);
      expect(end, isTrue);
      expect(entity.id, 1);
      expect(entity.title, 'Remote 6000');
      expect(entity.trackCount, _count);
      expect(tracks, hasLength(_count));
      expect(tracks.first.id, 0);
      expect(tracks.last.id, '5999');
      expect(tracks.last.raw['providerData']['fields'], hasLength(16));
    },
  );

  Future<void> settleWorkers(WidgetTester tester, bool Function() ready) async {
    for (var i = 0; i < 200 && !ready(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(ready(), isTrue, reason: 'collection worker must complete');
    await tester.pumpAndSettle();
  }

  testWidgets('import preview opens a complete 6000-song lazy collection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MiuixSystemTheme(
        child: MaterialApp(home: MusicInputPage(importPlaylist: true)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'large-fixture');
    await tester.tap(find.text('解析歌单'));
    await tester.pump();
    await settleWorkers(
      tester,
      () => find.byType(ImportPlaylistPreview).evaluate().isNotEmpty,
    );
    final open = find.byKey(const ValueKey('import-open'));
    await tester.ensureVisible(open);
    await tester.pumpAndSettle();
    await tester.tap(open);
    await tester.pump();
    await settleWorkers(
      tester,
      () =>
          find.byType(CollectionView).evaluate().isNotEmpty &&
          tester
                  .widget<CollectionView>(find.byType(CollectionView))
                  .tracks
                  .length ==
              _count,
    );
    final view = tester.widget<CollectionView>(find.byType(CollectionView));
    expect(view.title, 'Imported 6000');
    expect(view.tracks.last.id, '5999');
    expect(view.onSave, isNotNull);
    expect(find.byType(MusicTrackTile).evaluate().length, lessThan(25));
    view.onBack();
    await tester.pumpAndSettle();
    expect(find.byType(ImportPlaylistPreview), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final sort in ['default', 'custom']) {
    testWidgets('6000-song saved playlist opens lazily with $sort order', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final key = collectionSortKey(
        local: true,
        ownerId: 'fixture',
        kind: SearchKind.sheet,
        id: playlist,
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, sort);
      final saved = List.generate(
        _count,
        (i) => jsonEncode(['fixture', 'music', _song(_count - i - 1)['id']]),
      );
      await prefs.setStringList('$key.custom', saved);
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: CollectionPage(
              entity: MusicEntity(
                providerId: 'fixture',
                kind: SearchKind.sheet,
                raw: {
                  'id': playlist,
                  'title': '6000 songs',
                  'trackCount': _count,
                },
              ),
              localLoader: () async {
                final result = await LibraryService.instance.playlistTracks(
                  playlist,
                );
                return result;
              },
            ),
          ),
        ),
      );
      CollectionView view() =>
          tester.widget<CollectionView>(find.byType(CollectionView));
      await settleWorkers(tester, () => view().tracks.length == _count);
      expect(view().tracks.first.id, sort == 'custom' ? '5999' : 0);
      expect(find.byType(MusicTrackTile).evaluate().length, lessThan(25));
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -800));
      await tester.pumpAndSettle();
      expect(find.byType(MusicTrackTile).evaluate().length, lessThan(25));
      final cachedRows = {
        for (final row in tester.widgetList<MusicTrackTile>(
          find.byType(MusicTrackTile),
        ))
          row.track.id: row,
      };
      for (var frame = 0; frame < 20; frame++) {
        view().controller!.jumpTo(view().controller!.offset + 1);
        await tester.pump();
      }
      for (final row in tester.widgetList<MusicTrackTile>(
        find.byType(MusicTrackTile),
      )) {
        if (cachedRows.containsKey(row.track.id)) {
          expect(row, same(cachedRows[row.track.id]));
        }
      }
      expect(tester.takeException(), isNull);
      // A changed sort must invalidate a pending restore, not replace the
      // selected order when a previous worker finishes.
      view().onSort!('default');
      view().onRefresh();
      await tester.pump();
      await settleWorkers(tester, () => view().tracks.length == _count);
      view().onSort!('custom');
      view().onSort!('default');
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();
      expect(view().sort, 'default');
      expect(view().tracks.first.id, 0);
      expect(view().tracks.last.id, '5999');

      // Exercise the shared search / edit actions against the complete saved
      // order, including a filtered drag and a return to the full collection.
      view().onSort!('custom');
      await tester.pump();
      await settleWorkers(tester, () => view().onReorder != null);
      view().onSearch!();
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Song 0599');
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
      expect(view().tracks, hasLength(10));
      view().onReorder!(0, 10);
      await tester.pumpAndSettle();
      expect(view().tracks.last.id, '5999');
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
      expect(view().tracks, hasLength(_count));
      expect(view().tracks.take(10).last.id, '5999');
      expect(view().tracks.last.id, 0);
      // Starting another worker and immediately leaving must be harmless.
      view().onSort!('default');
      view().onRefresh();
      await tester.pump();
      await settleWorkers(tester, () => view().tracks.length == _count);
      view().onSort!('custom');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }

  test('large playlist host loading measurement', () async {
    final bridge = RustBridge.instance;
    final tracks = List.generate(
      _count,
      (i) => Track.fromJson(_song(i), providerId: 'fixture'),
    );
    final saved = tracks.reversed.map(NativeCollectionOrder.identity).toList();
    final imported = <String, dynamic>{
      'ownerId': 'fixture',
      'musicList': tracks.map((t) => t.toPluginJson()).toList(),
    };
    for (var run = 0; run < 5; run++) {
      await _measure(
        'saved 6000 run $run',
        () => LibraryService.instance.playlistTracks(playlist),
      );
      await _measure(
        'favorites 6000 run $run',
        () => LibraryService.instance.favorites(),
      );
      await _measure(
        'remote 6000 run $run',
        () => PluginDiscovery(bridge).collection(remote, null),
      );
      await _measure(
        'custom sync 6000 run $run',
        () async => NativeCollectionOrder.resolve(saved, tracks),
      );
      await _measure(
        'custom worker 6000 run $run',
        () => NativeCollectionOrder.resolveAsync(saved, tracks),
      );
      await _measure(
        'import sync 6000 run $run',
        () async => [
          for (final track in tracks) Track.fromSnapshot(track.toPluginJson()),
        ],
      );
      await _measure(
        'import worker 6000 run $run',
        () => decodeImportedPlaylistTracks(imported),
      );
    }
  }, skip: !_benchmark);
}
