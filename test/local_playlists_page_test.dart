import 'dart:ui' show ImageByteFormat;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'support/local_collection_setup.dart';
import 'workspace_shell_test.dart' show Harness;

import 'package:baka_music/ui/adaptive/adaptive_dialog.dart';

import 'dart:async';

import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/features/collections/collection_page.dart';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/local_music/local_playlists_page.dart';
import 'package:baka_music/features/library/library_stat_card.dart';
import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/features/local_music/local_playlist_track_picker.dart';
import 'package:baka_music/features/library/library_playlist_card.dart';
import 'package:baka_music/features/library/library_playlist_editor.dart';
import 'package:baka_music/features/local_music/local_workspace_shell.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
import 'package:baka_music/ui/adaptive/app_page_transitions.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> trackJson(String id, {bool available = true}) => {
  'asset': {
    'id': id,
    'trackId': 'track-$id',
    'sourceId': 's',
    'available': available,
    'metadataRevision': 0,
    'observed': {'locator': '$id.flac', 'size': 10, 'modifiedMs': 0},
  },
  'metadata': null,
  'stale': true,
  'favorite': false,
  'position': id == 'a' ? '1' : '2',
  'sourceAvailability': available ? 'available' : 'offline',
};

class Playlists extends Fake implements LocalLibraryService {
  @override
  Future<LocalAsset> asset(String id) async =>
      LocalAsset.fromJson(trackJson(id)['asset'] as Map<String, dynamic>);
  @override
  Future<Map<String, dynamic>> trackDetails(String id) async => {
    'asset': trackJson(id)['asset'],
    'metadata': {'fileName': '$id.flac'},
    'albumGroup': null,
  };
  @override
  Future<bool> isFavorite(String trackId) async =>
      favoriteIds.contains(trackId.replaceFirst('track-', ''));
  @override
  Future<void> setFavorite({
    required String trackId,
    required String assetId,
    required bool favorite,
  }) async {
    if (favorite) {
      favoriteIds.add(assetId);
    } else {
      favoriteIds.remove(assetId);
    }
  }

  @override
  Future<int> favoriteCount() async => favoriteIds.length;

  final favoriteIds = <String>{'a', 'b'};
  String? favoriteQuery;
  int favoriteReads = 0;
  @override
  Future<List<LocalMetadataEntry>> allFavoritesPage({
    String? query,
    String? afterId,
    int limit = 50,
  }) async {
    favoriteReads++;
    favoriteQuery = query;
    return favoriteIds
        .where((id) => query == null || id.contains(query))
        .map(
          (id) =>
              LocalMetadataEntry.fromJson({...trackJson(id), 'favorite': true}),
        )
        .toList();
  }

  final titles = <String, String>{};
  final members = <String>{'a', 'b'};
  final addedTracks = <(String, List<({String trackId, String assetId})>)>[];
  Completer<void>? addPending;
  final changes = <(String, String, bool)>[];
  final moves = <(String, String, String, bool)>[];
  @override
  Future<bool> movePlaylistTrack(
    String id, {
    required String trackId,
    required String assetId,
    required String expectedPosition,
    required bool up,
  }) async {
    if (failing) throw StateError('private/path');
    moves.add((trackId, assetId, expectedPosition, up));
    return true;
  }

  bool failing = false;
  bool emptySnapshot = false;
  bool sourceOffline = false;
  Completer<LocalSource>? sourcePending;
  Completer<LocalPlaylistPlayback>? pending;
  @override
  Future<LocalPlaylistPlayback> playlistPlayback(String id) async {
    if (failing) throw StateError('private/path');
    if (pending != null) return pending!.future;
    return LocalPlaylistPlayback.fromJson({
      'tracks': emptySnapshot ? [] : List.generate(60, (i) => trackJson('$i')),
      'skipped': 1,
    });
  }

  @override
  Future<LocalPlaylist> createPlaylist(String title) async {
    if (failing || title.trim().isEmpty) throw StateError('private/path');
    titles['p'] = title.trim();
    return playlist('p');
  }

  final createdWithTrack = <(String, String, String)>[];
  Completer<void>? createPending;
  @override
  Future<LocalPlaylist> createPlaylistWithTrack(
    String title, {
    required String trackId,
    required String assetId,
  }) async {
    createdWithTrack.add((title, trackId, assetId));
    if (createPending != null) await createPending!.future;
    if (failing) throw StateError('private/path');
    titles['p'] = title;
    members
      ..clear()
      ..add(assetId);
    LocalLibraryService.playlistsRevision.value++;
    return playlist('p');
  }

  @override
  Future<LocalPlaylist> playlist(String id) async => LocalPlaylist.fromJson({
    'id': id,
    'title': titles[id]!,
    'trackCount': members.length,
  });
  @override
  Future<List<LocalPlaylist>> playlists({
    String? afterId,
    int limit = 50,
  }) async {
    if (failing) throw StateError('private/path');
    return Future.wait(titles.keys.map(playlist));
  }

  @override
  Future<void> renamePlaylist(String id, String title) async {
    titles[id] = title;
  }

  @override
  Future<void> deletePlaylist(String id) async {
    titles.remove(id);
  }

  @override
  Future<void> setPlaylistTrack(
    String id, {
    required String trackId,
    required String assetId,
    required bool present,
  }) async {
    if (failing) throw StateError('private/path');
    changes.add((id, trackId, present));
    if (present) {
      members.add(assetId);
    } else {
      members.remove(assetId);
    }
  }

  @override
  Future<int> addPlaylistTracks(
    String id,
    List<({String trackId, String assetId})> tracks,
  ) async {
    if (failing) throw StateError('private/path');
    addedTracks.add((id, List.of(tracks)));
    if (addPending != null) await addPending!.future;
    members.addAll(tracks.map((track) => track.assetId));
    LocalLibraryService.playlistsRevision.value++;
    return tracks.length;
  }

  @override
  Future<Map<String, dynamic>> browseIndex(Map<String, Object?> scope) async {
    if (scope['favorites'] == true) throw StateError('use favorite paging');
    return {
      'entries': [
        for (final id in ['a', 'b'])
          {
            'assetId': id,
            'trackId': 'track-$id',
            'sourceId': 's',
            'title': 'Song $id',
          },
      ],
      'sections': {'S': 0},
    };
  }

  @override
  Future<List<LocalMetadataEntry>> metadataByIds(List<String> ids) async =>
      ids.map((id) => LocalMetadataEntry.fromJson(trackJson(id))).toList();

  @override
  Future<List<LocalPlaylistEntry>> playlistPage(
    String id, {
    String afterPosition = '0',
    int limit = 50,
  }) async => members
      .map(
        (id) =>
            LocalPlaylistEntry.fromJson(trackJson(id, available: id == 'a')),
      )
      .toList();
  @override
  Future<LocalSource> source(String id) async {
    if (sourcePending != null) return sourcePending!.future;
    return LocalSource.fromJson({
      'id': id,
      'label': 'Music',
      'kind': 'directory',
      'grantRef': 'fixture',
      'availability': sourceOffline ? 'offline' : 'available',
      'generation': '1',
    });
  }

