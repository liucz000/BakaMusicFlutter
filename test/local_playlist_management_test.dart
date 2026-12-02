import 'dart:async';

import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/features/library/library_playlist_card.dart';
import 'package:baka_music/features/library/library_playlist_management.dart';
import 'package:baka_music/features/local_music/local_playlists_page.dart';
import 'package:baka_music/features/local_music/local_workspace_shell.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'local_playlists_page_test.dart' show Playlists;
import 'support/local_collection_setup.dart';
import 'workspace_shell_test.dart' show Harness;

class ManagedPlaylists extends Playlists {
  ManagedPlaylists() {
    titles.addAll({'p': 'Evening', 'q': 'Journey', 'r': 'Weekend'});
  }
  final order = ['p', 'q', 'r'];
  final removedPlaylists = <List<String>>[];
  final savedOrders = <List<String>>[];
  final removedTracks = <List<({String trackId, String assetId})>>[];
  Completer<void>? heldWrite;
  bool rejectWrite = false;
  @override
  Future<List<LocalPlaylist>> playlists({String? afterId, int limit = 50}) =>
      Future.wait(order.where(titles.containsKey).map(playlist));
  @override
  Future<void> savePlaylistOrder(List<String> ids) async {
    savedOrders.add(List.of(ids));
    await heldWrite?.future;
    if (rejectWrite) throw StateError('write_failed');
    order
      ..clear()
      ..addAll(ids);
  }

  @override
  Future<int> deletePlaylists(List<String> ids) async {
    await heldWrite?.future;
    if (rejectWrite) throw StateError('write_failed');
    removedPlaylists.add(List.of(ids));
    for (final id in ids) {
      titles.remove(id);
      order.remove(id);
    }
    return ids.length;
  }

  @override
  Future<int> removePlaylistTracks(
    String id,
    List<({String trackId, String assetId})> tracks,
  ) async {
    await heldWrite?.future;
    if (rejectWrite) throw StateError('write_failed');
    removedTracks.add(List.of(tracks));
    for (final track in tracks) {
      members.remove(track.assetId);
    }
    return tracks.length;
  }
}

Future<void> settleIo(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 100)),
  );
  await tester.pumpAndSettle();
}

Future<void> mountRoot(WidgetTester tester, ManagedPlaylists library) async {
  await tester.pumpWidget(
    MiuixSystemTheme(
      child: MaterialApp(
        home: LocalPlaylistsPage(
          root: true,
          library: library,
          onPlay: (_) async => fail('Management must not play'),
        ),
      ),
    ),
  );
  await settleIo(tester);
}

