import 'dart:io';
import 'dart:async';
import 'dart:ui' show DisplayFeature, DisplayFeatureType, DisplayFeatureState;

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/features/library/library_page.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/features/mv/mv_player_page.dart';
import 'package:baka_music/player/player_navigation.dart';
import 'package:baka_music/player/player_page.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/ui/shell/app_shell.dart';
import 'package:baka_music/widgets/floating_player.dart';
import 'package:baka_music/widgets/mini_player_bar.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:baka_music/widgets/track_actions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;
import 'workspace_shell_test.dart' show Harness;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ControlledAudioPlayer audio;
  late Directory directory;
  late String wideId, editId;
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('baka-workspace-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => directory.path,
        );
    SharedPreferences.setMockInitialValues({
      'download.directory': '${directory.path}/downloads',
    });
    activeLanguage = 'zh-Hans';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final bridge = await RustBridge.ensure({});
    await bridge.importPlugin('workspace-fixture.js', r'''
// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.workspace.fixture',sourceId:'workspace.v1',name:'fixture',author:'Fixture author',version:'2.0.0',capabilities:['media.video']},handlers:{media:{video:async()=>{throw Error('Navigation fixture has no video stream')}}}};
''');
    audio = ControlledAudioPlayer();
    audio.loaded.complete(const Duration(minutes: 3));
    PlayerService.init(BakaAudioHandler(audioPlayer: audio), bridge);
    await DownloadService.open(QualityResolver(bridge), bridge);
    final library = LibraryService.instance;
    wideId = await library.createPlaylist('Wide collection');
    await library.addTracksToPlaylist(
      wideId,
      List.generate(
        3000,
        (i) => Track(
          providerId: 'test.workspace.fixture',
          id: i,
          title: 'Song $i',
          artists: ['Artist'],
        ),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await library.createPlaylist('Empty list $i');
    }
    editId = await library.createPlaylist('Editable collection');
    await library.addToPlaylist(
      editId,
      Track(
        providerId: 'test.workspace.fixture',
        id: 3001,
        title: 'Editable song',
      ),
    );
  });
  tearDownAll(() async {
    await DownloadService.instance.closeForTesting();
    await audio.dispose();
    await (await LibraryDb.open()).database.close();
    await directory.delete(recursive: true);
  });
  tearDown(() {
    activeLanguage = 'zh-Hans';
    PlayerService.instance.currentTrack.value = null;
  });

  Future<void> settle(WidgetTester tester, {bool Function()? ready}) async {
    // SQLite's isolate and the 3000-track decode run on real time. Alternate
    // real I/O and fake-clock frames instead of spinning a loading indicator
    // for ten fake minutes while database responses are still queued.
    for (var i = 0; i < 200; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 16));
      if (!tester.binding.hasScheduledFrame && (ready?.call() ?? true)) break;
    }
    await tester.pumpAndSettle();
    if (ready != null) expect(ready(), isTrue);
  }

  Future<void> mount(
    WidgetTester tester,
    Size size, {
    double scale = 1,
    double keyboard = 0,
    List<DisplayFeature> features = const [],
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: TextScaler.linear(scale),
              displayFeatures: features,
              viewInsets: EdgeInsets.only(bottom: keyboard),
            ),
            child: const AppShell(),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> library(WidgetTester tester) async {
    final rail = find.byKey(const ValueKey('navigation-rail-2'));
    if (rail.evaluate().isNotEmpty) {
      await tester.tap(rail);
    } else if (find.byTooltip(tr('音乐库')).evaluate().isNotEmpty) {
      await tester.tap(find.byTooltip(tr('音乐库')));
    } else {
      // A vertical hinge constrains the usable pane. Large text can therefore
      // select compact navigation even on a wide physical display.
      await tester.tap(find.byTooltip(tr('导航')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(tr('音乐库')).last);
    }
    await settle(tester);
  }

  Finder playlist(String id) => find.byKey(ValueKey(('library-playlist', id)));
  Future<void> open(WidgetTester tester, String id) async {
    await tester.scrollUntilVisible(
      playlist(id),
      350,
      scrollable: find
          .descendant(
            of: find.byType(LibraryPage),
            matching: find.byType(Scrollable),
          )
          .first,
      maxScrolls: 40,
    );
    await tester.tap(
      find.descendant(
        of: playlist(id),
        matching: find.byType(MiuixBasicComponent),
      ),
    );
    await settle(tester);
  }

  testWidgets(
    'real library and 3000-song detail retain state, filtering and master anchor',
    (tester) async {
      addTearDown(tester.view.reset);
      PlayerService.instance.currentTrack.value = Track(
        providerId: 'test.workspace.fixture',
        id: 0,
        title: 'Song 0',
      );
      await mount(tester, const Size(1280, 800));
      await library(tester);
      final master = tester.state(find.byType(LibraryPage));
      await open(tester, wideId);
      final detail = tester.state(find.byType(CollectionPage));
      final view = tester.widget<CollectionView>(find.byType(CollectionView));
      expect(view.loadedCount, 3000);
      expect(find.byType(MusicTrackTile).evaluate().length, lessThan(40));
      expect(find.byType(MiniPlayerBar), findsOneWidget);
      expect(find.byType(FloatingPlayer), findsNothing);
      expect(
        tester.getRect(find.byType(LibraryPage)).right,
        lessThan(tester.getRect(find.byType(CollectionPage)).left),
      );
      final masterScroll = tester
          .widget<ListView>(
            find.byKey(const PageStorageKey('library-overview')),
          )
          .controller!;
      final masterOffset = masterScroll.offset;
      expect(masterOffset, greaterThan(400));
      await tester.tap(find.byKey(const ValueKey('navigation-rail-0')));
      await settle(tester);
      await library(tester);
      expect(tester.state(find.byType(CollectionPage)), same(detail));
      expect(masterScroll.offset, closeTo(masterOffset, 1));
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      final filter = find.descendant(
        of: find.byType(CollectionPage),
        matching: find.byType(TextField),
      );
      await tester.ensureVisible(filter);
      await tester.enterText(filter, 'Song 29');
      await tester.pump(const Duration(milliseconds: 240));
      await mount(tester, const Size(390, 844), keyboard: 240);
      expect(tester.state(find.byType(CollectionPage)), same(detail));
      expect(tester.widget<TextField>(filter).controller!.text, 'Song 29');
      expect(find.byType(LibraryPage), findsNothing);
      await mount(tester, const Size(1280, 800));
      expect(tester.state(find.byType(CollectionPage)), same(detail));
      expect(tester.state(find.byType(LibraryPage)), same(master));
      expect(
        tester.widget<CollectionView>(find.byType(CollectionView)).loadedCount,
        3000,
      );
      expect(masterScroll.offset, closeTo(masterOffset, 1));
      await tester.tap(find.byTooltip('关闭'));
      await settle(tester);
      expect(find.byType(CollectionPage), findsNothing);
      expect(tester.state(find.byType(LibraryPage)), same(master));
      expect(masterScroll.offset, closeTo(masterOffset, 1));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final entry in [
    ('en', const Size(1440, 900), const Rect.fromLTWH(700, 0, 40, 900)),
    ('zh-Hant', const Size(900, 900), const Rect.fromLTWH(0, 430, 900, 40)),
  ]) {
    testWidgets('real large-text library spans safe panes ${entry.$1}', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      activeLanguage = entry.$1;
      await mount(
        tester,
        entry.$2,
        scale: 2,
        features: [
          DisplayFeature(
            bounds: entry.$3,
            type: DisplayFeatureType.hinge,
            state: DisplayFeatureState.unknown,
          ),
        ],
      );
      await library(tester);
      await open(tester, wideId);
      expect(
        tester.getRect(find.byType(CollectionPage)).overlaps(entry.$3),
        isFalse,
      );
      expect(
        tester.getRect(find.byType(LibraryPage)).overlaps(entry.$3),
        isFalse,
      );
      expect(
        tester.widget<CollectionView>(find.byType(CollectionView)).loadedCount,
        3000,
      );
      await tester.tap(find.byTooltip(tr('关闭')));
      await settle(tester);
      expect(find.byType(CollectionPage), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final brightness in Brightness.values) {
    for (final size in [const Size(390, 844), const Size(844, 390)]) {
      testWidgets(
        'floating player returns to its collection with one system back $brightness $size',
        (tester) async {
          addTearDown(tester.view.reset);
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          final owner = Harness();
          await owner.mount(
            tester,
            brightness: brightness,
            localBuilder: (_) => const AppShell(),
            wrap: (app) => MiuixSystemTheme(child: app),
          );
          await settle(tester);
          await library(tester);
          await open(tester, editId);
          final detail = tester.state(find.byType(CollectionPage));
          PlayerService.instance.currentTrack.value = Track(
            providerId: 'test.workspace.fixture',
            id: 3001,
            title: 'Editable song',
          );
          await tester.pump();
          await tester.tap(
            find
                .descendant(
                  of: find.byType(DraggablePlayerAnchor),
                  matching: find.byType(GestureDetector),
                )
                .first,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 600));
          expect(find.byType(PlayerPage), findsOneWidget);
          Future<void> backEvent(String method, [double progress = 0]) async {
            await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
              'flutter/backgesture',
              const StandardMethodCodec().encodeMethodCall(
                MethodCall(method, {
                  'touchOffset': [5.0 + progress * 300, 422.0],
                  'progress': progress,
                  'swipeEdge': 0,
                }),
              ),
              (_) {},
            );
          }

          final retainedDetail = find.byType(
            CollectionPage,
            skipOffstage: false,
          );
          await backEvent('startBackGesture');
          await backEvent('updateBackGestureProgress', 0.25);
          await tester.pump(const Duration(milliseconds: 150));
          expect(tester.state(retainedDetail), same(detail));
          await backEvent('cancelBackGesture');
          await tester.pump(const Duration(milliseconds: 600));
          expect(find.byType(PlayerPage), findsOneWidget);
          expect(tester.state(retainedDetail), same(detail));
          await backEvent('startBackGesture');
          await backEvent('updateBackGestureProgress', 0.8);
          await backEvent('commitBackGesture');
          await settle(tester);
          expect(find.byType(PlayerPage), findsNothing);
          expect(tester.state(find.byType(CollectionPage)), same(detail));
          unawaited(
            openPlayerPage(
              tester.element(find.byType(CollectionPage)),
              localWorkspace: true,
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 600));
          await backEvent('startBackGesture');
          await backEvent('updateBackGestureProgress', 0.8);
          await tester.pump(const Duration(milliseconds: 150));
          expect(tester.state(retainedDetail), same(detail));
          await backEvent('commitBackGesture');
          await settle(tester);
          expect(find.byType(PlayerPage), findsNothing);
          expect(tester.state(find.byType(CollectionPage)), same(detail));
          await tester.binding.handlePopRoute();
          await settle(tester);
          expect(find.byType(CollectionPage), findsNothing);
          expect(find.byType(LibraryPage), findsOneWidget);
          expect(tester.takeException(), isNull);
          await owner.finish(tester);
        },
      );
    }
  }

  testWidgets(
    'player and MV opened from detail use root navigator and return to selection',
    (tester) async {
      addTearDown(tester.view.reset);
      await mount(tester, const Size(1280, 800));
      await library(tester);
      await open(tester, editId);
      final detail = tester.state(find.byType(CollectionPage));
      final context = tester.element(find.byType(CollectionPage));
      final root = Navigator.of(context, rootNavigator: true);
      expect(Navigator.of(context), isNot(same(root)));
      unawaited(openPlayerPage(context));
      // The lyric clock intentionally schedules frames even while paused.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.getSize(find.byType(PlayerPage)), const Size(1280, 800));
      root.pop();
      await settle(tester);
      expect(tester.state(find.byType(CollectionPage)), same(detail));

      unawaited(
        showTrackActions(
          context,
          Track(
            providerId: 'test.workspace.fixture',
            id: 'mv',
            title: 'MV navigation',
            raw: {'mvId': 'navigation'},
          ),
        ),
      );
      await settle(
        tester,
        ready: () => find.text('播放 MV').evaluate().isNotEmpty,
      );
      await tester.tap(find.text('播放 MV'));
      await settle(
        tester,
        ready: () => find.byType(MvPlayerPage).evaluate().isNotEmpty,
      );
      expect(tester.getSize(find.byType(MvPlayerPage)), const Size(1280, 800));
      await tester.binding.handlePopRoute();
      await settle(
        tester,
        ready: () => find.byType(MvPlayerPage).evaluate().isEmpty,
      );
      expect(tester.state(find.byType(CollectionPage)), same(detail));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'master rename updates existing detail; deleting selection closes only detail',
    (tester) async {
      addTearDown(tester.view.reset);
      await mount(tester, const Size(1280, 800));
      await library(tester);
      await open(tester, editId);
      final state = tester.state(find.byType(CollectionPage));
      final menu = find.descendant(
        of: playlist(editId),
        matching: find.byIcon(Icons.more_vert),
      );
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('重命名').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Renamed collection');
      await tester.tap(find.widgetWithText(MiuixButton, '保存'));
      await settle(tester);
      expect(tester.state(find.byType(CollectionPage)), same(state));
      expect(
        tester.widget<CollectionView>(find.byType(CollectionView)).title,
        'Renamed collection',
      );
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MiuixButton, '删除'));
      await settle(
        tester,
        ready: () => find.byType(CollectionPage).evaluate().isEmpty,
      );
      expect(find.byType(CollectionPage), findsNothing);
      expect(find.byType(LibraryPage), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