  @override
  Future<List<LocalMetadataEntry>> metadataPage(
    String source, {
    String? afterId,
    int limit = 100,
  }) async => [LocalMetadataEntry.fromJson(trackJson('a'))];
}

class DelayedSongDetails extends Playlists {
  final identityPending = Completer<Map<String, dynamic>>();
  @override
  Future<Map<String, dynamic>> trackDetails(String id) =>
      identityPending.future;
}

class SnapshotPlaylists extends Playlists {
  List<LocalPlaylistEntry> entries = [];
  List<Map<String, dynamic>>? playbackTracks;
  @override
  Future<List<LocalPlaylistEntry>> playlistPage(
    String id, {
    String afterPosition = '0',
    int limit = 50,
  }) async => afterPosition == '0' ? entries : [];

  @override
  Future<LocalPlaylistPlayback> playlistPlayback(String id) =>
      playbackTracks == null
      ? super.playlistPlayback(id)
      : Future.value(
          LocalPlaylistPlayback.fromJson({
            'tracks': playbackTracks,
            'skipped': 0,
          }),
        );
}

LocalPlaylistEntry namedMember(
  String assetId,
  String title, {
  bool available = true,
  String position = '1',
}) => LocalPlaylistEntry.fromJson({
  ...trackJson(assetId, available: available),
  'metadata': {
    'status': 'parsed',
    'title': title,
    'artists': ['Artist'],
    'album': 'Album',
    'durationMs': 123000,
    'quality': 'lossless',
  },
  'position': position,
});

class Routes extends NavigatorObserver {
  Route<dynamic>? last;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    last = route;
  }
}

Widget host(
  Widget child, {
  double scale = 1,
  Brightness brightness = Brightness.light,
  NavigatorObserver? observer,
}) => MiuixSystemTheme(
  child: MaterialApp(
    theme: ThemeData(
      brightness: brightness,
      pageTransitionsTheme: appPageTransitionsTheme,
    ),
    navigatorObservers: [?observer],
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: child,
  ),
);

