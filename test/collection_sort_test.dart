import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/widgets/baka_menu.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp('baka-sort-');
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final db = await LibraryDb.open();
    addTearDown(() async {
      await db.database.close();
      await directory.delete(recursive: true);
    });
    await RustBridge.ensure({});
    PlayerService.init(BakaAudioHandler(), RustBridge.instance);
  });
  testWidgets(
    'imported snapshots expose save and repeated saves keep one library playlist',
    (tester) async {
      final sheet = <String, dynamic>{
        'id': 'import-save-test',
        'ownerId': 'baka',
        'title': 'Imported snapshot',
        'isImported': true,
        'musicList': List.generate(
          1201,
          (i) => {
            'providerId': 'baka',
            'kind': 'music',
            'id': i,
            'title': 'Song $i',
          },
        ),
      };
      Future<void> open(bool allowSave) async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          MaterialApp(
            home: CollectionPage(
              entity: MusicEntity(
                providerId: 'baka',
                kind: SearchKind.sheet,
                raw: sheet,
              ),
              allowSave: allowSave,
              localLoader: () async => [
                for (final item in sheet['musicList'] as List)
                  Track.fromJson(
                    item as Map<String, dynamic>,
                    providerId: 'baka',
                  ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await open(false);
      expect(
        tester.widget<CollectionView>(find.byType(CollectionView)).onSave,
        isNull,
      );
      await open(true);
      expect(find.byTooltip('保存到我的歌单'), findsOneWidget);
      for (var i = 0; i < 2; i++) {
        final action = tester
            .widget<CollectionView>(find.byType(CollectionView))
            .onSave!;
        await tester.runAsync(() => (action as dynamic)() as Future<void>);
        await tester.pumpAndSettle();
        expect(find.byTooltip('保存到我的歌单'), findsOneWidget);
        expect(
          find.text('已保存 1201 首已加载歌曲'),
          findsOneWidget,
          reason: tester
              .widgetList<Text>(
                find.descendant(
                  of: find.byType(SnackBar),
                  matching: find.byType(Text),
                ),
              )
              .map((text) => text.data)
              .join('\n'),
        );
      }
      await tester.runAsync(() async {
        final playlists = (await LibraryService.instance.playlists())
            .where((p) => p.title == 'Imported snapshot')
            .toList();
        expect(playlists, hasLength(1));
        final tracks = await LibraryService.instance.playlistTracks(
          playlists.single.id,
        );
        expect(tracks, hasLength(1201));
        expect(tracks.last.id, 1200);
        await LibraryService.instance.deletePlaylist(playlists.single.id);
      });
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'custom drag persists, preserves default order and supports filtered moves',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(400, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final tracks = [
        Track(providerId: 'baka', id: 1, title: 'Match A'),
        Track(providerId: 'baka', id: 2, title: 'Hidden'),
        Track(providerId: 'baka', id: 3, title: 'Match B'),
      ];
      Future<void> open({String id = 'custom'}) async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          MaterialApp(
            home: CollectionPage(
              entity: MusicEntity(
                providerId: 'baka',
                kind: SearchKind.sheet,
                raw: {'id': id, 'title': 'Playlist'},
              ),
              localLoader: () async => tracks,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      CollectionView view() =>
          tester.widget<CollectionView>(find.byType(CollectionView));
      List<Object?> ids() => view().tracks.map((t) => t.id).toList();
      await open();
      final menu = tester.widget<BakaMenu<String>>(
        find.byType(BakaMenu<String>),
      );
      expect(menu.items.any((item) => item.value == 'custom'), isTrue);
      view().onSort!('custom');
      await tester.pumpAndSettle();
      final handles = find.byType(ReorderableDragStartListener);
      expect(handles, findsNWidgets(3));
      final from = tester.getCenter(handles.first);
      final to = tester.getCenter(handles.last) + const Offset(0, 45);
      final gesture = await tester.startGesture(from);
      await gesture.moveBy(const Offset(0, 10));
      await tester.pump(const Duration(milliseconds: 100));
      for (var step = 1; step <= 10; step++) {
        await gesture.moveTo(Offset.lerp(from, to, step / 10)!);
        await tester.pump(const Duration(milliseconds: 100));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(ids(), [2, 3, 1]);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(handles, findsNothing);
      expect(view().sort, 'custom');
      expect(ids(), [2, 3, 1]);
      await tester.tap(find.byTooltip('调整顺序'));
      await tester.pumpAndSettle();
      expect(handles, findsNWidgets(3));
      await open();
      expect(view().sort, 'custom');
      expect(ids(), [2, 3, 1]);
      expect(handles, findsNothing);
      expect(find.text('完成'), findsNothing);
      view().onSort!('default');
      await tester.pumpAndSettle();
      expect(ids(), [1, 2, 3]);
      expect(handles, findsNothing);
      view().onSort!('custom');
      await tester.pumpAndSettle();
      view().onSearch!();
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Match');
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
      expect(ids(), [3, 1]);
      view().onReorder!(1, 0);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
      expect(ids(), [2, 1, 3]);
      await open(id: 'other');
      expect(view().sort, 'default');
      expect(ids(), [1, 2, 3]);
      tracks.add(Track(providerId: 'baka', id: 4, title: 'New'));
      await open();
      expect(ids(), [2, 1, 3, 4]);
      view().onRefresh();
      await tester.pumpAndSettle();
      expect(ids(), [2, 1, 3, 4]);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'landscape collection keeps filtering, order editing and one load',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(568, 320);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var loads = 0;
      final tracks = List.generate(
        100,
        (i) => Track(providerId: 'baka', id: i, title: 'Song $i'),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: CollectionPage(
            entity: const MusicEntity(
              providerId: 'baka',
              kind: SearchKind.sheet,
              raw: {'id': 'landscape-retention', 'title': 'Playlist'},
            ),
            localLoader: () async {
              loads++;
              return tracks;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      CollectionView view() =>
          tester.widget<CollectionView>(find.byType(CollectionView));
      final state = tester.state(find.byType(CollectionPage));
      final scroll = view().controller;
      expect(loads, 1);
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      expect(find.text('批量下载').hitTestable(), findsOneWidget);
      await tester.tap(find.text('刷新'));
      await tester.pumpAndSettle();
      expect(loads, 2);
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'Song 1');
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
      final field = tester.widget<TextField>(find.byType(TextField)).controller;
      view().onSort!('custom');
      await tester.pumpAndSettle();
      final ids = view().tracks.map((t) => t.id).toList();
      expect(ids, hasLength(11));
      expect(view().onReorder, isNotNull);
      for (final size in [
        const Size(844, 390),
        const Size(390, 844),
        const Size(568, 320),
      ]) {
        tester.view.physicalSize = size;
        tester.view.viewInsets = const FakeViewPadding(bottom: 160);
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(CollectionPage)), same(state));
        expect(view().controller, same(scroll));
        expect(field!.text, 'Song 1');
        expect(view().tracks.map((t) => t.id).toList(), ids);
        expect(view().onReorder, isNotNull);
        expect(loads, 2, reason: 'Only the initial load and explicit refresh');
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'collection sort survives reopening and is isolated by identity',
    (tester) async {
      SharedPreferences.setMockInitialValues({});

      Future<void> open(String id, {String platform = 'baka'}) async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          MaterialApp(
            home: CollectionPage(
              entity: MusicEntity(
                providerId: platform,
                kind: SearchKind.sheet,
                raw: {'id': id, 'title': 'Playlist'},
              ),
              localLoader: () async => [],
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      CollectionView view() =>
          tester.widget<CollectionView>(find.byType(CollectionView));

      await open('a');
      view().onSort!('reverse');
      await tester.pumpAndSettle();
      await open('b');
      expect(view().sort, 'default');
      view().onSort!('artist');
      await tester.pumpAndSettle();
      await open('a', platform: 'other');
      expect(view().sort, 'default');
      await open('a');
      expect(view().sort, 'reverse');
      view().onSort!('default');
      await tester.pumpAndSettle();
      await open('b');
      expect(view().sort, 'artist');
      await open('a');
      expect(view().sort, 'default');
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'local sync revisions refresh tracks without replacing detail state',
    (tester) async {
      final revision = ValueNotifier(0);
      var tracks = [
        Track.fromJson({'id': 1, 'title': 'Before sync'}, providerId: 'baka'),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: CollectionPage(
            entity: const MusicEntity(
              providerId: 'baka',
              kind: SearchKind.sheet,
              raw: {'id': 'sync-detail', 'title': 'Sync detail'},
            ),
            localLoader: () async => tracks,
            localRevision: revision,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final state = tester.state(find.byType(CollectionPage));
      expect(find.text('Before sync'), findsOneWidget);
      tracks = [
        Track.fromJson({'id': 2, 'title': 'After sync'}, providerId: 'baka'),
      ];
      revision.value++;
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(CollectionPage)), same(state));
      expect(find.text('Before sync'), findsNothing);
      expect(find.text('After sync'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      revision.value++;
      expect(tester.takeException(), isNull);
      revision.dispose();
    },
  );
}
