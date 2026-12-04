import 'support/local_tagged_flac.dart';

import 'package:baka_music/features/search/search_page.dart';

import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/widgets/track_identity_menu.dart';
import 'package:baka_music/widgets/music_track_tile.dart';

import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/features/local_music/local_playlists_page.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_media_resolver.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/widgets/track_actions.dart';
import 'package:baka_music/widgets/baka_menu.dart';
import 'package:baka_music/player/player_page.dart';
import 'package:baka_music/player/landscape_song_details.dart';
import 'package:baka_music/ui/adaptive/app_page_transitions.dart';
import 'package:baka_music/features/queue/player_queue_page.dart';
import 'package:baka_music/player/player_navigation.dart';
import 'package:baka_music/features/queue/player_queue_presenter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late LocalLibraryService library;
  late RustBridge bridge;
  late Track song, tagged;
  late ControlledAudioPlayer audio;
  late String existing;
  Future<void>? action;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    directory = await Directory.systemTemp.createTemp('baka-local-actions-');
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    await LibraryService.instance.createPlaylist('Online only');
    bridge = await RustBridge.ensureCore();
    await Directory('${directory.path}/native').create();
    library = await LocalLibraryService.open(
      bridge: bridge,
      directory: '${directory.path}/native',
    );
    final source = await library.createSource();
    final generation = await library.startScan(source);
    await library.commitBatch(
      source: source,
      generation: generation,
      sequence: '0',
      observations: [const LocalObservation(locator: 'offline.flac', size: 10)],
      complete: true,
    );
    final asset = (await library.page(source)).single;
    song = LocalMediaResolver.track(asset, title: 'Offline song');
    await library.setSourceAvailability(
      source: source,
      generation: generation,
      availability: LocalSourceAvailability.offline,
    );
    final media = await Directory('${directory.path}/originals').create();
    await File('${media.path}/original-name.flac')
        .writeAsBytes(await localTaggedFlac());
    var taggedSource = await library.registerSource(
      label: 'Fixtures',
      kind: LocalSourceKind.directory,
      grantRef: 'fixture',
    );
    taggedSource = await library.setSourceAvailability(
      source: taggedSource.id,
      generation: taggedSource.generation,
      availability: LocalSourceAvailability.available,
    );
    final root = await library.bindDirectoryImport(
      source: taggedSource.id,
      generation: taggedSource.generation,
      grantRef: 'fixture',
      directory: media.path,
    );
    final scan = await library.startDirectoryImport(
      source: taggedSource.id,
      directory: root,
    );
    var next = '0';
    while (true) {
      final step = await library.stepDirectoryImport(scan, sequence: next);
      next = step.nextSequence;
      if (step.complete) break;
    }
    await library.releaseDirectoryImport(scan);
    final taggedAsset = (await library.page(taggedSource.id)).single;
    tagged = (await LocalMediaResolver(library).resolveDetailed(
      LocalMediaResolver.track(taggedAsset, title: 'Fallback'),
    )).track;
    existing = (await library.createPlaylist('Offline set')).id;
    audio = ControlledAudioPlayer();
    audio.loaded.complete(const Duration(minutes: 3));
    PlayerService.init(BakaAudioHandler(audioPlayer: audio), bridge);
    PlayerService.instance.setLocalMediaResolver(LocalMediaResolver(library));
  });

  void actionsTest(String description, WidgetTesterCallback body) {
    testWidgets(description, (tester) async {
      try {
        await body(tester);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        for (var i = 0; i < 8; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        await tester.runAsync(
          () => library.asset(song.raw['assetId'] as String),
        );
        await tester.pump();
      }
    });
  }

  tearDownAll(() async {
    PlayerService.instance.setLocalMediaResolver(null);
    await library.close();
    await (await LibraryDb.open()).database.close();
    await directory.delete(recursive: true);
  });

  Future<void> waitFor(WidgetTester tester, Finder finder) async {
    final watch = Stopwatch()..start();
    while (finder.evaluate().isEmpty &&
        watch.elapsed < const Duration(seconds: 5)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      // Route gestures stay blocked until the transition has advanced in the
      // test clock, even after the native data and destination widgets exist.
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(finder, findsWidgets);
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> openMenu(
    WidgetTester tester, {
    Track? track,
    bool allowLocalSearch = false,
  }) async {
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  action = showTrackActions(
                    context,
                    track ?? song,
                    fromPlayer: true,
                    allowLocalSearch: allowLocalSearch,
                    extraItems: const [BakaMenuItem('sleepTimer', '定时停止')],
                  );
                },
                child: const Text('Actions'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(() => tester.tap(find.text('Actions')));
    await waitFor(tester, find.text('加入歌单'));
  }

  Future<void> tap(WidgetTester tester, String text) async {
    final tooltip = find.byTooltip(text);
    final target = tooltip.evaluate().isNotEmpty ? tooltip : find.text(text);
    if (target.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        find.text(text),
        -200,
        scrollable: find.byType(Scrollable).last,
      );
    }
    await tester.ensureVisible(target.last);
    // The expanded file information makes this a scrolling sheet. Paint the
    // new scroll position before hit-testing a quick action at the top.
    await tester.pump(const Duration(milliseconds: 600));
    await tester.runAsync(() => tester.tap(target.last));
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> finishAction(WidgetTester tester) async {
    var done = false;
    action!.then((_) => done = true);
    for (var i = 0; i < 200 && !done; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(
      done,
      isTrue,
      reason: 'Song action must settle while artwork reads drain',
    );
  }

  actionsTest(
    'shared local song actions exclude remote operations and favorite in native library',
    (tester) async {
      await openMenu(tester);
      expect(find.text('加入歌单'), findsOneWidget);
      for (final label in ['下载', '搜索歌词', '搜索封面', '分享歌曲', '播放 MV']) {
        expect(find.text(label), findsNothing);
      }
      expect(find.text('音频效果'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('歌词偏移'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('歌词偏移'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('歌词偏移')).dy,
        greaterThan(tester.getTopLeft(find.text('定时停止')).dy),
      );
      await tap(tester, '收藏');
      await finishAction(tester);
      await tester.pumpAndSettle();
      expect(
        await tester.runAsync(() => library.isFavorite(song.id as String)),
        isTrue,
      );
      expect(
        await tester.runAsync(() => LibraryService.instance.favorites()),
        isEmpty,
      );
      await openMenu(tester);
      await tap(tester, '取消收藏');
      await finishAction(tester);
      await tester.pumpAndSettle();
      expect(
        await tester.runAsync(() => library.isFavorite(song.id as String)),
        isFalse,
      );
      expect(audio.plays, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  actionsTest(
    'shared player adds offline identity to existing native playlist without touching online store',
    (tester) async {
      await openMenu(tester);
      await tap(tester, '加入歌单');
      await waitFor(tester, find.byType(LocalPlaylistsPage));
      await waitFor(tester, find.text('Offline set'));
      expect(find.byType(LocalPlaylistsPage), findsOneWidget);
      expect(find.text('Online only'), findsNothing);
      await tap(tester, 'Offline set');
      await waitFor(tester, find.text('已添加到歌单'));
      expect(find.byType(LocalPlaylistsPage), findsNothing);
      expect(find.text('已添加到歌单'), findsOneWidget);
      final entries = (await tester.runAsync(
        () => library.playlistPage(existing),
      ))!;
      expect(entries.single.track.asset.trackId, song.id);
      expect(entries.single.track.asset.id, song.raw['assetId']);
      expect(
        entries.single.sourceAvailability,
        LocalSourceAvailability.offline,
      );
      expect(
        (await tester.runAsync(() => LibraryService.instance.playlists()))!
            .single
            .trackCount,
        0,
      );
      expect(audio.plays, 0);
      expect(PlayerService.instance.currentTrack.value, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  actionsTest(
    'shared player creates native destination atomically and retains it after reopen',
    (tester) async {
      await openMenu(tester);
      await tap(tester, '加入歌单');
      await waitFor(tester, find.byType(LocalPlaylistsPage));
      await waitFor(tester, find.text('Offline set'));
      await tester.ensureVisible(
        find.byKey(const ValueKey('local-playlist-editor')),
      );
      await tester.tap(find.byKey(const ValueKey('local-playlist-editor')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('local-playlist-name')),
        '  Evening  ',
      );
      await tap(tester, '创建并添加');
      await waitFor(tester, find.text('已添加到歌单'));
      expect(find.byType(LocalPlaylistsPage), findsNothing);
      expect(find.text('已添加到歌单'), findsOneWidget);
      final created = (await tester.runAsync(() => library.playlists()))!
          .singleWhere((item) => item.title == 'Evening');
      expect(created.trackCount, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        PlayerService.instance.setLocalMediaResolver(null);
        await library.close();
        library = await LocalLibraryService.open(
          bridge: bridge,
          directory: '${directory.path}/native',
        );
        PlayerService.instance.setLocalMediaResolver(
          LocalMediaResolver(library),
        );
      });
      expect(
        (await tester.runAsync(() => library.playlistPage(created.id)))!
            .single
            .track
            .asset
            .id,
        song.raw['assetId'],
      );
      expect(
        (await tester.runAsync(() => LibraryService.instance.playlists()))!
            .single
            .title,
        'Online only',
      );
      expect(
        (await tester.runAsync(() => LibraryService.instance.playlists()))!
            .single
            .trackCount,
        0,
      );
      expect(audio.plays, 0);
      expect(PlayerService.instance.queueNotifier.value.tracks, isEmpty);
    },
  );

  actionsTest(
    'shared player rejects mismatched identity without creating an empty destination',
    (tester) async {
      final before = (await tester.runAsync(() => library.playlists()))!;
      await openMenu(
        tester,
        track: Track(
          providerId: Track.localProviderId,
          id: song.id,
          title: song.title,
          raw: {'assetId': 'wrong-asset'},
        ),
      );
      await tap(tester, '加入歌单');
      await waitFor(tester, find.byType(LocalPlaylistsPage));
      await waitFor(tester, find.text('Offline set'));
      await tester.ensureVisible(
        find.byKey(const ValueKey('local-playlist-editor')),
      );
      await tester.tap(find.byKey(const ValueKey('local-playlist-editor')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('local-playlist-name')),
        'Keep this name',
      );
      await tap(tester, '创建并添加');
      await waitFor(tester, find.text('歌单操作失败，请重试。'));
      expect(find.byType(LocalPlaylistsPage), findsOneWidget);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('local-playlist-name')),
            )
            .controller!
            .text,
        'Keep this name',
      );
      expect(
        (await tester.runAsync(() => library.playlists()))!.map((p) => p.id),
        before.map((p) => p.id),
      );
      expect(find.textContaining('local_library_asset_missing'), findsNothing);
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();
      await finishAction(tester);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  actionsTest(
    'local identity shows filename quality and navigates real indexed artist and album',
    (tester) async {
      final identity = (await tester.runAsync(
        () => TrackIdentityMenu.load(tagged),
      ))!;
      expect(identity.data['song']['title'], 'ID: 本地 · original-name.flac');
      expect(identity.fileQuality!.label, '文件音质: 高解析无损');
      expect(identity.items.last.value, 'local:file-quality');
      expect(identity.items.last.icon, Icons.graphic_eq_rounded);
      expect(trackQualityBadge(tagged), 'HR');
      expect(tagged.artists, ['Fixture artist']);
      await openMenu(tester, track: tagged);
      await tap(tester, '作者: Fixture artist');
      await waitFor(tester, find.byType(CollectionView));
      final artistView = tester.widget<CollectionView>(
        find.byType(CollectionView),
      );
      expect(artistView.title, 'Fixture artist');
      expect(
        tester.widget<LocalTrackList>(find.byType(LocalTrackList)).artist,
        'Fixture artist',
      );
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();
      await finishAction(tester);
      await openMenu(tester, track: tagged);
      await tap(tester, '专辑: Fixture album');
      await waitFor(tester, find.byType(CollectionView));
      expect(
        tester.widget<CollectionView>(find.byType(CollectionView)).title,
        'Fixture album',
      );
      expect(
        tester
            .widget<LocalTrackList>(find.byType(LocalTrackList))
            .album!
            .trackCount,
        1,
      );
      expect(audio.plays, 0);
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();
      await finishAction(tester);
    },
  );

  actionsTest(
    'landscape local album and artist enter the existing native collections',
    (tester) async {
      tester.view.physicalSize = const Size(844, 390);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final player = PlayerService.instance;
      final previous = player.currentTrack.value;
      addTearDown(() => player.currentTrack.value = previous);
      player.currentTrack.value = tagged;
      final asset = await tester.runAsync(
        () => library.asset(tagged.raw['assetId'] as String),
      );
      final operations = [audio.plays, audio.pauses, audio.seeks, audio.stops];
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            theme: ThemeData(pageTransitionsTheme: appPageTransitionsTheme),
            home: const PlayerPage(localWorkspace: true),
          ),
        ),
      );
      final left = find.byKey(const PageStorageKey('landscape-artwork-pages'));
      await tester.drag(left, const Offset(-290, 0));
      // Lyrics can keep a playback ticker alive, while native collection
      // reads need real async time. Wait for the usable destination instead
      // of requiring every player animation to become idle.
      await waitFor(
        tester,
        find.byWidgetPredicate(
          (w) =>
              w is InkWell &&
              w.key == const ValueKey('landscape-album') &&
              w.onTap != null,
        ),
      );
      for (final (key, title) in [
        ('landscape-album', 'Fixture album'),
        ('landscape-artist-0', 'Fixture artist'),
      ]) {
        final entry = find.byKey(ValueKey(key));
        await tester.ensureVisible(entry);
        await tester.pump(const Duration(milliseconds: 600));
        await tester.tap(entry);
        await waitFor(tester, find.byType(CollectionView));
        await waitFor(
          tester,
          find.byWidgetPredicate(
            (w) => w is CollectionView && w.tracks.isNotEmpty,
          ),
        );
        final view = tester.widget<CollectionView>(find.byType(CollectionView));
        final page = tester.widget<LocalTrackList>(find.byType(LocalTrackList));
        expect(view.title, title);
        expect(view.tracks.single.id, tagged.id);
        expect(view.tracks.single.raw['assetId'], tagged.raw['assetId']);
        expect(page.source, asset!.sourceId);
        if (key == 'landscape-album') {
          expect(page.album!.trackCount, 1);
        } else {
          expect(page.artist, 'Fixture artist');
        }
        Navigator.of(tester.element(find.byType(LocalTrackList))).pop();
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byType(LandscapeSongDetails), findsOneWidget);
        expect(player.currentTrack.value, same(tagged));
        expect([
          audio.plays,
          audio.pauses,
          audio.seeks,
          audio.stops,
        ], operations);
      }
      expect(tester.takeException(), isNull);
    },
  );

  Future<void> restoreQueue(
    WidgetTester tester, {
    required bool populated,
  }) async {
    await tester.runAsync(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'player.state.v1',
        jsonEncode({
          'queue': populated
              ? [
                  {'platform': song.providerId, 'raw': song.toPluginJson()},
                ]
              : [],
          'index': 0,
          'loopMode': 'all',
          'shuffle': false,
          'positionMs': 0,
        }),
      );
      await PlayerService.instance.restoreFromPrefs();
    });
  }

  for (final fromQueue in [false, true]) {
    actionsTest(
      'actual local ${fromQueue ? "queue" : "player"} opens shared song menu and native destination',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await restoreQueue(tester, populated: true);
        final player = PlayerService.instance;
        final before = player.queueNotifier.value.tracks
            .map((track) => track.id)
            .toList();
        await tester.runAsync(
          () => tester.pumpWidget(
            MiuixSystemTheme(
              child: MaterialApp(
                home: Builder(
                  builder: (context) => Scaffold(
                    body: TextButton(
                      onPressed: () => fromQueue
                          ? openPlayerQueue(context, localWorkspace: true)
                          : openPlayerPage(context, localWorkspace: true),
                      child: const Text('Open playback'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.runAsync(() => tester.tap(find.text('Open playback')));
        await waitFor(tester, find.byTooltip('歌曲选项').hitTestable());
        expect(find.byTooltip('歌曲评论'), findsNothing);
        expect(find.byTooltip('播放音质'), findsNothing);
        if (!fromQueue) expect(find.byTooltip('文件音质'), findsOneWidget);
        await tap(tester, '歌曲选项');
        await waitFor(tester, find.text('加入歌单'));
        for (final label in ['下载', '搜索歌词', '搜索封面', '分享歌曲']) {
          expect(find.text(label), findsNothing);
        }
        await tap(tester, '加入歌单');
        await waitFor(tester, find.byType(LocalPlaylistsPage));
        await waitFor(tester, find.text('Offline set'));
        await tap(tester, 'Offline set');
        await waitFor(tester, find.text('已添加到歌单'));
        expect(find.byType(LocalPlaylistsPage), findsNothing);
        expect(
          find.byType(fromQueue ? PlayerQueuePage : PlayerPage),
          findsOneWidget,
        );
        expect(player.currentTrack.value!.id, song.id);
        expect(
          player.queueNotifier.value.tracks.map((track) => track.id),
          before,
        );
        expect(audio.plays, 0);
        expect(audio.source, isNull);
        expect(
          (await tester.runAsync(() => library.playlistPage(existing)))!
              .single
              .track
              .asset
              .id,
          song.raw['assetId'],
        );
        if (fromQueue) {
          await tap(tester, '歌曲选项');
          await waitFor(tester, find.text('从列表移除'));
          await tap(tester, '从列表移除');
          await waitFor(tester, find.text('已从列表移除，原文件已保留。'));
          expect(player.queueNotifier.value.tracks, isEmpty);
          expect(player.currentTrack.value, isNull);
          expect(find.byType(PlayerQueuePage), findsOneWidget);
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await restoreQueue(tester, populated: false);
      },
    );
  }

  actionsTest(
    'missing local binding reports recovery without showing online destinations',
    (tester) async {
      LibraryService.bindLocalLibrary(null);
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () {
                    action = showTrackActions(context, song);
                  },
                  child: const Text('Actions'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(() => tester.tap(find.text('Actions')));
      await waitFor(tester, find.text('本地曲库暂时不可用，请返回曲库后重试。'));
      expect(find.byType(LocalPlaylistsPage), findsNothing);
      expect(find.text('Online only'), findsNothing);
      expect(
        find.textContaining('local_favorite_library_unavailable'),
        findsNothing,
      );
      PlayerService.instance.setLocalMediaResolver(LocalMediaResolver(library));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final cover in [false, true]) {
    actionsTest(
      'online local song reuses ${cover ? 'cover' : 'lyric'} search',
      (tester) async {
        await openMenu(tester, track: tagged, allowLocalSearch: true);
        final label = cover ? '搜索封面' : '搜索歌词';
        for (var i = 0; i < 12 && find.text(label).evaluate().isEmpty; i++) {
          await tester.drag(find.byType(ListView).last, const Offset(0, -160));
          await tester.pumpAndSettle();
        }
        await tap(tester, label);
        await waitFor(tester, find.byType(SearchPage));
        final page = tester.widget<SearchPage>(find.byType(SearchPage));
        expect(page.selectCover, cover);
        expect(page.selectLyric, !cover);
        expect(page.lyricTarget, cover ? isNull : same(tagged));
        expect(find.byIcon(Icons.restart_alt_rounded), findsNothing);
        expect(audio.plays, 0);
        tester.state<NavigatorState>(find.byType(Navigator).first).pop();
        await tester.pumpAndSettle();
        await finishAction(tester);
      },
    );
  }

  actionsTest('online song keeps original download and search actions', (
    tester,
  ) async {
    await openMenu(
      tester,
      track: Track(providerId: 'remote-fixture', id: 7, title: 'Online song'),
    );
    for (final label in ['下载', '搜索歌词', '搜索封面', '分享歌曲']) {
      for (var i = 0; i < 8 && find.text(label).evaluate().isEmpty; i++) {
        await tester.drag(find.byType(ListView).last, const Offset(0, -160));
        await tester.pumpAndSettle();
      }
      expect(find.text(label), findsOneWidget);
    }
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    await finishAction(tester);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