Future<void> reveal(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: find
        .descendant(
          of: find.byType(LocalPlaylistsPage),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

Future<void> menuChoice(
  WidgetTester tester,
  String tooltip,
  String choice,
) async {
  await reveal(tester, find.byTooltip(tooltip));
  await tester.tap(find.byTooltip(tooltip));
  await tester.pumpAndSettle();
  await tester.tap(find.text(choice).last);
  await tester.pumpAndSettle();
}

LibraryPlaylistManagementController controller(WidgetTester tester) => tester
    .widget<LibraryPlaylistManagementHeading>(
      find.byType(LibraryPlaylistManagementHeading),
    )
    .controller;

void main() {
  setUpAll(initializeLocalCollectionPlayer);
  testWidgets('playlist swipes toggle inclusive pairs and taps do not anchor', (
    tester,
  ) async {
    final library = ManagedPlaylists();
    await mountRoot(tester, library);
    await reveal(tester, find.text('Evening'));
    await tester.longPress(find.text('Evening'));
    await tester.pumpAndSettle();
    final c = controller(tester);
    await tester.tap(find.text('Evening'));
    await tester.pumpAndSettle();
    expect(c.selectedIds, isEmpty);
    await reveal(tester, find.text('Weekend'));
    await tester.drag(find.text('Weekend'), const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(c.selectedIds, {'r'});
    await tester.drag(find.text('Evening'), const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(c.selectedIds, {'p', 'q', 'r'});
    await tester.tap(find.text('Journey'));
    await tester.pumpAndSettle();
    expect(c.selectedIds, {'p', 'r'});
    await tester.drag(find.text('Weekend'), const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(c.selectedIds, {'p'});
    c.busy = true;
    await tester.pump();
    await tester.drag(find.text('Evening'), const Offset(-100, 0));
    await tester.pump();
    expect(c.selectedIds, {'p'});
    c.busy = false;
    await tester.pump();
    await tester.drag(find.text('Evening'), const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(c.selectedIds, isEmpty);
    await tester.drag(find.text('Evening'), const Offset(-100, 0));
    await tester.pumpAndSettle();
    c.selectAll(library.order);
    await tester.pumpAndSettle();
    await tester.drag(find.text('Journey'), const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(c.selectedIds, {'p', 'r'});
    await tester.drag(find.text('Journey'), const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(c.selectedIds, {'p', 'r'});
    await tester.drag(find.text('Weekend'), const Offset(-100, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Journey'));
    await tester.pumpAndSettle();
    await tester.drag(find.text('Evening'), const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(c.selectedIds, isEmpty);
    await tester.drag(find.text('Weekend'), const Offset(-100, 0));
    await tester.pumpAndSettle();
    c.cancel();
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Journey'));
    await tester.pumpAndSettle();
    await tester.drag(find.text('Evening'), const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(c.selectedIds, {'p', 'q'});
    expect(tester.takeException(), isNull);
  });

  testWidgets('local songs preserve artwork and toggle paired swipe ranges', (
    tester,
  ) async {
    final library = ManagedPlaylists()..members.addAll({'c', 'd', 'e'});
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: LocalPlaylistsPage(
            library: library,
            initialPlaylist: await library.playlist('p'),
            onPlay: (_) async => fail('Selection must not play'),
          ),
        ),
      ),
    );
    await settleIo(tester);
    Finder row(String id) => find.byWidgetPredicate(
      (widget) => widget is MusicTrackTile && widget.track.raw['assetId'] == id,
    );
    Future<void> swipe(String id) async {
      await reveal(tester, row(id));
      await tester.drag(row(id), const Offset(-100, 0));
      await tester.pumpAndSettle();
    }

    CollectionView view() =>
        tester.widget<CollectionView>(find.byType(CollectionView));
    await reveal(tester, row('a'));
    view().onSelectionStart!();
    await tester.pumpAndSettle();
    await tester.tap(row('a'));
    await tester.pumpAndSettle();
    expect(view().selectedCount, 1);
    expect(tester.widget<MusicTrackTile>(row('a')).leading, isA<IconButton>());
    await swipe('b');
    expect(view().selectedCount, 2);
    await swipe('e');
    expect(view().selectedCount, 5);
    await reveal(tester, row('d'));
    await tester.tap(row('d'));
    await tester.pumpAndSettle();
    expect(view().selectedCount, 4);
    await swipe('b');
    expect(view().selectedCount, 3);
    await reveal(tester, row('d'));
    await tester.tap(row('d'));
    await tester.pumpAndSettle();
    await swipe('d');
    expect(view().selectedCount, 2);
    expect(tester.widget<MusicTrackTile>(row('d')).selected, isFalse);
    await swipe('e');
    expect(view().selectedCount, 1);
    await swipe('b');
    expect(view().selectedCount, 1);
    await swipe('c');
    await reveal(tester, row('d'));
    await tester.tap(row('d'));
    await tester.pumpAndSettle();
    await swipe('e');
    expect(view().selectedCount, 4);
    await swipe('c');
    expect(view().selectedCount, 3);
    await swipe('c');
    expect(view().selectedCount, 3);
    await swipe('b');
    view().onSelectAll!();
    await tester.pumpAndSettle();
    expect(view().selectedCount, 5);
    await swipe('d');
    expect(view().selectedCount, 4);
    await swipe('b');
    expect(view().selectedCount, 2);
    library.heldWrite = Completer<void>();
    library.rejectWrite = true;
    final removal = view().onBatchRemove!();
    await tester.pump();
    expect(view().selectionBusy, isTrue);
    await tester.ensureVisible(row('a'));
    await tester.drag(row('a'), const Offset(-100, 0));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(row('a'));
    await tester.pump();
    expect(view().selectedCount, 2);
    library.heldWrite!.complete();
    await removal;
    await settleIo(tester);
    expect(view().selectionBusy, isFalse);
    expect(view().selectedCount, 2);
    await swipe('a');
    expect(view().selectedCount, 1);
    view().onSelectionDone!();
    await tester.pumpAndSettle();
    view().onSelectionStart!();
    await tester.pumpAndSettle();
    await swipe('e');
    expect(view().selectedCount, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'local library sorts as draft, cancels, waits for durable save and reopens',
    (tester) async {
      final library = ManagedPlaylists();
      await mountRoot(tester, library);
      expect(find.byIcon(Icons.refresh_rounded), findsNothing);
      await menuChoice(tester, '歌单管理', '调整顺序');
      final c = controller(tester);
      c.moveToTop('r');
      await tester.pumpAndSettle();
      expect(c.draftIds, ['r', 'p', 'q']);
      expect(library.order, ['p', 'q', 'r']);
      await tester.tap(find.text('取消').first);
      await tester.pumpAndSettle();
      expect(library.savedOrders, isEmpty);
      await menuChoice(tester, '歌单管理', '调整顺序');
      controller(tester).moveToTop('r');
      await tester.pumpAndSettle();
      library.heldWrite = Completer<void>();
      await tester.tap(find.text('完成').first);
      await tester.pump();
      expect(controller(tester).busy, isTrue);
      expect(library.order, ['p', 'q', 'r']);
      library.heldWrite!.complete();
      await settleIo(tester);
      expect(find.byType(LibraryPlaylistManagementHeading), findsNothing);
      expect(library.order, ['r', 'p', 'q']);
      await tester.pumpWidget(const SizedBox.shrink());
      await mountRoot(tester, library);
      await reveal(tester, find.text('Weekend'));
      final cards = tester
          .widgetList<LibraryPlaylistCard>(find.byType(LibraryPlaylistCard))
          .toList();
      expect(cards.first.title, 'Weekend');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'hidden local owner retires a held sort and refreshes on return',
    (tester) async {
      final library = ManagedPlaylists();
      final visible = ValueNotifier(true);
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: ValueListenableBuilder<bool>(
              valueListenable: visible,
              builder: (context, enabled, child) =>
                  TickerMode(enabled: enabled, child: child!),
              child: LocalPlaylistsPage(
                root: true,
                library: library,
                onPlay: (_) async => fail('Management must not play'),
              ),
            ),
          ),
        ),
      );
      await settleIo(tester);
      await menuChoice(tester, '歌单管理', '调整顺序');
      final c = controller(tester);
      c.moveToTop('r');
      await tester.pumpAndSettle();
      library.heldWrite = Completer<void>();
      await tester.tap(find.text('完成').first);
      await tester.pump();
      expect(c.busy, isTrue);
      visible.value = false;
      await tester.pump();
      await tester.pump();
      expect(c.active, isFalse);
      library.heldWrite!.complete();
      await settleIo(tester);
      expect(library.order, ['r', 'p', 'q']);
      visible.value = true;
      await settleIo(tester);
      expect(c.active, isFalse);
      expect(c.busy, isFalse);
      await reveal(tester, find.text('Weekend'));
      expect(
        tester
            .widgetList<LibraryPlaylistCard>(find.byType(LibraryPlaylistCard))
            .first
            .title,
        'Weekend',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      visible.dispose();
    },
  );

  testWidgets(
    'long press selects, confirmed failure retains selection and retry deletes only selected',
    (tester) async {
      final library = ManagedPlaylists();
      await mountRoot(tester, library);
      await reveal(tester, find.text('Evening'));
      await tester.longPress(find.text('Evening'));
      await tester.pumpAndSettle();
      expect(controller(tester).selectedIds, {'p'});
      library.rejectWrite = true;
      await reveal(tester, find.byTooltip('删除所选歌单'));
      await tester.tap(find.byTooltip('删除所选歌单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除歌单').last);
      await settleIo(tester);
      expect(library.titles, hasLength(3));
      expect(controller(tester).selectedIds, {'p'});
      expect(find.text('删除失败，请重试'), findsOneWidget);
      library.rejectWrite = false;
      await reveal(tester, find.byTooltip('删除所选歌单'));
      await tester.tap(find.byTooltip('删除所选歌单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除歌单').last);
      await settleIo(tester);
      expect(library.removedPlaylists.single, ['p']);
      expect(library.titles.keys, containsAll(['q', 'r']));
      expect(library.members, {'a', 'b'});
      expect(find.byType(LibraryPlaylistManagementHeading), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'local shared collection title enters selection and removes stable song identities',
    (tester) async {
      final library = ManagedPlaylists();
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: LocalPlaylistsPage(
              library: library,
              initialPlaylist: await library.playlist('p'),
              onPlay: (_) async => fail('Selection must not play'),
            ),
          ),
        ),
      );
      await settleIo(tester);
      CollectionView view() =>
          tester.widget<CollectionView>(find.byType(CollectionView));
      await tester.ensureVisible(
        find.byKey(const ValueKey('collection-list-heading')),
      );
      await tester.longPress(find.textContaining('歌曲列表').first);
      await tester.pumpAndSettle();
      expect(view().selecting, isTrue);
      view().onSelectAll!();
      await tester.pumpAndSettle();
      expect(view().selectedCount, 2);
      library.rejectWrite = true;
      await view().onBatchRemove!();
      await settleIo(tester);
      expect(view().selectedCount, 2);
      expect(library.removedTracks, isEmpty);
      library.rejectWrite = false;
      await view().onBatchRemove!();
      await settleIo(tester);
      expect(library.removedTracks.single.map((track) => track.assetId), [
        'a',
        'b',
      ]);
      expect(view().selecting, isFalse);
      expect(library.members, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'production back closes confirmation then exits playlist selection then tab history',
    (tester) async {
      final library = ManagedPlaylists();
      final owner = Harness();
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await owner.mount(
        tester,
        wrap: (child) => MiuixSystemTheme(child: child),
        localBuilder: (_) => LocalWorkspaceShell(
          miniPlayer: const Text('Retained player'),
          pageBuilder: (_, index, _) => index == 2
              ? LocalPlaylistsPage(
                  root: true,
                  library: library,
                  onPlay: (_) async {},
                )
              : Text('Local tab $index'),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('local-tab-2')));
      await settleIo(tester);
      await menuChoice(tester, '歌单管理', '批量删除');
      controller(tester).selectAll(library.order);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('删除所选歌单'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(controller(tester).selectedIds, {'p', 'q', 'r'});
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(LibraryPlaylistManagementHeading), findsNothing);
      expect(find.byType(LocalPlaylistsPage), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Local tab 0'), findsOneWidget);
      expect(find.text('Retained player'), findsOneWidget);
      await owner.finish(tester);
    },
  );
}