Future<void> showPlaylistEditor(WidgetTester tester) async {
  if (find.byKey(const ValueKey('local-playlist-name')).evaluate().isNotEmpty) {
    return;
  }
  if (find.byType(CollectionView).evaluate().isNotEmpty) {
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重命名').last);
    await tester.pumpAndSettle();
    return;
  }
  if (find.byTooltip('创建歌单').evaluate().isNotEmpty) {
    await tester.scrollUntilVisible(
      find.byTooltip('创建歌单'),
      300,
      scrollable: find
          .descendant(
            of: find.byType(LocalPlaylistsPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await Scrollable.ensureVisible(
      tester.element(find.byTooltip('创建歌单')),
      alignment: .5,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('创建歌单'));
    await tester.pumpAndSettle();
    return;
  }
  final editor = find.byKey(const ValueKey('local-playlist-editor'));
  await tester.ensureVisible(editor);
  await tester.tap(
    find.descendant(of: editor, matching: find.byType(ListTile)).first,
  );
  await tester.pumpAndSettle();
}

Future<void> tapText(WidgetTester tester, String text) async {
  if (find.byType(CollectionView).evaluate().isNotEmpty) {
    if (text == '全部歌单') {
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      return;
    }
    if (text == '播放全部' || text == '刷新') {
      final target = text == '播放全部'
          ? collectionPlayAll()
          : find.byTooltip(text);
      if (text == '播放全部') {
        tester
            .widget<CollectionView>(find.byType(CollectionView))
            .controller!
            .jumpTo(0);
        await tester.pumpAndSettle();
      }
      if (text != '播放全部') await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
      return;
    }
    if (text == '删除歌单' && find.text(text).evaluate().isEmpty) {
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();
      return;
    }
    if (text == '保存名称') {
      await showPlaylistEditor(tester);
      text = '保存';
    }
  }
  if (text == '打开歌单') {
    final menu = find.byTooltip('歌单选项');
    if (menu.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        menu,
        150,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await tester.ensureVisible(menu.last);
    await tester.pumpAndSettle();
    final playlist = find.byType(LibraryPlaylistCard).last;
    await tester.ensureVisible(playlist);
    await tester.pumpAndSettle();
    await tester.tap(playlist);
    await tester.pumpAndSettle();
    return;
  }
  if (text == '刷新' && find.byType(LocalTrackList).evaluate().isNotEmpty) {
    await tester.ensureVisible(find.byTooltip('刷新'));
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    return;
  }
  if (['创建', '创建并添加', '保存名称', '删除歌单', '刷新'].contains(text) &&
      find.text(text).evaluate().isEmpty) {
    await showPlaylistEditor(tester);
  }
  if (['上移', '下移', '从列表移除'].contains(text) &&
      find.text(text).evaluate().isEmpty) {
    await tester.ensureVisible(find.byTooltip('歌曲选项').last);
    await tester.tap(find.byTooltip('歌曲选项').last);
    await tester.pumpAndSettle();
  }
  final target = ['打开歌单', '添加到此歌单', '播放'].contains(text)
      ? find.byTooltip(text)
      : find.text(text);
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      target,
      150,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tester.ensureVisible(target.last);
  await tester.pumpAndSettle();
  await tester.tap(target.last);
  await tester.pumpAndSettle();
}

Future<void> expectPainted(WidgetTester tester, Key key) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
  final colors = (await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
    final values = <int>[];
    for (final fx in [.2, .5, .8]) {
      for (final fy in [.2, .4, .6]) {
        final offset =
            ((image.height * fy).floor() * image.width +
                (image.width * fx).floor()) *
            4;
        values.add(
          bytes.getUint8(offset) +
              bytes.getUint8(offset + 1) +
              bytes.getUint8(offset + 2),
        );
      }
    }
    image.dispose();
    return values;
  }))!;
  expect(
    colors.any((v) => v > 15),
    isTrue,
    reason: 'Collection/menu content must remain painted, not a black frame',
  );
}

class PendingFavoritePlaylists extends Playlists {
  final counts = <Completer<int>>[];
  @override
  Future<int> favoriteCount() {
    final count = Completer<int>();
    counts.add(count);
    return count.future;
  }
}

String? favoriteCardValue(WidgetTester tester) => tester
    .widgetList<LibraryStatCard>(find.byType(LibraryStatCard))
    .singleWhere((card) => card.label == '我喜欢')
    .value;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeLocalCollectionPlayer);

  testWidgets(
    'detail reuses materialized tracks across search and editor rebuilds',
    (tester) async {
      final library = SnapshotPlaylists()..titles['p'] = 'Saved';
      library.entries = [
        namedMember('a', '繁體音樂'),
        namedMember('b', 'Other', position: '2'),
      ];
      await tester.pumpWidget(
        host(
          LocalPlaylistsPage(
            library: library,
            initialPlaylist: await library.playlist('p'),
            onPlay: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      CollectionView view() =>
          tester.widget<CollectionView>(find.byType(CollectionView));
      final original = view().tracks;
      expect(original.map((track) => track.raw['assetId']), ['a', 'b']);
      view().onSearch!();
      await tester.pumpAndSettle();
      expect(view().tracks, same(original));
      final search = find.descendant(
        of: find.byType(CollectionView),
        matching: find.byType(TextField),
      );
      await tester.enterText(search, ' İ ');
      await tester.pumpAndSettle();
      expect(
        view().tracks,
        original.where(
          (track) => collectionTrackMatches(track, ' İ '.trim().toLowerCase()),
        ),
      );
      await tester.enterText(search, '繁体音乐');
      await tester.pumpAndSettle();
      final filtered = view().tracks;
      expect(filtered, [original.first]);
      expect(filtered.single, same(original.first));
      view().onExtraAction!('rename');
      await tester.pumpAndSettle();
      expect(view().tracks, same(filtered));
      await tester.enterText(
        find.byKey(const ValueKey('local-playlist-name')),
        'Unsaved',
      );
      expect(view().tracks, same(filtered));

      library.entries = [
        namedMember('a', 'Fresh title', available: false),
        namedMember('b', 'Other', position: '2'),
      ];
      LocalLibraryService.playlistsRevision.value++;
      await tester.pumpAndSettle();
      expect(view().tracks, isEmpty);
      await tester.tap(find.text('取消').last);
      await tester.pumpAndSettle();
      await tester.enterText(search, 'fresh');
      await tester.pumpAndSettle();
      expect(view().tracks.single.title, 'Fresh title');
      expect(view().tracks.single.id, original.first.id);
      expect(view().tracks.single.raw['assetId'], 'a');
      expect(view().tracks.single.raw['localQuality'], 'lossless');
      final row = view().itemBuilder(
        tester.element(find.byType(CollectionView)),
        0,
      ) as MusicTrackTile;
      expect(row.track, same(view().tracks.single));
      expect(row.onTap, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('detail locale change refreshes placeholder tracks and query', (
    tester,
  ) async {
    final library = Playlists()..titles['p'] = 'Saved';
    final playlist = await library.playlist('p');
    Widget page() => host(
      LocalPlaylistsPage(
        library: library,
        initialPlaylist: playlist,
        onPlay: (_) async {},
      ),
    );
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    final original = tester
        .widget<CollectionView>(find.byType(CollectionView))
        .tracks;
    activeLanguage = 'en';
    addTearDown(() => activeLanguage = 'zh-Hans');
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    final translated = tester
        .widget<CollectionView>(find.byType(CollectionView))
        .tracks;
    expect(translated, isNot(same(original)));
    expect(translated.first.title, tr('未读取标题'));
    expect(translated.first.title, isNot(original.first.title));
    expect(translated.map((track) => track.raw['assetId']), ['a', 'b']);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'sorted filtered queue keeps viewport order and fresh native metadata',
    (tester) async {
      final library = SnapshotPlaylists()..titles['p'] = 'Saved';
      library.entries = [
        namedMember('a', 'Z Song'),
        namedMember('b', 'A Song', position: '2'),
        namedMember('c', 'Other', position: '3'),
      ];
      library.playbackTracks = [
        for (final id in ['a', 'b', 'c'])
          {
            ...trackJson(id),
            'metadata': {
              'status': 'parsed',
              'title': 'Fresh $id',
              'artists': ['Latest artist'],
              'quality': 'SQ',
            },
          },
      ];
      final queued = <(List<Track>, int)>[];
      await tester.pumpWidget(
        host(
          LocalPlaylistsPage(
            library: library,
            initialPlaylist: await library.playlist('p'),
            onPlay: (_) async =>
                fail('Queue-capable page must use the native snapshot'),
            onPlayQueue: (tracks, {int startIndex = 0}) async =>
                queued.add((tracks, startIndex)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      CollectionView view() =>
          tester.widget<CollectionView>(find.byType(CollectionView));
      view().onSearch!();
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(CollectionView),
          matching: find.byType(TextField),
        ),
        'song',
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        view().onSort!('title');
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(view().tracks.map((track) => track.title), ['A Song', 'Z Song']);
      expect(view().alphabeticSections, {'A': 0, 'Z': 1});
      final row = view().itemBuilder(
        tester.element(find.byType(CollectionView)),
        1,
      ) as MusicTrackTile;
      await tester.runAsync(() async {
        row.onTap!();
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(queued, hasLength(1));
      final result = queued.single;
      expect(result.$1.map((track) => track.raw['assetId']), ['b', 'a']);
      expect(result.$1.map((track) => track.title), ['Fresh b', 'Fresh a']);
      expect(
        result.$1.every((track) => track.raw['localQuality'] == 'SQ'),
        isTrue,
      );
      expect(result.$2, 1);
      expect(tester.takeException(), isNull);
    },
  );

  for (final brightness in Brightness.values) {
    for (final size in [const Size(390, 844), const Size(844, 390)]) {
      testWidgets(
        'production nested workspace keeps editor/menu back painted $size $brightness',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final library = Playlists()..titles['p'] = 'Evening';
          final owner = Harness();
          await owner.mount(
            tester,
            brightness: brightness,
            wrap: (child) => MiuixSystemTheme(child: child),
            localBuilder: (_) => LocalWorkspaceShell(
              miniPlayer: const Text('Retained player'),
              pageBuilder: (_, index, _) => index == 2
                  ? LocalPlaylistsPage(
                      root: true,
                      library: library,
                      onPlay: (_) async {},
                    )
                  : Center(child: Text('Local tab $index')),
            ),
          );
          await tester.tap(
            find.byKey(
              ValueKey(
                size.width > size.height
                    ? 'local-navigation-rail-2'
                    : 'local-tab-2',
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.scrollUntilVisible(
            find.byTooltip('创建歌单'),
            250,
            scrollable: find
                .descendant(
                  of: find.byType(LocalPlaylistsPage),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await showPlaylistEditor(tester);
          await tester.enterText(
            find.byKey(const ValueKey('local-playlist-name')),
            'Keyboard draft',
          );
          final restingSaveBottom = tester.getBottomLeft(find.text('保存')).dy;
          final ime = size.height > 600 ? 300.0 : 150.0;
          tester.view.viewInsets = FakeViewPadding(bottom: ime);
          await tester.pumpAndSettle();
          final field = tester.getRect(
            find.byKey(const ValueKey('local-playlist-name')),
          );
          expect(field.top, greaterThanOrEqualTo(0));
          expect(field.bottom, lessThanOrEqualTo(size.height - ime));
          if (size.height > 600) {
            expect(
              restingSaveBottom - tester.getBottomLeft(find.text('保存')).dy,
              closeTo(ime, 1),
              reason: 'The production dialog must avoid IME once',
            );
          }
          expect(tester.takeException(), isNull);
          await tester.binding.handlePopRoute();
          await tester.pump();
          expect(find.byType(LocalPlaylistsPage), findsOneWidget);
          tester.view.resetViewInsets();
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<AdaptiveOverlayDialog>(
                  find.descendant(
                    of: find.byType(LibraryPlaylistEditor),
                    matching: find.byType(AdaptiveOverlayDialog),
                  ),
                )
                .show,
            false,
          );
          expect(find.byType(LocalPlaylistsPage), findsOneWidget);
          expect(find.byType(CollectionView), findsNothing);
          // Dismissing a popup must leave this tab/route intact; the next back
          // consumes tab history, without removing the workspace base route.
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.text('Local tab 0'), findsOneWidget);
          await tester.tap(
            find.byKey(
              ValueKey(
                size.width > size.height
                    ? 'local-navigation-rail-2'
                    : 'local-tab-2',
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tapText(tester, '打开歌单');
          await tester.ensureVisible(find.byTooltip('歌曲选项').last);
          await tester.tap(find.byTooltip('歌曲选项').last);
          await tester.pumpAndSettle();
          expect(find.text('加入歌单'), findsOneWidget);
          await tester.binding.handlePopRoute();
          await tester.pump();
          expect(find.byType(CollectionView), findsOneWidget);
          await tester.pumpAndSettle();
          expect(find.text('加入歌单'), findsNothing);
          await tester.tap(find.byTooltip('歌曲选项').last);
          await tester.pumpAndSettle();
          Future<void> gesture(String method, [double progress = 0]) async {
            await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
              'flutter/backgesture',
              const StandardMethodCodec().encodeMethodCall(
                MethodCall(method, {
                  'touchOffset': [5.0 + progress * 300, 160.0],
                  'progress': progress,
                  'swipeEdge': 0,
                }),
              ),
              (_) {},
            );
          }

          await gesture('startBackGesture');
          await gesture('updateBackGestureProgress', .25);
          await tester.pump(const Duration(milliseconds: 80));
          expect(find.byType(CollectionView), findsOneWidget);
          await gesture('cancelBackGesture');
          await tester.pumpAndSettle();
          expect(find.text('加入歌单'), findsOneWidget);
          await gesture('startBackGesture');
          await gesture('updateBackGestureProgress', .8);
          await tester.pump(const Duration(milliseconds: 80));
          expect(find.byType(CollectionView), findsOneWidget);
          await gesture('commitBackGesture');
          await tester.pump();
          expect(find.byType(CollectionView), findsOneWidget);
          await tester.pumpAndSettle();
          expect(find.text('加入歌单'), findsNothing);

          expect(find.byType(CollectionView), findsOneWidget);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.byType(LocalPlaylistsPage), findsOneWidget);
          expect(find.byType(CollectionView), findsNothing);
          expect(tester.takeException(), isNull);
          await owner.finish(tester);
        },
      );
    }
  }

  testWidgets(
    'root favorites count includes zero and follows favorite changes',
    (tester) async {
      final library = Playlists();
      await tester.pumpWidget(
        host(
          LocalPlaylistsPage(
            root: true,
            library: library,
            onPlay: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(favoriteCardValue(tester), '2 首');
      expect(library.favoriteReads, 0);
      library.favoriteIds.add('c');
      LocalLibraryService.favoritesRevision.value++;
      await tester.pumpAndSettle();
      expect(favoriteCardValue(tester), '3 首');
      library.favoriteIds.clear();
      LocalLibraryService.favoritesRevision.value++;
      await tester.pumpAndSettle();
      expect(favoriteCardValue(tester), '0 首');
    },
  );

  testWidgets('favorite totals reject stale reads and recover through retry', (
    tester,
  ) async {
    final library = PendingFavoritePlaylists();
    await tester.pumpWidget(
      host(
        LocalPlaylistsPage(root: true, library: library, onPlay: (_) async {}),
      ),
    );
    await tester.pumpAndSettle();
    LocalLibraryService.favoritesRevision.value++;
    library.counts.last.complete(3);
    await tester.pumpAndSettle();
    library.counts.first.complete(1);
    await tester.pumpAndSettle();
    expect(favoriteCardValue(tester), '3 首');
    LocalLibraryService.favoritesRevision.value++;
    library.counts.last.completeError(StateError('unavailable'));
    await tester.pumpAndSettle();
    expect(favoriteCardValue(tester), '3 首');
    await tester.ensureVisible(find.text('重试'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('重试'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    await tester.runAsync(() async {
      library.counts.last.complete(4);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(favoriteCardValue(tester), '4 首');
    expect(find.text('重试'), findsNothing);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
  });

  testWidgets(
    'leaving detail during song info load cannot attach an orphan menu',
    (tester) async {
      final library = DelayedSongDetails()..titles['p'] = 'Evening';
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            navigatorKey: nav,
            home: const Scaffold(body: Text('Library origin')),
          ),
        ),
      );
      nav.currentState!.push(
        AdaptivePageRoute<void>(
          builder: (_) => LocalPlaylistsPage(
            library: library,
            initialPlaylist: LocalPlaylist.fromJson({
              'id': 'p',
              'title': 'Evening',
              'trackCount': 2,
            }),
            onPlay: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('歌曲选项').last);
      await tester.pump();
      nav.currentState!.pop();
      await tester.pumpAndSettle();
      library.identityPending.complete({
        'asset': {'trackId': 'track-b', 'sourceId': 's'},
        'metadata': {'fileName': 'b.flac'},
        'albumGroup': null,
      });
      await tester.pumpAndSettle();
      expect(find.text('Library origin'), findsOneWidget);
      expect(find.text('加入歌单'), findsNothing);
      expect(find.byType(BottomSheet), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in [const Size(390, 844), const Size(844, 390)]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'song menu back retains detail and origin $size $brightness',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final library = Playlists()..titles['p'] = 'Evening';
          final nav = GlobalKey<NavigatorState>();
          const capture = ValueKey('song-menu-back-frame');
          await tester.pumpWidget(
            MiuixSystemTheme(
              child: RepaintBoundary(
                key: capture,
                child: MaterialApp(
                  navigatorKey: nav,
                  theme: ThemeData(
                    brightness: brightness,
                    platform: TargetPlatform.android,
                    pageTransitionsTheme: appPageTransitionsTheme,
                  ),
                  home: const Scaffold(body: Text('Library origin')),
                ),
              ),
            ),
          );
          nav.currentState!.push(
            AdaptivePageRoute<void>(
              builder: (_) => LocalPlaylistsPage(
                library: library,
                initialPlaylist: LocalPlaylist.fromJson({
                  'id': 'p',
                  'title': 'Evening',
                  'trackCount': 2,
                }),
                onPlay: (_) async {},
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.byTooltip('歌曲选项').last);
          await tester.tap(find.byTooltip('歌曲选项').last);
          await tester.pumpAndSettle();
          expect(find.text('加入歌单'), findsOneWidget);
          await expectPainted(tester, capture);
          Future<void> event(String method, [double progress = 0]) async {
            await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
              'flutter/backgesture',
              const StandardMethodCodec().encodeMethodCall(
                MethodCall(method, {
                  'touchOffset': [5.0 + progress * 300, 160.0],
                  'progress': progress,
                  'swipeEdge': 0,
                }),
              ),
              (_) {},
            );
          }

          await event('startBackGesture');
          await event('updateBackGestureProgress', .25);
          await tester.pump(const Duration(milliseconds: 80));
          await expectPainted(tester, capture);
          await event('cancelBackGesture');
          await tester.pumpAndSettle();
          expect(find.text('加入歌单'), findsOneWidget);
          await event('startBackGesture');
          await event('updateBackGestureProgress', .8);
          await tester.pump(const Duration(milliseconds: 80));
          await expectPainted(tester, capture);
          await event('commitBackGesture');
          await tester.pump();
          await expectPainted(tester, capture);
          await tester.pump(const Duration(milliseconds: 80));
          await expectPainted(tester, capture);
          await tester.pumpAndSettle();
          expect(find.text('加入歌单'), findsNothing);
          expect(find.byType(CollectionView), findsOneWidget);
          await tester.binding.handlePopRoute();
          await tester.pump();
          await expectPainted(tester, capture);
          await tester.pumpAndSettle();
          expect(find.text('Library origin'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'playlist menu opens rename and keeps deletion behind confirmation',
    (tester) async {
      final library = Playlists()..titles['p'] = 'Evening';
      await tester.pumpWidget(
        host(LocalPlaylistsPage(library: library, onPlay: (_) async {})),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('歌单选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重命名'));
      await tester.pumpAndSettle();
      final name = find.byKey(const ValueKey('local-playlist-name'));
      await tester.ensureVisible(name);
      await tester.pumpAndSettle();
      await tester.enterText(name, 'Quiet evening');
      await tapText(tester, '保存名称');
      expect(library.titles['p'], 'Quiet evening');
      await tapText(tester, '全部歌单');
      await tester.ensureVisible(find.byTooltip('歌单选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('歌单选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(library.titles['p'], 'Quiet evening');
      await tapText(tester, '取消');
      expect(library.titles['p'], 'Quiet evening');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('playlist detail refresh action displays its refresh icon', (
    tester,
  ) async {
    final library = Playlists()..titles['p'] = 'Evening';
    await tester.pumpWidget(
      host(
        LocalPlaylistsPage(
          library: library,
          initialPlaylist: await library.playlist('p'),
          onPlay: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    expect(find.text('刷新'), findsOneWidget);
    expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('library playlist menu opens multi-select add songs picker', (
    tester,
  ) async {
    final library = Playlists()
      ..titles['p'] = 'Evening'
      ..members.clear()
      ..addPending = Completer<void>();
    await tester.pumpWidget(
      host(
        LocalPlaylistsPage(root: true, library: library, onPlay: (_) async {}),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('歌单选项'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('歌单选项'));
    await tester.pumpAndSettle();
    expect(find.text('打开歌单'), findsNothing);
    await tester.tap(find.text('添加歌曲'));
    await tester.pumpAndSettle();

    expect(find.byType(LocalPlaylistTrackPicker), findsOneWidget);
    final first = find.byKey(const ValueKey('local-track-track-a'));
    final second = find.byKey(const ValueKey('local-track-track-b'));
    await tester.tap(first);
    await tester.tap(second);
    await tester.pumpAndSettle();
    expect(find.text('已选 2 首，最多 1000 首'), findsOneWidget);
    await tester.tap(find.text('添加到“Evening”'));
    await tester.pump();
    expect(find.byType(Checkbox), findsNWidgets(2));
    expect(
      tester.widgetList<Checkbox>(find.byType(Checkbox)).every((c) => c.value!),
      isTrue,
    );
    await tester.tap(first);
    await tester.tap(find.text('添加到“Evening”'));
    await tester.pump();
    expect(find.text('已选 2 首，最多 1000 首'), findsOneWidget);
    expect(library.addedTracks, hasLength(1));
    library.addPending!.complete();
    await tester.pumpAndSettle();

    expect(find.byType(LocalPlaylistTrackPicker), findsNothing);
    expect(library.addedTracks, hasLength(1));
    expect(library.addedTracks.single.$1, 'p');
    expect(library.addedTracks.single.$2, [
      (trackId: 'track-a', assetId: 'a'),
      (trackId: 'track-b', assetId: 'b'),
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('batch add completion during back keeps the origin route', (
    tester,
  ) async {
    final library = Playlists()
      ..titles['p'] = 'Evening'
      ..addPending = Completer<void>();
    final playlist = await library.playlist('p');
    await tester.pumpWidget(
      host(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push<int>(
              AdaptivePageRoute<int>(
                builder: (_) => LocalPlaylistTrackPicker(
                  library: library,
                  playlist: playlist,
                ),
              ),
            ),
            child: const Text('Origin'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Origin'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('local-track-track-a')));
    await tester.pump();
    await tester.tap(find.text('添加到“Evening”'));
    await tester.pump();
    await tester.binding.handlePopRoute();
    library.addPending!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(LocalPlaylistTrackPicker), findsNothing);
    expect(find.text('Origin'), findsOneWidget);
    expect(library.addedTracks, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  for (final language in ['en', 'zh-Hant']) {
    testWidgets(
      'batch track picker keeps selection after failure in $language',
      (tester) async {
        activeLanguage = language;
        addTearDown(() => activeLanguage = 'zh-Hans');
        final english = language == 'en';
        final library = Playlists()..titles['p'] = 'Evening';
        final playlist = await library.playlist('p');
        await tester.pumpWidget(
          host(
            Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push<int>(
                  AdaptivePageRoute<int>(
                    builder: (_) => LocalPlaylistTrackPicker(
                      library: library,
                      playlist: playlist,
                    ),
                  ),
                ),
                child: const Text('Origin'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Origin'));
        await tester.pumpAndSettle();
        expect(find.text(english ? 'Add songs' : '新增歌曲'), findsWidgets);
        await tester.tap(find.byKey(const ValueKey('local-track-track-a')));
        await tester.pumpAndSettle();
        final action = find.text(english ? 'Add to “Evening”' : '新增至「Evening」');
        library.failing = true;
        await tester.tap(action);
        await tester.pumpAndSettle();
        expect(
          find.text(
            english ? 'Could not add songs. Try again.' : '新增歌曲失敗，請重試。',
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            english ? 'Selected 1 (up to 1,000)' : '已選取 1 首，最多 1,000 首',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('private/path'), findsNothing);
        library.failing = false;
        await tester.tap(action);
        await tester.pumpAndSettle();
        expect(find.byType(LocalPlaylistTrackPicker), findsNothing);
        expect(library.addedTracks.single.$2, [
          (trackId: 'track-a', assetId: 'a'),
        ]);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'create and add playlist translates controls but preserves its name in $language',
      (tester) async {
        activeLanguage = language;
        addTearDown(() => activeLanguage = 'zh-Hans');
        final english = language == 'en';
        final library = Playlists();
        await tester.pumpWidget(
          host(
            LocalPlaylistsPage(
              library: library,
              onPlay: (_) async {},
              addEntry: LocalMetadataEntry.fromJson(trackJson('a')),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(english ? 'Add to local playlist' : '加入本機歌單'),
          findsOneWidget,
        );
        expect(find.text(english ? 'Create playlist' : '建立歌單'), findsOneWidget);
        await showPlaylistEditor(tester);
        await tester.enterText(
          find.byKey(const ValueKey('local-playlist-name')),
          '用户歌单 🎵',
        );
        final action = find.text(english ? 'Create and add' : '建立並加入');
        await tester.ensureVisible(action);
        await tester.tap(action);
        await tester.pumpAndSettle();
        expect(library.createdWithTrack, [('用户歌单 🎵', 'track-a', 'a')]);
        expect(library.titles['p'], '用户歌单 🎵');
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'new destination creates and adds once then returns to the song list',
    (tester) async {
      final library = Playlists();
      var result = false;
      var plays = 0;
      await tester.pumpWidget(
        host(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result =
                    await Navigator.of(context).push<bool>(
                      AdaptivePageRoute<bool>(
                        builder: (_) => LocalPlaylistsPage(
                          library: library,
                          onPlay: (_) async => plays++,
                          addEntry: LocalMetadataEntry.fromJson(
                            trackJson('b', available: false),
                          ),
                        ),
                      ),
                    ) ==
                    true;
              },
              child: const Text('Add song'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Add song'));
      await tester.pumpAndSettle();
      await tapText(tester, '创建并添加');
      expect(find.text('请输入歌单名称'), findsOneWidget);
      expect(library.createdWithTrack, isEmpty);
      await tester.enterText(
        find.byKey(const ValueKey('local-playlist-name')),
        '  Quiet evening  ',
      );
      library.failing = true;
      await tapText(tester, '创建并添加');
      expect(find.text('歌单操作失败，请重试。'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('local-playlist-name')),
            )
            .controller!
            .text,
        '  Quiet evening  ',
      );
      expect(library.titles, isEmpty);
      expect(result, false);
      library.failing = false;
      library.createPending = Completer<void>();
      await tester.tap(find.text('创建并添加'));
      await tester.pump();
      await tester.tap(find.text('创建并添加'));
      await tester.pump();
      expect(library.createdWithTrack, [
        ('Quiet evening', 'track-b', 'b'),
        ('Quiet evening', 'track-b', 'b'),
      ]);
      library.createPending!.complete();
      await tester.pumpAndSettle();
      expect(result, true);
      expect(find.byType(LocalPlaylistsPage), findsNothing);
      expect(library.titles['p'], 'Quiet evening');
      expect(library.members, {'b'});
      expect(plays, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'late create completion after back does not pop the origin route',
    (tester) async {
      final library = Playlists()..createPending = Completer<void>();
      final routes = Routes();
      await tester.pumpWidget(
        host(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                AdaptivePageRoute<bool>(
                  builder: (_) => LocalPlaylistsPage(
                    library: library,
                    onPlay: (_) async {},
                    addEntry: LocalMetadataEntry.fromJson(trackJson('a')),
                  ),
                ),
              ),
              child: const Text('Origin'),
            ),
          ),
          observer: routes,
        ),
      );
      await tester.tap(find.text('Origin'));
      await tester.pumpAndSettle();
      await showPlaylistEditor(tester);
      await tester.enterText(
        find.byKey(const ValueKey('local-playlist-name')),
        'Saved',
      );
      await tester.tap(find.text('创建并添加'));
      await tester.pump();
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      final route = routes.last;
      library.createPending!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Origin'), findsOneWidget);
      expect(routes.last, same(route));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('playlist title opens the same detail as its arrow', (
    tester,
  ) async {
    final library = Playlists()..titles['p'] = 'Whole card';
    await tester.pumpWidget(
      host(LocalPlaylistsPage(library: library, onPlay: (_) async {})),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Whole card'));
    await tester.tap(find.text('Whole card'));
    await tester.pumpAndSettle();
    expect(find.byType(CollectionView), findsOneWidget);
    expect(find.byTooltip('返回'), findsOneWidget);
    expect(find.byTooltip('播放'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'leaving full screen detail cancels pending playback and retains root playlist page',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final library = Playlists()..titles['p'] = 'Saved';
      final source = await library.source('s');
      var plays = 0;
      await tester.pumpWidget(
        host(
          LocalWorkspaceShell(
            miniPlayer: const SizedBox(),
            pageBuilder: (_, index, select) => index == 2
                ? LocalPlaylistsPage(
                    root: true,
                    library: library,
                    onPlay: (_) async => plays++,
                    onPlayQueue: (_, {int startIndex = 0}) async => plays++,
                  )
                : const SizedBox(),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('local-tab-2')));
      await tester.pumpAndSettle();
      await tapText(tester, '打开歌单');
      final state = tester.state(
        find.byType(LocalPlaylistsPage, skipOffstage: false).first,
      );
      await tapText(tester, '播放全部');
      library.sourcePending = Completer<LocalSource>();
      await tapText(tester, '开始播放');
      await tapText(tester, '全部歌单');
      await tester.tap(find.byKey(const ValueKey('local-tab-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('local-tab-2')));
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(LocalPlaylistsPage)), same(state));
      await tapText(tester, '打开歌单');
      library.sourcePending!.complete(source);
      await tester.pumpAndSettle();
      expect(plays, 0);
      library.sourcePending = null;
      await tapText(tester, '播放全部');
      await tapText(tester, '开始播放');
      expect(plays, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'retained playlist page refreshes committed changes without losing draft or playing',
    (tester) async {
      final library = Playlists();
      var plays = 0;
      await tester.pumpWidget(
        host(
          LocalPlaylistsPage(
            root: true,
            library: library,
            onPlay: (_) async => plays++,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await showPlaylistEditor(tester);
      await tester.enterText(
        find.byKey(const ValueKey('local-playlist-name')),
        'Unsaved draft',
      );
      library.titles['external'] = 'Created from library';
      LocalLibraryService.playlistsRevision.value++;
      await tester.pumpAndSettle();
      expect(find.text('Created from library'), findsOneWidget);
      expect(find.text('Unsaved draft'), findsOneWidget);
      if (find.text('取消').evaluate().isNotEmpty) {
        await tester.tap(find.text('取消').last);
        await tester.pumpAndSettle();
      }
      await tapText(tester, '打开歌单');
      await showPlaylistEditor(tester);
      await tester.enterText(
        find.byKey(const ValueKey('local-playlist-name')),
        'Rename draft',
      );
      library.members.add('c');
      LocalLibraryService.playlistsRevision.value++;
      await tester.pumpAndSettle();
      expect(
        tester.widget<CollectionView>(find.byType(CollectionView)).count,
        3,
      );
      expect(find.text('Rename draft'), findsOneWidget);
      expect(plays, 0);
      await tester.pumpWidget(const SizedBox());
      LocalLibraryService.playlistsRevision.value++;
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'playlist favorites use global search, refresh and retain manual draft on return',
    (tester) async {
      final library = Playlists();
      final routes = Routes();
      var plays = 0;
      await tester.pumpWidget(
        host(
          LocalPlaylistsPage(
            root: true,
            library: library,
            onPlay: (_) async => plays++,
          ),
          observer: routes,
        ),
      );
      await tester.pumpAndSettle();
      await showPlaylistEditor(tester);
      await tester.enterText(
        find.byKey(const ValueKey('local-playlist-name')),
        'Draft playlist',
      );
      if (find.text('取消').evaluate().isNotEmpty) {
        await tester.tap(find.text('取消').last);
        await tester.pumpAndSettle();
      }
      await tapText(tester, '我喜欢');
      expect(routes.last, isA<AdaptivePageRoute<void>>());
      expect(
        tester.widget<LocalTrackList>(find.byType(LocalTrackList)).source,
        isNull,
      );
      // One representative-cover read precedes the detail list read.
      expect(library.favoriteReads, 2);
      expect(plays, 0);
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'a');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(library.favoriteQuery, 'a');
      final reads = library.favoriteReads;
      library.favoriteIds.clear();
      LocalLibraryService.favoritesRevision.value++;
      await tester.pumpAndSettle();
      expect(library.favoriteReads, greaterThan(reads));
      expect(library.favoriteQuery, 'a');
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      await showPlaylistEditor(tester);
      expect(find.text('Draft playlist'), findsOneWidget);
      expect(plays, 0);
    },
  );

  testWidgets(
    'add-to-playlist picker does not offer favorites as a manual destination',
    (tester) async {
      await tester.pumpWidget(
        host(
          LocalPlaylistsPage(
            library: Playlists(),
            onPlay: (_) async {},
            addEntry: LocalMetadataEntry.fromJson(trackJson('a')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('我喜欢'), findsNothing);
    },
  );

  testWidgets('playlist tab root has no route back action', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: LocalPlaylistsPage(
            root: true,
            library: Playlists(),
            onPlay: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('音乐库'), findsWidgets);
    expect(find.byTooltip('返回'), findsNothing);
    expect(find.byTooltip('创建歌单'), findsOneWidget);
  });

  testWidgets('reorder sends stable identity even offline without playback', (
    tester,
  ) async {
    final library = Playlists()..titles['p'] = 'Saved';
    await tester.pumpWidget(
      host(
        LocalPlaylistsPage(
          library: library,
          onPlay: (_) async {
            fail('reorder must not play');
          },
          onPlayQueue: (_, {int startIndex = 0}) async {
            fail('reorder must not replace queue');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tapText(tester, '打开歌单');
    await tapText(tester, '上移');
    expect(library.moves.single, ('track-b', 'b', '2', true));
    library.failing = true;
    await tapText(tester, '下移');
    expect(library.moves, hasLength(1));
    expect(find.text('歌单操作失败，请重试。'), findsOneWidget);
  });

  testWidgets(
    'playlist source changes block single and confirmed whole playback',
    (tester) async {
      final library = Playlists()..titles['p'] = 'Saved';
      var singles = 0, queues = 0;
      await tester.pumpWidget(
        host(
          LocalPlaylistsPage(
            library: library,
            onPlay: (_) async {
              singles++;
            },
            onPlayQueue: (_, {int startIndex = 0}) async {
              queues++;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tapText(tester, '打开歌单');
      library.sourceOffline = true;
      final play = find
          .byWidgetPredicate((w) => w is IconButton && w.tooltip == '播放')
          .first;
      await tester.ensureVisible(play);
      await tester.pumpAndSettle();
      await tester.tap(play);
      await tester.pumpAndSettle();
      expect(singles, 0);
      expect(find.text('歌单操作失败，请重试。'), findsOneWidget);
      library.sourceOffline = false;
      await tapText(tester, '播放全部');
      library.sourceOffline = true;
      await tapText(tester, '开始播放');
      expect(queues, 0);
      expect(find.text('歌单操作失败，请重试。'), findsOneWidget);
      library.sourceOffline = false;
      await tapText(tester, '播放全部');
      await tapText(tester, '开始播放');
      expect(queues, 1);
    },
  );
  testWidgets(
    'leaving during confirmed playlist source check cannot start playback',
    (tester) async {
      final library = Playlists()..titles['p'] = 'Saved';
      final source = await library.source('s');
      var queues = 0;
      await tester.pumpWidget(
        host(
          LocalPlaylistsPage(
            library: library,
            onPlay: (_) async {},
            onPlayQueue: (_, {int startIndex = 0}) async {
              queues++;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tapText(tester, '打开歌单');
      await tapText(tester, '播放全部');
      library.sourcePending = Completer<LocalSource>();
      await tapText(tester, '开始播放');
      await tapText(tester, '全部歌单');
      library.sourcePending!.complete(source);
      await tester.pumpAndSettle();
      expect(queues, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('leaving while snapshot loads does not play or open a dialog', (
    tester,
  ) async {
    final library = Playlists()..titles['p'] = 'Evening';
    library.pending = Completer<LocalPlaylistPlayback>();
    var calls = 0;
    await tester.pumpWidget(
      host(
        LocalPlaylistsPage(
          library: library,
          onPlay: (_) async {},
          onPlayQueue: (_, {int startIndex = 0}) async {
            calls++;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tapText(tester, '打开歌单');
    await tapText(tester, '播放全部');
    await tapText(tester, '全部歌单');
    library.pending!.complete(
      LocalPlaylistPlayback.fromJson({
        'tracks': [trackJson('a')],
        'skipped': 0,
      }),
    );
    await tester.pumpAndSettle();
    expect(calls, 0);
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'whole snapshot requires confirmation and preserves queue on cancel empty or failure',
    (tester) async {
      final library = Playlists()..titles['p'] = 'Evening';
      final queues = <List<Track>>[];
      await tester.pumpWidget(
        host(
          LocalPlaylistsPage(
            library: library,
            onPlay: (_) async {},
            onPlayQueue: (tracks, {int startIndex = 0}) async {
              queues.add(tracks);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tapText(tester, '打开歌单');
      await tapText(tester, '播放全部');
      expect(find.textContaining('60 首歌曲，跳过 1 首'), findsOneWidget);
      expect(queues, isEmpty);
      await tapText(tester, '取消');
      expect(queues, isEmpty);
      await tapText(tester, '播放全部');
      await tapText(tester, '开始播放');
      expect(
        queues.single.map((t) => t.id),
        List.generate(60, (i) => 'track-$i'),
      );
      expect(
        queues.single.every((t) => t.providerId == Track.localProviderId),
        isTrue,
      );
      library.emptySnapshot = true;
      await tapText(tester, '播放全部');
      expect(find.text('暂无可播放曲目'), findsOneWidget);
      await tapText(tester, '确定');
      library.failing = true;
      await tapText(tester, '播放全部');
      expect(find.text('歌单操作失败，请重试。'), findsOneWidget);
      expect(queues, hasLength(1));
    },
  );

  testWidgets(
    'create rename play remove and confirmed delete use native commands',
    (tester) async {
      final library = Playlists();
      Track? played;
      await tester.pumpWidget(
        host(
          LocalPlaylistsPage(
            library: library,
            onPlay: (track) async {
              played = track;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await showPlaylistEditor(tester);
      await tester.enterText(
        find.byKey(const ValueKey('local-playlist-name')),
        'Evening',
      );
      library.failing = true;
      await tapText(tester, '创建');
      expect(find.text('歌单操作失败，请重试。'), findsOneWidget);
      expect(find.textContaining('private/path'), findsNothing);
      library.failing = false;
      await tapText(tester, '创建');
      if (find.text('取消').evaluate().isNotEmpty) {
        await tester.tap(find.text('取消').last);
        await tester.pumpAndSettle();
      }
      await tapText(tester, '打开歌单');
      await showPlaylistEditor(tester);
      await tester.enterText(
        find.byKey(const ValueKey('local-playlist-name')),
        'Renamed',
      );
      await tapText(tester, '保存名称');
      expect(library.titles['p'], 'Renamed');
      final buttons = tester
          .widgetList<IconButton>(
            find.byWidgetPredicate((w) => w is IconButton && w.tooltip == '播放'),
          )
          .toList();
      expect(buttons.last.onPressed, isNull);
      await tester.ensureVisible(find.byTooltip('播放').first);
      await tester.tap(find.byTooltip('播放').first);
      await tester.pumpAndSettle();
      expect(played?.id, 'track-a');
      expect(played?.raw['assetId'], 'a');
      await tapText(tester, '从列表移除');
      expect(library.changes.last, ('p', 'track-b', false));
      await tapText(tester, '删除歌单');
      await tapText(tester, '取消');
      expect(library.titles, isNotEmpty);
      await tapText(tester, '删除歌单');
      await tapText(tester, '删除');
      expect(library.titles, isEmpty);
      expect(find.text('还没有本地歌单'), findsOneWidget);
    },
  );

  testWidgets(
    'song search returns after creating its destination with query retained',
    (tester) async {
      final library = Playlists();
      var plays = 0;
      await tester.pumpWidget(
        host(
          Scaffold(
            body: LocalTrackList(
              library: library,
              source: null,
              onPlay: (_) async => plays++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final search = find.byType(TextField);
      await tester.enterText(search, 'a');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(library.favoriteQuery, 'a');
      final state = tester.state(find.byType(LocalTrackList));
      await tester.ensureVisible(find.byTooltip('歌曲选项'));
      await tester.tap(find.byTooltip('歌曲选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('加入歌单'));
      await tester.pumpAndSettle();
      await showPlaylistEditor(tester);
      await tester.enterText(
        find.byKey(const ValueKey('local-playlist-name')),
        'Favorite evening',
      );
      await tapText(tester, '创建并添加');
      expect(tester.state(find.byType(LocalTrackList)), same(state));
      expect(tester.widget<TextField>(search).controller!.text, 'a');
      expect(find.text('已添加到歌单'), findsOneWidget);
      expect(library.createdWithTrack.single, (
        'Favorite evening',
        'track-a',
        'a',
      ));
      expect(library.members, {'a'});
      expect(plays, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'track picker uses adaptive route and returns without changing playback',
    (tester) async {
      final library = Playlists()..titles['p'] = 'Evening';
      final observer = Routes();
      var plays = 0;
      await tester.pumpWidget(
        host(
          Scaffold(
            body: LocalTrackList(
              library: library,
              source: 's',
              onPlay: (_) async {
                plays++;
              },
            ),
          ),
          observer: observer,
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('歌曲选项').first);
      await tester.tap(find.byTooltip('歌曲选项').first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('加入歌单'));
      await tester.tap(find.text('加入歌单'));
      await tester.pump();
      expect(observer.last, isA<AdaptivePageRoute<bool>>());
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(milliseconds: 80));
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
      await tapText(tester, '添加到此歌单');
      expect(library.changes.single, ('p', 'track-a', true));
      expect(find.byType(LocalTrackList), findsOneWidget);
      expect(find.text('已添加到歌单'), findsOneWidget);
      expect(plays, 0);
    },
  );

  for (final size in [const Size(320, 900), const Size(844, 390)]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'create-and-add controls fit 200 percent at $size / $brightness',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final library = Playlists();
          await tester.pumpWidget(
            host(
              LocalPlaylistsPage(
                library: library,
                onPlay: (_) async {},
                addEntry: LocalMetadataEntry.fromJson(trackJson('a')),
              ),
              scale: 2,
              brightness: brightness,
            ),
          );
          await tester.pumpAndSettle();
          await tapText(tester, '创建并添加');
          await tester.ensureVisible(find.text('请输入歌单名称'));
          await tester.pumpAndSettle();
          expect(find.text('请输入歌单名称'), findsOneWidget);
          expect(library.createdWithTrack, isEmpty);
          expect(tester.takeException(), isNull);
        },
      );
      testWidgets('playlist controls fit 200 percent at $size / $brightness', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final library = Playlists();
        await tester.pumpWidget(
          host(
            LocalPlaylistsPage(library: library, onPlay: (_) async {}),
            scale: 2,
            brightness: brightness,
          ),
        );
        await tester.pumpAndSettle();
        await showPlaylistEditor(tester);
        await tester.enterText(
          find.byKey(const ValueKey('local-playlist-name')),
          'Playlist',
        );
        await tapText(tester, '创建');
        await tapText(tester, '打开歌单');
        await tapText(tester, '删除歌单');
        await tapText(tester, '取消');
        expect(tester.takeException(), isNull);
      });
    }
  }
}
