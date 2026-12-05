import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/local_music/local_listen_page.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/lyric/lyric_scroll_motion.dart';
import 'package:baka_music/lyric/lyric_interlude_dots.dart';
import 'package:baka_music/lyric/lyric_browse_scroll_controller.dart';
import 'package:baka_music/player/now_playing_layout.dart';
import 'package:baka_music/player/mini_lyric_preview.dart';
import 'package:baka_music/player/landscape_song_details.dart';
import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:baka_music/widgets/audio_playback_details.dart';
import 'package:baka_music/widgets/track_artwork.dart';
import 'package:baka_music/ui/adaptive/app_page_transitions.dart';
import 'package:baka_music/player/player_page.dart';
import 'package:baka_music/features/audio_effects/audio_effects_sheet.dart';
import 'package:baka_music/player/realtime_pv_surface.dart';
import 'package:baka_music/player/scrolling_song_title.dart';
import 'package:baka_music/player/player_navigation.dart';
import 'package:baka_music/player/player_status_bar.dart';
import 'package:baka_music/player/lyric_display_settings.dart';
import 'package:baka_music/player/immersive_player_cover.dart';
import 'package:baka_music/player/immersive_lyrics_header.dart';
import 'package:baka_music/ui/adaptive/adaptive_sheet.dart';
import 'package:baka_music/features/settings/player_background_preferences.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:baka_music/player/player_appearance_settings.dart';
import 'package:baka_music/player/flowing_background.dart';
import 'package:baka_music/player/player_particles.dart';
import 'package:baka_music/player/player_visualization.dart';
import 'package:baka_music/player/player_visualization_settings.dart';
import 'package:baka_music/player/player_seek_slider.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/local_music_session.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/features/local_music/local_playback_intent.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;
import 'workspace_shell_test.dart' show Harness;

class _PlayingAudioPlayer extends ControlledAudioPlayer {
  int diagnostics = 0;
  @override
  bool get playing => true;
  @override
  Stream<bool> get playingStream => Stream.value(true);
  @override
  Duration? get duration => const Duration(minutes: 3);
  @override
  Stream<Duration?> get durationStream => Stream.value(duration);
  @override
  Future<Map<String, dynamic>> audioDiagnostics() async {
    diagnostics++;
    return {
      'trackInitialized': true,
      'sinkChannels': 2,
      'sinkSampleRate': 96000,
      'sinkEncoding': 21,
    };
  }
}

class _HomeLibrary extends Fake implements LocalLibraryService {
  _HomeLibrary({this.empty = false});
  final bool empty;
  bool offline = false;
  Completer<LocalSource>? pending;
  LocalSource get selected => LocalSource.fromJson({
    'id': 'home-source',
    'label': 'Music',
    'kind': 'directory',
    'grantRef': 'fixture',
    'availability': offline ? 'offline' : 'available',
    'generation': '1',
  });
  @override
  Future<LocalSource> source(String id) async => pending?.future ?? selected;
  @override
  Future<String?> resolveArtwork(String assetId) async => null;
  @override
  Future<List<LocalMetadataEntry>> allMetadataPage({
    String? query,
    String? afterId,
    int limit = 50,
  }) async => empty
      ? const []
      : metadataPage('home-source', afterId: afterId, limit: limit);
  @override
  Future<List<LocalCollectionSummary>> collectionIndex(
    String kind, {
    String? source,
    int limit = 50000,
  }) async => const [];
  @override
  Future<List<LocalMetadataEntry>> metadataPage(
    String source, {
    String? afterId,
    int limit = 100,
  }) async => [
    LocalMetadataEntry.fromJson({
      'asset': {
        'id': 'home-asset',
        'trackId': 'home-track',
        'sourceId': 'home-source',
        'available': true,
        'metadataRevision': 0,
        'observed': {
          'locator': 'private/song.flac',
          'size': 1,
          'modifiedMs': 0,
        },
      },
      'metadata': {'status': 'parsed', 'title': 'Home song', 'artists': []},
      'stale': false,
    }),
  ];
}

class _HomeSession extends ChangeNotifier implements LocalMusicSession {
  _HomeSession(this.library);
  @override
  final _HomeLibrary library;
  @override
  LocalSource get selected => library.selected;
  @override
  int get revision => 0;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _PlayingAudioPlayer audio;
  final track = Track(
    providerId: 'test.player.landscape',
    id: 1,
    title: 'Long track title / 横屏测试歌曲标题',
    artists: ['Long artist / 演唱者'],
    album: 'A long album title / 横屏测试专辑',
    artwork: const String.fromEnvironment('player.qaArtwork'),
  );

  setUpAll(() async {
    const font = String.fromEnvironment('player.qaFont');
    const icons = String.fromEnvironment('player.qaIcons');
    for (final entry in {
      'sans-serif': font,
      'Roboto': font,
      'Segoe UI': font,
      'MaterialIcons': icons,
    }.entries) {
      if (entry.value.isEmpty) continue;
      await (FontLoader(entry.key)..addFont(
            File(entry.value).readAsBytes().then(ByteData.sublistView),
          ))
          .load();
    }
    activeLanguage = 'zh-Hans';
    SharedPreferences.setMockInitialValues({});
    await PlayerAppearanceSettings.instance.initialize();
    await PlayerCoverSettings.instance.initialize();
    await PlayerControlsSettings.instance.initialize();
    await PlayerVisualizationSettings.instance.initialize();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp(
      'baka-player-wide-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final bridge = await RustBridge.ensure({});
    await bridge.importPlugin('player-landscape-fixture.js', r'''
// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.player.landscape',sourceId:'player.v1',name:'Player landscape fixture',author:'Fixture author',version:'2.0.0',capabilities:['media.resolve','collections.members','lyrics.get']},handlers:{
media:{resolve:async()=>({url:'https://example.test/player-controls.mp3'})},
collections:{members:async({entity:a})=>{
 if(a.type==='album'){if(a.id!=='album-10'||a.albumMID!=='album-mid')throw Error('wrong album');return {items:[{id:20,title:'Album member',artist:'Artist A'}],nextCursor:null};}
 if(!['artist-a','artist-b'].includes(a.id))throw Error('wrong artist');if(a.id==='artist-a'&&a.singerMID!=='singer-mid-a')throw Error('lost mid');return {items:[{id:21,title:'Works by '+a.name,artist:a.name}],nextCursor:null};
}},
lyrics:{get:async({entity:track})=>({rawLrc:track.lyric??Array.from({length:60},(_,i)=>'[00:'+String(i).padStart(2,'0')+'.00]Line '+i+' — landscape lyrics').join('\n')})}
}};
''');
    audio = _PlayingAudioPlayer();
    audio.loaded.complete(const Duration(minutes: 3));
    PlayerService.init(BakaAudioHandler(audioPlayer: audio), bridge);
    PlayerService.instance.currentTrack.value = track;
    expect((await bridge.getLyric(track)).parsedLines, hasLength(60));
  });

  tearDownAll(() async {
    await audio.dispose();
    await (await LibraryDb.open()).database.close();
  });

  Future<void> mount(
    WidgetTester tester,
    Size size, {
    EdgeInsets safe = EdgeInsets.zero,
    double scale = 1,
    bool localWorkspace = false,
    bool animations = false,
    bool accessibleNavigation = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          theme: ThemeData(pageTransitionsTheme: appPageTransitionsTheme),
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              viewPadding: safe,
              padding: safe,
              textScaler: TextScaler.linear(scale),
              disableAnimations: !animations,
              accessibleNavigation: accessibleNavigation,
            ),
            child: RepaintBoundary(
              key: const ValueKey('player-qa'),
              child: PlayerPage(localWorkspace: localWorkspace),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    // The real player clock intentionally keeps ticking while playing.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    for (
      var attempt = 0;
      attempt < 20 &&
          find
              .byType(CircularProgressIndicator, skipOffstage: false)
              .evaluate()
              .isNotEmpty;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    const qaArtwork = String.fromEnvironment('player.qaArtwork');
    if (qaArtwork.isNotEmpty) {
      // File IO needs real async time, while image delivery also needs pumped
      // scheduler frames. Awaiting precache alone would deadlock that delivery.
      bool artworkReady() {
        final images = tester.widgetList<RawImage>(
          find.byType(RawImage, skipOffstage: false),
        );
        return images.isNotEmpty &&
            images.every((image) => image.image != null);
      }

      for (var attempt = 0; attempt < 50 && !artworkReady(); attempt++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(
        artworkReady(),
        isTrue,
        reason: 'Visual checks require decoded artwork, not an empty image.',
      );
    }
  }

  Future<void> screenshot(WidgetTester tester, String name) async {
    const directory = String.fromEnvironment('player.qaDirectory');
    if (directory.isEmpty) return;
    await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('player-qa')),
      );
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      final file = File('$directory/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
    });
  }

  Future<void> waitForHome(WidgetTester tester, Finder content) async {
    final deadline = Stopwatch()..start();
    while (content.evaluate().isEmpty &&
        deadline.elapsed < const Duration(seconds: 5)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(content, findsOneWidget);
  }

  Future<void> showDetails(WidgetTester tester) async {
    if (find.byTooltip('播放页设置').hitTestable().evaluate().isEmpty) {
      final left = find.byKey(const PageStorageKey('landscape-artwork-pages'));
      await tester.drag(left, Offset(-tester.getSize(left).width * .85, 0));
      for (var frame = 0; frame < 8; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.widget<PageView>(left).controller!.page, 1);
    }
    expect(find.byTooltip('播放页设置').hitTestable(), findsOneWidget);
  }

  Future<void> waitFor(WidgetTester tester, Finder target) async {
    for (
      var attempt = 0;
      attempt < 100 && target.evaluate().isEmpty;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(target, findsWidgets);
  }

  for (final localWorkspace in [true, false]) {
    testWidgets(
      'landscape entry keeps cover geometry while lyrics load local=$localWorkspace',
      (tester) async {
        addTearDown(tester.view.reset);
        tester.view.physicalSize = const Size(844, 390);
        tester.view.devicePixelRatio = 1;
        final navigator = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              navigatorKey: navigator,
              home: Builder(
                builder: (context) => TextButton(
                  onPressed: () => openPlayerPage(
                    context,
                    localWorkspace: localWorkspace,
                  ),
                  child: const Text('open player'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open player'));
        await tester.pump();
        await tester.pump();
        final cover = find.descendant(
          of: find.byKey(const PageStorageKey('landscape-artwork-pages')),
          matching: find.byType(TrackArtwork),
        ).first;
        final size = tester.getSize(cover);
        final pane = find.byKey(
          const PageStorageKey('landscape-artwork-pages'),
        );
        final top = tester.getTopLeft(cover) - tester.getTopLeft(pane);
        for (var frame = 0; frame < 40; frame++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 16));
          expect(tester.getSize(cover), size, reason: 'entry frame $frame');
          expect(
            tester.getTopLeft(cover) - tester.getTopLeft(pane),
            top,
            reason: 'entry frame $frame',
          );
        }
        expect(find.byType(MiniLyricPreview), findsOneWidget);
        expect(
          tester.widget<MiniLyricPreview>(find.byType(MiniLyricPreview)).lines,
          isNotEmpty,
        );
        navigator.currentState!.pop();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpWidget(const SizedBox());
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'real PV style keeps the playback clock and returns to cover local=$localWorkspace',
      (tester) async {
        addTearDown(tester.view.reset);
        PlayerCoverSettings.instance.value = PlayerCoverStyle.classic;
        addTearDown(
          () => PlayerCoverSettings.instance.value = PlayerCoverStyle.classic,
        );
        await mount(
          tester,
          const Size(844, 390),
          localWorkspace: localWorkspace,
        );
        final page = tester.state(find.byType(PlayerPage));
        final clock = tester
            .widget<LyricLineTile>(
              find.byType(LyricLineTile, skipOffstage: false).first,
            )
            .clock;
        await showDetails(tester);
        final operations = [
          audio.plays,
          audio.pauses,
          audio.seeks,
          audio.stops,
        ];
        await tester.tap(find.byTooltip('播放页设置').hitTestable());
        await tester.pump(const Duration(milliseconds: 300));
        final choice = find.byKey(const ValueKey('player-cover-realtimePv'));
        await tester.ensureVisible(choice);
        await tester.tap(choice);
        await tester.runAsync(() async {});
        await tester.pump();
        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(milliseconds: 300));
        expect(PlayerCoverSettings.instance.value, PlayerCoverStyle.realtimePv);
        expect(tester.state(find.byType(PlayerPage)), same(page));
        expect(
          tester
              .widget<RealtimePvSurface>(find.byType(RealtimePvSurface))
              .position,
          same(clock.lyricPosition),
        );
        expect(clock.lyricsVisible, isTrue);
        expect(
          find.byKey(const ValueKey('realtime-pv-canvas')),
          findsOneWidget,
        );
        expect(find.text('歌词加载失败，点击重试'), findsNothing);
        expect([
          audio.plays,
          audio.pauses,
          audio.seeks,
          audio.stops,
        ], operations);
        await tester.tap(find.byTooltip('播放页设置'));
        await tester.pump(const Duration(milliseconds: 300));
        final classic = find.byKey(const ValueKey('player-cover-classic'));
        await tester.ensureVisible(classic);
        await tester.tap(classic);
        await tester.runAsync(() async {});
        await tester.pump();
        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(RealtimePvSurface), findsNothing);
        expect(tester.state(find.byType(PlayerPage)), same(page));
        expect([
          audio.plays,
          audio.pauses,
          audio.seeks,
          audio.stops,
        ], operations);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('particle design follows background and stays inside transport', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final originalBackground = PlayerAppearanceSettings.instance.value;
    final originalCover = PlayerCoverSettings.instance.value;
    addTearDown(() {
      PlayerAppearanceSettings.instance.value = originalBackground;
      PlayerCoverSettings.instance.value = originalCover;
    });
    for (final cover in [
      PlayerCoverStyle.classic,
      PlayerCoverStyle.immersive,
    ]) {
      PlayerCoverSettings.instance.value = cover;
      for (final size in [const Size(390, 844), const Size(844, 390)]) {
        await mount(tester, size, localWorkspace: true);
        for (final style in PlayerBackgroundStyle.values) {
          PlayerAppearanceSettings.instance.value = style;
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 700));
          final field = find.byType(PlayerParticles);
          expect(field, findsOneWidget);
          expect(tester.widget<PlayerParticles>(field).style, style);
          final area = tester.getRect(field);
          expect(area.width, lessThanOrEqualTo(size.width));
          expect(area.height, lessThanOrEqualTo(168));
          expect(area.bottom, lessThanOrEqualTo(size.height));
          expect(area.top, greaterThan(0));
          await screenshot(
            tester,
            'particles-${cover.name}-${style.name}-${size.width.toInt()}',
          );
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      }
    }
  });

  for (final localWorkspace in [true, false]) {
    testWidgets('seek dragging retains player content: $localWorkspace', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      PlayerService.instance.currentTrack.value = track;
      await mount(tester, const Size(390, 844), localWorkspace: localWorkspace);
      final title = tester.widget<ScrollingSongTitle>(
        find.byType(ScrollingSongTitle),
      );
      final slider = tester.getRect(find.byType(PlayerSeekSlider));
      final initialSeeks = audio.seeks;
      final gesture = await tester.startGesture(
        Offset(slider.left + slider.width * .25, slider.center.dy),
      );
      await tester.pump();
      for (var step = 3; step <= 7; step++) {
        await gesture.moveTo(
          Offset(slider.left + slider.width * step / 10, slider.center.dy),
        );
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          tester.widget<ScrollingSongTitle>(find.byType(ScrollingSongTitle)),
          same(title),
          reason: 'Drag previews must not rebuild the player content.',
        );
        expect(audio.seeks, initialSeeks);
      }
      await gesture.up();
      await tester.pump();
      expect(audio.seeks, initialSeeks + 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final style in [PlayerCoverStyle.classic, PlayerCoverStyle.immersive]) {
    for (final localWorkspace in [true, false]) {
      testWidgets(
        'song title scrolls on the real player and resets on rotation: $style local=$localWorkspace',
        (tester) async {
          addTearDown(tester.view.reset);
          addTearDown(
            () => PlayerCoverSettings.instance.value = PlayerCoverStyle.classic,
          );
          await tester.runAsync(
            () => PlayerCoverSettings.instance.setCover(style),
          );
          PlayerService.instance.currentTrack.value = track;
          await mount(
            tester,
            const Size(390, 844),
            localWorkspace: localWorkspace,
            animations: true,
          );
          final title = find.byType(ScrollingSongTitle);
          final translation = find.descendant(
            of: title,
            matching: find.byType(Transform),
          );
          expect(title, findsOneWidget);
          expect(tester.widget<Text>(find.text(track.title).first).maxLines, 1);
          await tester.pump(const Duration(seconds: 2));
          expect(
            tester.widget<Transform>(translation).transform.storage[12],
            lessThan(0),
          );
          expect(find.text(track.title), findsNWidgets(2));
          final initialOffset = tester
              .widget<Transform>(translation)
              .transform
              .storage[12];
          final stride =
              (tester.getTopLeft(find.text(track.title).last).dx -
                      tester.getTopLeft(find.text(track.title).first).dx)
                  .abs();
          await tester.pump(
            Duration(microseconds: (stride / 32 * 1000000).round()),
          );
          expect(
            tester.widget<Transform>(translation).transform.storage[12],
            closeTo(initialOffset, 0.01),
          );
          await mount(
            tester,
            const Size(844, 390),
            localWorkspace: localWorkspace,
            animations: true,
          );
          expect(title, findsOneWidget);
          expect(tester.widget<Text>(find.text(track.title).first).maxLines, 1);
          if (translation.evaluate().isNotEmpty) {
            expect(
              tester.widget<Transform>(translation).transform.storage[12],
              0,
            );
          }
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  for (final localWorkspace in [true, false]) {
    testWidgets(
      'cover switches keep classic header and immersive song settings: $localWorkspace',
      (tester) async {
        addTearDown(tester.view.reset);
        await tester.runAsync(
          () => PlayerCoverSettings.instance.setCover(PlayerCoverStyle.classic),
        );
        addTearDown(
          () => PlayerCoverSettings.instance.value = PlayerCoverStyle.classic,
        );
        await mount(
          tester,
          const Size(390, 844),
          localWorkspace: localWorkspace,
          safe: const EdgeInsets.only(top: 24, bottom: 24),
        );
        final player = PlayerService.instance;
        final current = player.currentTrack.value;
        expect(find.byType(ScrollingSongTitle), findsOneWidget);
        expect(tester.widget<Text>(find.text(current!.title)).maxLines, 1);
        final queue = List.generate(player.queueLength, player.trackAt);
        final background = PlayerAppearanceSettings.instance.value;
        final audio = player.handler.player as ControlledAudioPlayer;
        final operations = [
          audio.plays,
          audio.pauses,
          audio.seeks,
          audio.stops,
        ];
        final original = find.widgetWithText(InkWell, '正在播放');
        expect(original.hitTestable(), findsOneWidget);
        expect(find.byTooltip('播放页设置'), findsNothing);
        await tester.tap(original);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.ensureVisible(
          find.byKey(const ValueKey('player-cover-immersive')),
        );
        await tester.tap(find.byKey(const ValueKey('player-cover-immersive')));
        await tester.runAsync(() async {});
        await tester.pump();
        expect(PlayerCoverSettings.instance.value, PlayerCoverStyle.immersive);
        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('正在播放'), findsNothing);
        final cover = find.byType(ImmersivePlayerCover);
        expect(cover, findsOneWidget);
        expect(tester.getRect(cover).left, 0);
        expect(tester.getRect(cover).top, 0);
        expect(tester.getRect(cover).width, 390);
        final title = find.byTooltip('播放页设置').hitTestable();
        expect(title.hitTestable(), findsOneWidget);
        expect(
          find.descendant(of: title, matching: find.text(current.title)),
          findsOneWidget,
        );
        expect(
          tester.getRect(find.byTooltip('收起播放器')).top,
          greaterThanOrEqualTo(24),
        );
        expect(
          find.byKey(const ValueKey('player-cover-lyric-preview')),
          findsOneWidget,
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await screenshot(tester, 'immersive-cover-$localWorkspace');
        await tester.tap(title);
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('歌词显示'), findsOneWidget);
        await tester.ensureVisible(
          find.byKey(const ValueKey('player-cover-classic')),
        );
        await tester.tap(find.byKey(const ValueKey('player-cover-classic')));
        await tester.runAsync(() async {});
        await tester.pump();
        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(milliseconds: 300));
        expect(original.hitTestable(), findsOneWidget);
        expect(find.byTooltip('播放页设置'), findsNothing);
        expect(find.byType(ImmersivePlayerCover), findsNothing);
        expect(player.currentTrack.value, current);
        expect(List.generate(player.queueLength, player.trackAt), queue);
        expect(PlayerAppearanceSettings.instance.value, background);
        expect([
          audio.plays,
          audio.pauses,
          audio.seeks,
          audio.stops,
        ], operations);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
    testWidgets(
      'player shortcut switches shared background without playback changes: $localWorkspace',
      (tester) async {
        addTearDown(tester.view.reset);
        await tester.runAsync(() async {
          await PlayerAppearanceSettings.instance.initialize();
          await PlayerAppearanceSettings.instance.setBackground(
            PlayerBackgroundStyle.flowing,
          );
        });
        await mount(
          tester,
          const Size(390, 844),
          localWorkspace: localWorkspace,
        );
        final player = PlayerService.instance;
        final track = player.currentTrack.value;
        final queue = List.generate(player.queueLength, player.trackAt);
        final position = player.position;
        final audio = player.handler.player as ControlledAudioPlayer;
        final actions = [audio.plays, audio.pauses, audio.seeks, audio.stops];
        final shortcut = find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.label == '播放页设置',
        );
        await tester.tap(shortcut);
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('播放页设置'), findsNothing);
        final background = find.byType(PlayerBackgroundPreferences);
        expect(
          find.ancestor(
            of: background,
            matching: find.byType(LyricDisplayPanel),
          ),
          findsOneWidget,
        );
        expect(
          find.ancestor(of: background, matching: find.byType(Card)),
          findsOneWidget,
        );
        expect(
          find.ancestor(of: background, matching: find.byType(BakaCard)),
          findsNothing,
        );
        expect(
          find.descendant(of: background, matching: find.byType(Icon)),
          findsNothing,
        );
        expect(
          tester.getTopLeft(find.text('播放页背景')).dy,
          greaterThan(tester.getTopLeft(find.text('罗马音')).dy),
        );
        final choice = find.byKey(
          const ValueKey('player-background-coverSoft'),
        );
        await tester.ensureVisible(choice);
        await tester.tap(choice);
        await tester.runAsync(() async {});
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          PlayerAppearanceSettings.instance.value,
          PlayerBackgroundStyle.coverSoft,
        );
        expect(
          tester
              .widget<FlowingBackground>(find.byType(FlowingBackground))
              .style,
          PlayerBackgroundStyle.coverSoft,
        );
        expect(player.currentTrack.value, track);
        expect(List.generate(player.queueLength, player.trackAt), queue);
        expect(player.position, position);
        expect([audio.plays, audio.pauses, audio.seeks, audio.stops], actions);
        await screenshot(tester, 'player-background-$localWorkspace');
        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('播放页设置'), findsNothing);
        expect(find.byType(PlayerPage), findsOneWidget);
        await tester.tap(shortcut);
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('歌词显示'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(
          () => PlayerAppearanceSettings.instance.setBackground(
            PlayerBackgroundStyle.flowing,
          ),
        );
      },
    );
  }

  for (final configuration in [
    (size: const Size(600, 1000), scale: 1.0),
    (size: const Size(320, 480), scale: 1.0),
    (size: const Size(390, 844), scale: 2.0),
    (size: const Size(568, 320), scale: 1.0),
    (size: const Size(844, 390), scale: 1.0),
  ]) {
    testWidgets(
      'immersive cover keeps controls and song settings reachable $configuration',
      (tester) async {
        addTearDown(tester.view.reset);
        await tester.runAsync(() => PlayerCoverSettings.instance.initialize());
        PlayerCoverSettings.instance.value = PlayerCoverStyle.immersive;
        addTearDown(
          () => PlayerCoverSettings.instance.value = PlayerCoverStyle.classic,
        );
        await mount(tester, configuration.size, scale: configuration.scale);
        for (final label in [
          '上一首',
          '下一首',
          PlayerService.instance.isPlaying ? '暂停' : '播放',
        ]) {
          expect(find.byTooltip(label).hitTestable(), findsOneWidget);
        }
        if (configuration.size.width > configuration.size.height) {
          await showDetails(tester);
        }
        final title = find.byTooltip('播放页设置').hitTestable();
        await tester.ensureVisible(title);
        await tester.tap(title);
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('歌词显示'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
        await screenshot(
          tester,
          'immersive-cover-compact-${configuration.size.width.toInt()}-${configuration.scale}',
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'local workspace exposes playback and lyrics without online actions',
    (tester) async {
      addTearDown(tester.view.reset);
      await mount(tester, const Size(390, 844), localWorkspace: true);
      expect(find.byTooltip('歌曲选项'), findsNothing);
      expect(find.byTooltip('歌曲评论'), findsNothing);
      expect(find.byTooltip('播放音质'), findsNothing);
      expect(find.byTooltip('播放队列'), findsOneWidget);
      expect(find.byType(PlayerSeekSlider), findsWidgets);
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.label == '播放页设置',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'cover style changes retain the selected lyric page and controller',
    (tester) async {
      addTearDown(tester.view.reset);
      PlayerCoverSettings.instance.value = PlayerCoverStyle.classic;
      addTearDown(
        () => PlayerCoverSettings.instance.value = PlayerCoverStyle.classic,
      );
      await mount(tester, const Size(390, 844));
      await tester.drag(find.byType(PageView), const Offset(-330, 0));
      for (var frame = 0; frame < 10; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final pager = tester.widget<PageView>(find.byType(PageView)).controller;
      expect(pager!.page, 1);
      final lyricController = tester
          .widget<ListView>(find.byType(ListView))
          .controller;
      await tester.drag(find.byType(ListView), const Offset(0, -120));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.widgetWithText(InkWell, '正在播放'));
      await tester.pump(const Duration(milliseconds: 300));
      final choice = find.byKey(const ValueKey('player-cover-immersive'));
      await tester.ensureVisible(choice);
      await tester.tap(choice);
      await tester.runAsync(() async {});
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        tester.widget<PageView>(find.byType(PageView)).controller,
        same(pager),
      );
      expect(pager.page, 1);
      expect(
        tester.widget<ListView>(find.byType(ListView)).controller,
        same(lyricController),
      );
      expect(
        find.byKey(const ValueKey('player-cover-lyric-preview')),
        findsNothing,
      );
      await mount(tester, const Size(844, 390));
      expect(find.byType(PageView), findsNWidgets(2));
      expect(
        tester.widget<ListView>(find.byType(ListView)).controller,
        same(lyricController),
      );
      await mount(tester, const Size(390, 844));
      expect(
        tester.widget<PageView>(find.byType(PageView)).controller!.page,
        1,
      );
      expect(
        tester.widget<ListView>(find.byType(ListView)).controller,
        same(lyricController),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'local listen empty home imports a folder without empty search actions',
    (tester) async {
      addTearDown(tester.view.reset);
      var additions = 0;
      var opens = 0, searches = 0;
      final session = _HomeSession(_HomeLibrary(empty: true));
      addTearDown(session.dispose);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: RepaintBoundary(
              key: const ValueKey('player-qa'),
              child: LocalListenPage(
                session: Future.value(session),
                onOpenLibrary: () => opens++,
                onSearchLibrary: () => searches++,
                onPlay: (_, _) async {},
                onAddDirectory: () async => additions++,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await waitForHome(tester, find.text('让音乐住进来'));
      expect(find.text('添加音乐目录'), findsOneWidget);
      expect(find.text('浏览曲库'), findsNothing);
      expect(tester.takeException(), isNull);
      await screenshot(tester, 'local-home-empty');
      await tester.tap(find.text('添加音乐目录'));
      await tester.pumpAndSettle();
      expect(additions, 1);
      expect(find.text('搜索本地曲库'), findsNothing);
      expect(searches, 0);
      expect(opens, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'local listen populated home opens the library without autoplay',
    (tester) async {
      addTearDown(tester.view.reset);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      final session = _HomeSession(_HomeLibrary());
      addTearDown(session.dispose);
      var opens = 0, searches = 0;
      var plays = 0;
      var additions = 0;
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: LocalListenPage(
              session: Future.value(session),
              onOpenLibrary: () => opens++,
              onSearchLibrary: () => searches++,
              onPlay: (_, _) async => plays++,
              onAddDirectory: () async => additions++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await waitForHome(
        tester,
        find.byKey(const ValueKey('local-record-shelf')),
      );
      expect(find.text('浏览曲库'), findsNothing);
      expect(find.text('添加音乐目录'), findsNothing);
      expect(find.text('曲库一瞥'), findsNothing);
      expect(find.text('Home song'), findsOneWidget);
      expect(opens, 0);
      expect(plays, 0);
      expect(opens, 0);
      expect(plays, 0);
      expect(additions, 0);
      expect(find.text('搜索本地曲库'), findsNothing);
      expect(searches, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'local listen preview plays its exact song, retries and rejects stale intents',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final library = _HomeLibrary();
      final session = _HomeSession(library);
      final opening = Future<LocalMusicSession>.value(session);
      var revision = 0, opens = 0;
      var scale = 1.0;
      final played = <Track>[];
      Widget home() => MiuixSystemTheme(
        child: MaterialApp(
          theme: ThemeData.light(),
          darkTheme: ThemeData.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: RepaintBoundary(
            key: const ValueKey('player-qa'),
            child: LocalPlaybackIntent(
              revision: revision,
              child: LocalListenPage(
                session: opening,
                onOpenLibrary: () => opens++,
                onSearchLibrary: () {},
                onAddDirectory: () async {},
                onPlay: (owner, track) async {
                  expect(identical(owner, session), isTrue);
                  played.add(track);
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(home());
      await tester.pumpAndSettle();
      expect(find.text('暂无艺术家标签'), findsOneWidget);
      await tester.tap(find.text('Home song'));
      await tester.pumpAndSettle();
      expect(opens, 0);
      expect(played.single.id, 'home-track');
      expect(played.single.providerId, Track.localProviderId);
      expect(played.single.raw['assetId'], 'home-asset');
      expect(played.single.title, 'Home song');
      library.offline = true;
      await tester.tap(find.text('Home song'));
      await tester.pumpAndSettle();
      expect(played, hasLength(1));
      expect(find.text('本地播放失败，请检查来源或重新扫描。'), findsOneWidget);
      library.offline = false;
      await tester.tap(find.text('Home song'));
      await tester.pumpAndSettle();
      expect(played, hasLength(2));
      expect(find.text('本地播放失败，请检查来源或重新扫描。'), findsNothing);
      library.pending = Completer<LocalSource>();
      await tester.tap(find.text('Home song'));
      await tester.pump();
      await tester.tap(find.text('Home song'));
      revision++;
      await tester.pumpWidget(home());
      library.pending!.complete(library.selected);
      await tester.pumpAndSettle();
      expect(played, hasLength(2));
      expect(tester.takeException(), isNull);
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      for (final brightness in Brightness.values) {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        scale = 2;
        for (final size in [const Size(390, 844), const Size(844, 390)]) {
          tester.view.physicalSize = size;
          await tester.pumpWidget(home());
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('Home song'));
          await tester.pumpAndSettle();
          final count = played.length;
          await tester.tap(find.text('Home song'));
          await tester.pumpAndSettle();
          expect(played, hasLength(count + 1));
          expect(tester.takeException(), isNull);
          await screenshot(
            tester,
            'local-home-preview-${brightness.name}-${size.width.toInt()}',
          );
        }
      }
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    },
  );

  testWidgets(
    'real preview advances while the full-page overlap stays buffered',
    (tester) async {
      addTearDown(tester.view.reset);
      PlayerCoverSettings.instance.value = PlayerCoverStyle.immersive;
      PlayerService.instance.currentTrack.value = Track(
        providerId: track.providerId,
        id: 98,
        title: 'Overlapping fixture',
        raw: {
          'lyric':
              '[1000,4000]Previous(1000,4000)\n[3000,4000]Current(3000,4000)',
        },
      );
      addTearDown(() {
        PlayerService.instance.currentTrack.value = track;
        PlayerCoverSettings.instance.value = PlayerCoverStyle.classic;
      });
      for (final size in [const Size(390, 844), const Size(844, 390)]) {
        await mount(tester, size);
        final preview = find.byType(MiniLyricPreview);
        final clock = tester
            .widget<LyricLineTile>(
              find.byType(LyricLineTile, skipOffstage: false).first,
            )
            .clock;
        final positions = StreamController<Duration>(sync: true);
        final playing = StreamController<bool>(sync: true);
        addTearDown(() async {
          await positions.close();
          await playing.close();
        });
        clock.bind(
          initialPosition: const Duration(seconds: 1),
          positionStream: positions.stream,
          playingStream: playing.stream,
        );
        await tester.pump();
        expect(tester.widget<MiniLyricPreview>(preview).lineIndex, 0);
        for (final seconds in [2, 3, 4, 5]) {
          positions.add(Duration(seconds: seconds));
          await tester.pump();
          expect(
            tester.widget<MiniLyricPreview>(preview).lineIndex,
            seconds < 3 ? 0 : 1,
          );
        }
        positions.add(const Duration(seconds: 2));
        await tester.pump();
        expect(tester.widget<MiniLyricPreview>(preview).lineIndex, 0);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
    },
  );

  testWidgets('immersive preview receives native intro and interlude states', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    PlayerCoverSettings.instance.value = PlayerCoverStyle.immersive;
    PlayerService.instance.currentTrack.value = Track(
      providerId: track.providerId,
      id: 99,
      title: 'Waiting fixture',
      raw: {
        'lyric': '[00:05.00]First\n[00:06.00]\n[00:14.00]Second\n[00:15.00]',
      },
    );
    addTearDown(() {
      PlayerService.instance.currentTrack.value = track;
      PlayerCoverSettings.instance.value = PlayerCoverStyle.classic;
    });
    for (final size in [const Size(390, 844), const Size(844, 390)]) {
      await mount(tester, size);
      final preview = find.byKey(const ValueKey('player-cover-lyric-preview'));
      final dots = find.descendant(
        of: preview,
        matching: find.byType(LyricInterludeDots),
      );
      final clock = tester
          .widget<LyricLineTile>(
            find.byType(LyricLineTile, skipOffstage: false).first,
          )
          .clock;
      final positions = StreamController<Duration>(sync: true);
      final playing = StreamController<bool>(sync: true);
      addTearDown(() async {
        await positions.close();
        await playing.close();
      });
      clock.bind(
        positionStream: positions.stream,
        playingStream: playing.stream,
      );
      await tester.pump();
      expect(dots, findsOneWidget);
      final bounds = tester.getRect(preview);
      positions.add(const Duration(seconds: 2));
      await tester.pump();
      expect(dots, findsOneWidget);
      expect(tester.widget<MiniLyricPreview>(preview).interlude!.nextLine, 0);
      await screenshot(tester, 'mini-waiting-intro-${size.width.toInt()}');
      positions.add(const Duration(seconds: 5));
      await tester.pump();
      expect(dots, findsNothing);
      expect(
        find.descendant(of: preview, matching: find.text('First')),
        findsOneWidget,
      );
      positions.add(const Duration(seconds: 7));
      await tester.pump();
      expect(dots, findsOneWidget);
      expect(tester.widget<MiniLyricPreview>(preview).interlude!.nextLine, 1);
      expect(tester.getRect(preview), bounds);
      positions.add(const Duration(seconds: 14));
      await tester.pump();
      expect(dots, findsNothing);
      expect(
        find.descendant(of: preview, matching: find.text('Second')),
        findsOneWidget,
      );
      positions.add(const Duration(seconds: 16));
      await tester.pump();
      expect(dots, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets(
    'immersive preview follows the clock and controls slide with cover',
    (tester) async {
      addTearDown(tester.view.reset);
      PlayerCoverSettings.instance.value = PlayerCoverStyle.immersive;
      addTearDown(
        () => PlayerCoverSettings.instance.value = PlayerCoverStyle.classic,
      );
      await mount(tester, const Size(390, 844));
      final preview = find.byKey(const ValueKey('player-cover-lyric-preview'));
      expect(find.byType(MiniLyricPreview), findsOneWidget);
      final clock = tester
          .widget<LyricLineTile>(
            find.byType(LyricLineTile, skipOffstage: false).first,
          )
          .clock;
      final positions = StreamController<Duration>(sync: true);
      final playing = StreamController<bool>(sync: true);
      clock.bind(
        positionStream: positions.stream,
        playingStream: playing.stream,
      );
      positions.add(const Duration(seconds: 35));
      await tester.pump();
      expect(
        find.descendant(of: preview, matching: find.textContaining('Line 35')),
        findsOneWidget,
      );
      positions.add(const Duration(seconds: 36));
      await tester.pump();
      expect(
        find.descendant(of: preview, matching: find.textContaining('Line 36')),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 6));
      final slider = find.byType(PlayerSeekSlider);
      expect(slider.hitTestable(), findsOneWidget);
      final origin = tester.getTopLeft(slider);
      final gesture = await tester.startGesture(const Offset(350, 400));
      await gesture.moveBy(const Offset(-100, 0));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getTopLeft(slider).dx, lessThan(origin.dx));
      await gesture.moveBy(const Offset(-240, 0));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 400));
      expect(slider.hitTestable(), findsNothing);
      await tester.tapAt(const Offset(200, 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(slider.hitTestable(), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      addTearDown(() async {
        await positions.close();
        await playing.close();
      });
    },
  );

  for (final local in [false, true]) {
    for (final scale in [1.0, 1.8]) {
      testWidgets(
        'immersive lyric header keeps actions and retained paging local=$local scale=$scale',
        (tester) async {
          addTearDown(tester.view.reset);
          PlayerLyricsHeaderSettings.instance.value = true;
          addTearDown(() => PlayerLyricsHeaderSettings.instance.value = true);
          PlayerCoverSettings.instance.value = PlayerCoverStyle.immersive;
          addTearDown(
            () => PlayerCoverSettings.instance.value = PlayerCoverStyle.classic,
          );
          final size = scale == 1 ? const Size(390, 844) : const Size(320, 568);
          await mount(
            tester,
            size,
            scale: scale,
            localWorkspace: local,
            safe: const EdgeInsets.only(top: 24, bottom: 24),
          );
          final player = PlayerService.instance;
          final current = player.currentTrack.value;
          final operations = [
            audio.plays,
            audio.pauses,
            audio.seeks,
            audio.stops,
          ];
          final lyrics = find.byWidgetPredicate(
            (w) => w is ListView && w.controller is LyricBrowseScrollController,
            skipOffstage: false,
          );
          final retained = tester.widget<ListView>(lyrics).controller;
          await tester.tap(
            find.byKey(const ValueKey('player-cover-lyric-preview')),
          );
          await tester.pump();
          for (var frame = 0; frame < 8; frame++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          final header = find.byType(ImmersiveLyricsHeader);
          expect(header.hitTestable(), findsOneWidget);
          expect(
            tester.widget<ImmersiveLyricsHeader>(header).title,
            current!.title,
          );
          expect(
            tester.widget<ImmersiveLyricsHeader>(header).artist,
            current.artists.join(' / '),
          );
          expect(tester.getRect(header).top, 24 + 32);
          final artwork = find.descendant(
            of: header,
            matching: find.byType(TrackArtwork),
          );
          expect(tester.getSize(artwork), const Size(60, 60));
          expect(tester.getRect(artwork).left, 32);
          expect(
            tester.getRect(lyrics).top,
            greaterThanOrEqualTo(tester.getRect(header).bottom),
          );
          expect(find.byType(PlayerSeekSlider).hitTestable(), findsNothing);
          await screenshot(tester, 'immersive-lyrics-header-$local-$scale');
          final favorite = find.byKey(
            const ValueKey('immersive-lyrics-favorite'),
          );
          final before = tester.widget<ImmersiveLyricsHeader>(header).favorite;
          final revision = LibraryService.instance.favoritesRevision.value;
          await tester.runAsync(() => tester.tap(favorite));
          for (var attempt = 0; attempt < 250; attempt++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump();
            final value = tester.widget<ImmersiveLyricsHeader>(header);
            if (LibraryService.instance.favoritesRevision.value > revision &&
                value.onFavorite != null &&
                value.favorite == !before) {
              break;
            }
          }
          expect(
            tester.widget<ImmersiveLyricsHeader>(header).favorite,
            !before,
          );
          expect(
            tester.widget<ImmersiveLyricsHeader>(header).onMore == null,
            local,
          );
          if (!local) {
            await tester.tap(
              find.byKey(const ValueKey('immersive-lyrics-more')),
            );
            await waitForHome(tester, find.byType(AdaptiveSheetBody));
            await tester.pump(const Duration(milliseconds: 300));
            expect(find.byType(AdaptiveSheetBody), findsOneWidget);
            await tester.binding.handlePopRoute();
            await tester.pump(const Duration(milliseconds: 300));
            expect(header.hitTestable(), findsOneWidget);
          }
          await tester.tap(
            find.byKey(const ValueKey('immersive-lyrics-show-cover')),
          );
          await tester.pump();
          for (var frame = 0; frame < 8; frame++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(header.hitTestable(), findsNothing);
          expect(find.byType(PlayerSeekSlider).hitTestable(), findsOneWidget);
          await tester.dragFrom(
            const Offset(200, 250),
            Offset(-size.width * .85, 0),
          );
          await tester.pump();
          for (var frame = 0; frame < 8; frame++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(header.hitTestable(), findsOneWidget);
          PlayerLyricsHeaderSettings.instance.value = false;
          await tester.pump();
          await tester.pump();
          expect(find.byType(ImmersiveLyricsHeader), findsNothing);
          expect(tester.getRect(lyrics).top, 24 + 60);
          expect(
            tester
                .widget<NowPlayingLayout>(find.byType(NowPlayingLayout))
                .showLyrics,
            isTrue,
          );
          PlayerLyricsHeaderSettings.instance.value = true;
          await tester.pump();
          await tester.pump();
          expect(header.hitTestable(), findsOneWidget);
          expect(tester.widget<ListView>(lyrics).controller, same(retained));
          expect(player.currentTrack.value, current);
          expect([
            audio.plays,
            audio.pauses,
            audio.seeks,
            audio.stops,
          ], operations);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }

  testWidgets(
    'landscape album and individual portraits open the existing detail pages',
    (tester) async {
      addTearDown(tester.view.reset);
      final player = PlayerService.instance;
      final previous = player.currentTrack.value;
      addTearDown(() => player.currentTrack.value = previous);
      final artwork = File('assets/branding/logo.png').absolute.uri.toString();
      final current = Track.fromJson({
        'id': 10,
        'title': '随风而行',
        'artwork': artwork,
        'singerList': [
          {
            'id': 'artist-a',
            'mid': 'singer-mid-a',
            'name': 'Artist A',
            'avatar': artwork,
          },
          {'id': 'artist-b', 'name': 'Artist B', 'avatar': artwork},
        ],
        'album': {'id': 'album-10', 'mid': 'album-mid', 'name': '海风与远方'},
      }, providerId: track.providerId);
      player.currentTrack.value = current;
      final operations = [audio.plays, audio.pauses, audio.seeks, audio.stops];
      await mount(tester, const Size(844, 390));
      await showDetails(tester);
      final album = find.byKey(const ValueKey('landscape-album'));
      await waitFor(
        tester,
        find.byWidgetPredicate(
          (w) =>
              w is InkWell &&
              w.key == const ValueKey('landscape-album') &&
              w.onTap != null,
        ),
      );
      await screenshot(tester, 'landscape-information-linked');
      for (final (key, kind, id, member) in [
        ('landscape-album', SearchKind.album, 'album-10', 'Album member'),
        (
          'landscape-artist-0',
          SearchKind.artist,
          'artist-a',
          'Works by Artist A',
        ),
        (
          'landscape-artist-1',
          SearchKind.artist,
          'artist-b',
          'Works by Artist B',
        ),
      ]) {
        final entry = find.byKey(ValueKey(key));
        await tester.ensureVisible(entry);
        await tester.pump(const Duration(milliseconds: 100));
        if (kind == SearchKind.artist) {
          final portrait = tester.widget<TrackArtwork>(
            find.descendant(of: entry, matching: find.byType(TrackArtwork)),
          );
          expect(portrait.url, artwork);
          expect(portrait.size, 56);
          expect(portrait.radius, 14);
          await screenshot(tester, 'landscape-information-$id');
        }
        await tester.tap(entry);
        await tester.pump(const Duration(milliseconds: 400));
        await waitFor(tester, find.text(member));
        final page = tester.widget<CollectionPage>(find.byType(CollectionPage));
        expect(page.entity.kind, kind);
        expect(page.entity.id, id);
        expect(find.byType(CollectionView), findsOneWidget);
        expect(find.textContaining('(id:'), findsNothing);
        Navigator.of(tester.element(find.byType(CollectionPage))).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(LandscapeSongDetails), findsOneWidget);
        expect(player.currentTrack.value, same(current));
        expect([
          audio.plays,
          audio.pauses,
          audio.seeks,
          audio.stops,
        ], operations);
      }
      await tester.ensureVisible(album);
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final style in [PlayerCoverStyle.classic, PlayerCoverStyle.immersive]) {
    testWidgets(
      'landscape information opens playback settings and more: $style',
      (tester) async {
        addTearDown(tester.view.reset);
        PlayerCoverSettings.instance.value = style;
        addTearDown(
          () => PlayerCoverSettings.instance.value = PlayerCoverStyle.classic,
        );
        final player = PlayerService.instance;
        final current = player.currentTrack.value;
        final info = player.handler.audioInfo.value;
        addTearDown(() => player.handler.audioInfo.value = info);
        player.handler.audioInfo.value = {
          'stage': 'ready',
          'codec': 'flac',
          'sampleRate': 96000,
          'sourceBits': 24,
          'sourceChannels': 2,
        };
        final operations = [
          audio.plays,
          audio.pauses,
          audio.seeks,
          audio.stops,
        ];
        await mount(tester, const Size(844, 390));
        expect(find.text('正在播放'), findsNothing);
        await showDetails(tester);
        expect(find.text('FLAC · 96 kHz'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('landscape-playback-details')),
        );
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(AudioPlaybackDetails), findsOneWidget);
        expect(find.text('音源'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(AudioPlaybackDetails), findsNothing);
        final polls = audio.diagnostics;
        await tester.pump(const Duration(seconds: 2));
        expect(audio.diagnostics, polls);
        await tester.tap(find.byTooltip('播放页设置').hitTestable());
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('歌词显示'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.byTooltip('歌曲选项').hitTestable());
        await waitFor(tester, find.text('加入歌单'));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byIcon(Icons.bedtime_outlined), findsNothing);
        await tester.scrollUntilVisible(
          find.text('定时停止'),
          150,
          scrollable: find
              .ancestor(
                of: find.text('加入歌单'),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text('定时停止'));
        await waitFor(tester, find.text('让声音陪你入睡'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.text('让声音陪你入睡'), findsOneWidget);
        expect(find.text('开始计时'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.text('让声音陪你入睡'), findsNothing);
        expect(find.byTooltip('播放页设置').hitTestable(), findsOneWidget);
        expect(player.currentTrack.value, same(current));
        expect([
          audio.plays,
          audio.pauses,
          audio.seeks,
          audio.stops,
        ], operations);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final style in [PlayerCoverStyle.classic, PlayerCoverStyle.immersive]) {
    testWidgets(
      'portrait more opens sleep timer without changing playback: $style',
      (tester) async {
        addTearDown(tester.view.reset);
        PlayerCoverSettings.instance.value = style;
        addTearDown(
          () => PlayerCoverSettings.instance.value = PlayerCoverStyle.classic,
        );
        final player = PlayerService.instance;
        player.currentTrack.value = track;
        final operations = [
          audio.plays,
          audio.pauses,
          audio.seeks,
          audio.stops,
        ];
        await mount(tester, const Size(390, 844));
        expect(find.byIcon(Icons.bedtime_outlined), findsNothing);
        expect(find.byIcon(Icons.bedtime_rounded), findsNothing);
        await tester.tap(find.byTooltip('歌曲选项').hitTestable());
        await waitFor(tester, find.text('定时停止'));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.ensureVisible(find.text('定时停止'));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text('定时停止'));
        await waitFor(tester, find.text('让声音陪你入睡'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.text('让声音陪你入睡'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.text('让声音陪你入睡'), findsNothing);
        expect(find.text('加入歌单'), findsNothing);
        expect(find.byTooltip('歌曲选项').hitTestable(), findsOneWidget);
        expect(player.currentTrack.value, same(track));
        expect([
          audio.plays,
          audio.pauses,
          audio.seeks,
          audio.stops,
        ], operations);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final local in [false, true]) {
    for (final portrait in [true, false]) {
      testWidgets(
        'mini lyric handoff keeps the real player stable: portrait=$portrait local=$local',
        (tester) async {
          addTearDown(tester.view.reset);
          PlayerCoverSettings.instance.value = portrait
              ? PlayerCoverStyle.immersive
              : PlayerCoverStyle.classic;
          addTearDown(
            () => PlayerCoverSettings.instance.value = PlayerCoverStyle.classic,
          );
          await mount(
            tester,
            portrait ? const Size(390, 844) : const Size(844, 390),
            localWorkspace: local,
            animations: true,
            safe: portrait
                ? const EdgeInsets.only(top: 24, bottom: 24)
                : const EdgeInsets.fromLTRB(24, 0, 24, 16),
          );
          final preview = find.byType(MiniLyricPreview);
          final clock = tester
              .widget<LyricLineTile>(
                find.byType(LyricLineTile, skipOffstage: false).first,
              )
              .clock;
          final positions = StreamController<Duration>(sync: true);
          final playing = StreamController<bool>(sync: true);
          addTearDown(() async {
            await positions.close();
            await playing.close();
          });
          clock.bind(
            initialPosition: const Duration(seconds: 35),
            positionStream: positions.stream,
            playingStream: playing.stream,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          final area = tester.getRect(preview);
          final slider = tester.getRect(find.byType(PlayerSeekSlider));
          final playerState = tester.state(find.byType(PlayerPage));
          final operations = [
            audio.plays,
            audio.pauses,
            audio.seeks,
            audio.stops,
          ];
          final prefix = 'mini-${portrait ? 'portrait' : 'landscape'}-$local';
          await screenshot(tester, '$prefix-before');

          Finder sentence(int index) => find.descendant(
            of: preview,
            matching: find.textContaining('Line $index '),
          );
          double alpha(int index) => tester
              .widget<Opacity>(
                find
                    .ancestor(
                      of: sentence(index),
                      matching: find.byType(Opacity),
                    )
                    .first,
              )
              .opacity;

          positions.add(const Duration(seconds: 36));
          await tester.pump();
          expect(sentence(35), findsOneWidget);
          expect(sentence(36), findsOneWidget);
          expect(alpha(35), 1);
          expect(alpha(36), 0);
          await screenshot(tester, '$prefix-000');
          var elapsed = 0;
          for (final milliseconds in [48, 96, 144, 240, 360, 384]) {
            await tester.pump(Duration(milliseconds: milliseconds - elapsed));
            elapsed = milliseconds;
            expect(tester.getRect(preview), area);
            expect(tester.getRect(find.byType(PlayerSeekSlider)), slider);
            if (milliseconds < 360) {
              expect(alpha(35), inExclusiveRange(0, 1));
              expect(alpha(36), inExclusiveRange(0, 1));
            }
            await screenshot(
              tester,
              '$prefix-${milliseconds.toString().padLeft(3, '0')}',
            );
          }
          expect(sentence(35), findsNothing);
          expect(alpha(36), 1);
          expect(area.height, greaterThanOrEqualTo(48));
          await tester.tap(preview);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(
            tester
                .widget<NowPlayingLayout>(find.byType(NowPlayingLayout))
                .showLyrics,
            isTrue,
          );
          expect(tester.state(find.byType(PlayerPage)), same(playerState));
          expect([
            audio.plays,
            audio.pauses,
            audio.seeks,
            audio.stops,
          ], operations);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }

  for (final coverStyle in [
    PlayerCoverStyle.classic,
    PlayerCoverStyle.immersive,
  ]) {
    testWidgets('cover spectrum never moves to lyrics bottom: $coverStyle', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      final previous = PlayerVisualizationSettings.instance.value;
      final previousCover = PlayerCoverSettings.instance.value;
      addTearDown(() {
        PlayerVisualizationSettings.instance.value = previous;
        PlayerCoverSettings.instance.value = previousCover;
      });
      PlayerCoverSettings.instance.value = coverStyle;
      PlayerVisualizationSettings.instance.value =
          const PlayerVisualizationOptions(
            style: PlayerVisualizationStyle.cover,
          );
      await mount(tester, const Size(390, 844));
      expect(find.byType(PlayerVisualization), findsOneWidget);
      final coverEffect = tester.getRect(find.byType(PlayerVisualization));
      expect(coverEffect.bottom, lessThan(700));
      final pager = find.byType(PageView).first;
      await tester.drag(pager, const Offset(-360, 0));
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        tester
            .widget<NowPlayingLayout>(find.byType(NowPlayingLayout))
            .showLyrics,
        isTrue,
      );
      expect(
        find.byType(PlayerVisualization, skipOffstage: false),
        findsNothing,
      );
      // Intentional bottom effects still work while lyrics are shown.
      PlayerVisualizationSettings.instance.value =
          const PlayerVisualizationOptions(
            style: PlayerVisualizationStyle.bars,
          );
      await tester.pump();
      expect(find.byType(PlayerVisualization), findsOneWidget);
      expect(tester.getRect(find.byType(PlayerVisualization)).bottom, 844);
      PlayerVisualizationSettings.instance.value =
          const PlayerVisualizationOptions(
            style: PlayerVisualizationStyle.cover,
          );
      await tester.pump();
      expect(
        find.byType(PlayerVisualization, skipOffstage: false),
        findsNothing,
      );
      await tester.drag(pager, const Offset(360, 0));
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        tester
            .widget<NowPlayingLayout>(find.byType(NowPlayingLayout))
            .showLyrics,
        isFalse,
      );
      expect(find.byType(PlayerVisualization), findsOneWidget);
      expect(
        tester.getRect(find.byType(PlayerVisualization)).bottom,
        closeTo(coverEffect.bottom, 1),
      );
      await mount(tester, const Size(1000, 600));
      expect(find.byType(PlayerVisualization), findsOneWidget);
      await showDetails(tester);
      expect(
        find.byType(PlayerVisualization, skipOffstage: false),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('real hidden lyrics catch up before swipe and split-mode paint', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    await mount(tester, const Size(390, 844));
    final pageState = tester.state(find.byType(PlayerPage));
    final tiles = find.byType(LyricLineTile, skipOffstage: false);
    final clock = tester.widget<LyricLineTile>(tiles.first).clock;
    final list = find.byWidgetPredicate(
      (widget) =>
          widget is ListView &&
          widget.controller is LyricBrowseScrollController,
      skipOffstage: false,
    );
    final scroll = tester.widget<ListView>(list).controller!;
    final positions = StreamController<Duration>(sync: true);
    final playing = StreamController<bool>(sync: true);
    final offset = PlayerService.instance.lyricOffsetMs;
    // Drive the production clock deterministically without a second player.
    clock.bind(
      positionStream: positions.stream,
      playingStream: playing.stream,
      initialPlaying: true,
      offsetMs: offset,
    );
    playing.add(false);
    addTearDown(() async {
      offset.value = 0;
      await positions.close();
      await playing.close();
    });
    expect(clock.lyricsVisible, isFalse);
    final sleeping = clock.lyricPosition.value;
    positions.add(const Duration(seconds: 35));
    offset.value = 200;
    await tester.pump();
    expect(clock.lyricPosition.value, sleeping);
    expect(find.text('00:35'), findsOneWidget);
    expect(
      tester.widget<PlayerSeekSlider>(find.byType(PlayerSeekSlider)).value,
      closeTo(35 / 180, .00001),
    );
    // Subsecond thumb motion survives the time-text optimization.
    positions.add(const Duration(milliseconds: 35100));
    await tester.pump();
    expect(
      tester.widget<PlayerSeekSlider>(find.byType(PlayerSeekSlider)).value,
      closeTo(35.1 / 180, .00001),
    );
    final pager = find.byType(PageView);
    final gesture = await tester.startGesture(tester.getCenter(pager));
    await gesture.moveBy(const Offset(-25, 0));
    await gesture.moveBy(const Offset(-30, 0));
    await tester.pump();
    expect(clock.lyricsVisible, isTrue);
    expect(clock.lyricPosition.value, const Duration(milliseconds: 35300));
    expect(
      tester
          .widgetList<LyricLineTile>(tiles)
          .where((tile) => tile.isActive)
          .map((tile) => tile.line.text),
      contains('Line 35 — landscape lyrics'),
    );
    expect(tester.widget<ListView>(list).controller, same(scroll));
    await gesture.moveBy(const Offset(-300, 0));
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    tester
        .widget<NowPlayingLayout>(find.byType(NowPlayingLayout))
        .onPageChanged!(false);
    await tester.pump();
    await tester.pump();
    expect(clock.lyricsVisible, isFalse);
    positions.add(const Duration(seconds: 50));
    expect(clock.lyricPosition.value, const Duration(milliseconds: 35300));

    // The dependency pass primes the retained pane before the FIRST wide
    // frame, rather than waiting for a post-frame visibility callback.
    const wide = Size(844, 390);
    tester.view.physicalSize = wide;
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: const MediaQuery(
            data: MediaQueryData(size: wide, disableAnimations: true),
            child: RepaintBoundary(
              key: ValueKey('player-qa'),
              child: PlayerPage(),
            ),
          ),
        ),
      ),
    );
    expect(tester.state(find.byType(PlayerPage)), same(pageState));
    expect(clock.lyricsVisible, isTrue);
    expect(clock.lyricPosition.value, const Duration(milliseconds: 50200));
    expect(
      tester
          .widgetList<LyricLineTile>(tiles)
          .where((tile) => tile.isActive)
          .map((tile) => tile.line.text),
      contains('Line 50 — landscape lyrics'),
    );
    expect(tester.widget<ListView>(list).controller, same(scroll));
    await mount(tester, const Size(390, 844));
    expect(clock.lyricsVisible, isFalse);
    expect(tester.widget<ListView>(list).controller, same(scroll));
    tester
        .widget<NowPlayingLayout>(find.byType(NowPlayingLayout))
        .onPageChanged!(true);
    await tester.pump();
    await tester.pump();
    await tester.drag(list, const Offset(0, 200));
    await tester.pump(const Duration(milliseconds: 100));
    scroll.jumpTo(scroll.offset);
    await tester.pump();
    final manualOffset = scroll.offset;
    final followTarget = tester
        .widget<LyricScrollMotion>(
          find.byType(LyricScrollMotion, skipOffstage: false).first,
        )
        .target;
    final manualFollowOffset = followTarget.value!.offset;
    final browseDisplacement = manualOffset - manualFollowOffset;
    expect(browseDisplacement.abs(), greaterThan(1));
    tester
        .widget<NowPlayingLayout>(find.byType(NowPlayingLayout))
        .onPageChanged!(false);
    await tester.pump();
    await tester.pump();
    positions.add(const Duration(seconds: 55));
    await tester.pump();
    expect(clock.lyricPosition.value, const Duration(milliseconds: 50200));
    expect(scroll.offset, manualOffset);
    expect(followTarget.value!.offset, manualFollowOffset);
    tester
        .widget<NowPlayingLayout>(find.byType(NowPlayingLayout))
        .onPageChanged!(true);
    await tester.pump();
    await tester.pump();
    expect(
      followTarget.value!.offset,
      greaterThan(manualFollowOffset),
      reason: 'visible lyrics catch up to the current natural follow baseline',
    );
    expect(
      scroll.offset - followTarget.value!.offset,
      closeTo(browseDisplacement, .01),
      reason: 'hidden resume preserves browsing displacement instead of freezing playback follow',
    );
    expect(clock.lyricPosition.value, const Duration(milliseconds: 55200));
    expect(followTarget.value!.anchor, 55);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final size in [const Size(600, 1000), const Size(1200, 2000)]) {
    testWidgets('real portrait tablet $size defaults to cover and can page', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      await mount(tester, size);
      expect(find.byType(PageView), findsOneWidget);
      expect(
        tester.widget<PageView>(find.byType(PageView)).controller!.page,
        0,
      );
      expect(
        tester
            .widget<NowPlayingLayout>(find.byType(NowPlayingLayout))
            .showLyrics,
        isFalse,
      );
      await tester.drag(find.byType(PageView), Offset(-size.width * .8, 0));
      // The playback clock never settles; advance just the pager's spring.
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        tester.widget<PageView>(find.byType(PageView)).controller!.page,
        1,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('landscape spacing respects safe areas and large text', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    const safe = EdgeInsets.fromLTRB(24, 24, 12, 16);
    for (final scale in [1.0, 1.6]) {
      await mount(tester, const Size(844, 390), safe: safe, scale: scale);
      final pane = tester.getRect(
        find.byKey(const PageStorageKey('landscape-artwork-pages')),
      );
      final metadata = tester.getRect(find.byTooltip('收藏歌曲'));
      final preview = tester.getRect(find.byType(MiniLyricPreview));
      final cover = tester.getRect(
        find
            .descendant(
              of: find.byKey(const PageStorageKey('landscape-artwork-pages')),
              matching: find.byType(TrackArtwork),
            )
            .first,
      );
      expect(preview.left, closeTo(cover.left, .01));
      expect(preview.width, closeTo(cover.width, .01));
      expect(preview.top - cover.bottom, closeTo(4, .01));
      expect(preview.bottom, lessThanOrEqualTo(pane.bottom));
      expect(preview.height, greaterThanOrEqualTo(48));
      final progress = tester.getRect(find.byType(PlayerSeekSlider));
      final controls = tester.getRect(
        find.byTooltip(PlayerService.instance.isPlaying ? '暂停' : '播放'),
      );
      final tools = tester.getRect(find.byTooltip('播放队列'));
      if (scale == 1) {
        expect(metadata.top - pane.top, greaterThan(pane.height * .15));
        expect(metadata.top - pane.top, lessThan(pane.height * .3));
      }
      expect(metadata.bottom, lessThan(progress.top));
      expect(progress.bottom, lessThan(controls.top));
      expect(controls.bottom, lessThanOrEqualTo(tools.top));
      expect(tools.bottom, lessThanOrEqualTo(pane.bottom));
      expect(find.byTooltip('播放队列').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await screenshot(tester, 'landscape-safe-$scale');
    }
    await tester.pumpWidget(const SizedBox());
  });

  for (final size in [
    const Size(1280, 720),
    const Size(1280, 853),
    const Size(1920, 1280),
  ]) {
    for (final scale in [1.0, 1.6]) {
      testWidgets('tablet artwork and controls stay balanced: $size/$scale', (
        tester,
      ) async {
        addTearDown(tester.view.reset);
        await mount(
          tester,
          size,
          safe: const EdgeInsets.fromLTRB(24, 24, 12, 16),
          scale: scale,
        );
        final paneFinder = find.byKey(
          const PageStorageKey('landscape-artwork-pages'),
        );
        final pane = tester.getRect(paneFinder);
        final cover = tester.getRect(
          find
              .descendant(of: paneFinder, matching: find.byType(TrackArtwork))
              .first,
        );
        final preview = tester.getRect(find.byType(MiniLyricPreview));
        expect(cover.width, closeTo(cover.height, .01));
        expect(preview.left, closeTo(cover.left, .01));
        expect(preview.width, closeTo(cover.width, .01));
        expect(preview.top - cover.bottom, closeTo(4, .01));
        expect(preview.bottom - cover.top, lessThanOrEqualTo(600));
        expect(
          cover.top - pane.top,
          closeTo(pane.bottom - preview.bottom, .01),
        );
        final metadata = tester.getRect(find.byTooltip('收藏歌曲'));
        final progress = tester.getRect(find.byType(PlayerSeekSlider));
        final transport = tester.getRect(
          find.byTooltip(PlayerService.instance.isPlaying ? '暂停' : '播放'),
        );
        final tools = tester.getRect(find.byTooltip('播放队列'));
        expect(metadata.bottom, lessThan(progress.top));
        expect(progress.bottom, lessThan(transport.top));
        expect(transport.bottom, lessThanOrEqualTo(tools.top));
        expect(tools.bottom - metadata.top, lessThanOrEqualTo(600));
        expect(find.byTooltip('播放队列').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        await screenshot(
          tester,
          'tablet-balanced-${size.width.toInt()}-$scale',
        );
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  for (final size in [
    const Size(568, 320),
    const Size(667, 375),
    const Size(844, 390),
    const Size(1280, 600),
    const Size(1280, 720),
    const Size(1600, 800),
  ]) {
    testWidgets(
      'real player primary controls are directly reachable at $size',
      (tester) async {
        addTearDown(tester.view.reset);
        await mount(tester, size);
        expect(find.byType(PageView), findsNWidgets(3));
        expect(tester.takeException(), isNull);
        final toggleLabel = PlayerService.instance.isPlaying ? '暂停' : '播放';
        for (final label in [toggleLabel, '上一首', '下一首']) {
          final button = find.byTooltip(label).hitTestable();
          expect(button, findsOneWidget, reason: label);
          final target = find.ancestor(
            of: button,
            matching: find.byType(IconButton),
          );
          final rect = tester.getRect(target);
          final buttonSize = tester.getSize(target);
          expect(buttonSize.width, greaterThanOrEqualTo(48), reason: label);
          expect(buttonSize.height, greaterThanOrEqualTo(48), reason: label);
          expect(rect.top, greaterThanOrEqualTo(0));
          expect(rect.bottom, lessThanOrEqualTo(size.height));
        }
        final artwork = tester.getRect(
          find.byKey(const PageStorageKey('landscape-artwork-pages')),
        );
        final tools = tester.getRect(find.byTooltip('播放队列'));
        final transport = tester.getRect(find.byTooltip(toggleLabel));
        final favorite = tester.getRect(find.byTooltip('收藏歌曲'));
        final progress = tester.getRect(find.byType(PlayerSeekSlider));
        if (size.height >= 390 && size.height <= 600) {
          expect(favorite.top, greaterThanOrEqualTo(size.height * .15));
          expect(favorite.top, lessThan(size.height * .3));
          expect(progress.center.dy, greaterThan(size.height * .38));
          expect(progress.center.dy, lessThan(size.height * .58));
          expect(transport.center.dy, greaterThan(size.height * .55));
          expect(transport.center.dy, lessThan(size.height * .77));
          expect(tools.center.dy, greaterThan(size.height * .77));
          expect(tools.center.dy, lessThan(size.height * .91));
        }
        expect(favorite.left, greaterThan(artwork.right));
        expect(find.text('正在播放'), findsNothing);
        expect(find.byTooltip('收起播放器'), findsNothing);
        expect(find.byTooltip('歌曲选项').hitTestable(), findsNothing);
        expect(tools.top, greaterThanOrEqualTo(transport.bottom));
        expect(tools.bottom, lessThanOrEqualTo(size.height - 8));
        for (final label in ['顺序播放', '音频效果', '歌曲评论', '播放队列']) {
          expect(find.byTooltip(label).hitTestable(), findsOneWidget);
        }
        expect(find.byIcon(Icons.lyrics_outlined), findsNothing);
        await screenshot(tester, 'landscape-${size.width.toInt()}');
        await showDetails(tester);
        final settings = find.byTooltip('播放页设置').hitTestable();
        expect(tester.getSize(settings).height, greaterThanOrEqualTo(48));
        expect(
          tester.getRect(settings).right,
          lessThanOrEqualTo(artwork.right),
        );
        await tester.tap(settings);
        await tester.pump();
        expect(find.text('歌词显示'), findsOneWidget);
        expect(find.text('显示歌词'), findsNothing);
        Navigator.of(tester.element(find.text('歌词显示'))).pop();
        await tester.pump();
        await screenshot(tester, 'landscape-details-${size.width.toInt()}');
        await tester.tap(find.byTooltip('返回封面').hitTestable());
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(seconds: 6));
        await tester.pump(const Duration(milliseconds: 400));
        // The landscape control page stays available even after the idle delay.
        expect(find.byTooltip(toggleLabel).hitTestable(), findsOneWidget);
        await screenshot(tester, 'immersed-${size.width.toInt()}');
        await tester.tapAt(Offset(size.width / 4, size.height / 2));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byTooltip(toggleLabel).hitTestable(), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final local in [false, true]) {
    testWidgets(
      'player audio effects keeps app theme and returns to player: $local',
      (tester) async {
        addTearDown(tester.view.reset);
        await mount(tester, const Size(390, 844), localWorkspace: local);
        await tester.tap(find.byTooltip('音频效果'));
        await tester.pumpAndSettle();
        final effects = find.byType(AudioEffectsSheet);
        expect(effects, findsOneWidget);
        final sheetContext = tester.element(effects);
        expect(
          Theme.of(sheetContext).brightness,
          MiuixTheme.of(sheetContext).brightness,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(effects, findsNothing);
        expect(find.byType(PlayerPage), findsOneWidget);
        expect(find.byTooltip('音频效果').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final local in [false, true]) {
    testWidgets(
      'landscape panes swipe independently and queue returns: $local',
      (tester) async {
        addTearDown(tester.view.reset);
        await mount(tester, const Size(844, 390), localWorkspace: local);
        final state = tester.state(find.byType(PlayerPage));
        final player = PlayerService.instance;
        final track = player.currentTrack.value;
        final operations = [
          audio.plays,
          audio.pauses,
          audio.seeks,
          audio.stops,
        ];
        final left = find.byKey(
          const PageStorageKey('landscape-artwork-pages'),
        );
        final right = find.byWidgetPredicate(
          (w) =>
              w is PageView &&
              w.scrollDirection == Axis.horizontal &&
              w.key == null,
        );
        final vertical = find.byWidgetPredicate(
          (w) => w is PageView && w.scrollDirection == Axis.vertical,
        );
        Future<void> settlePages() async {
          for (var i = 0; i < 8; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
        }

        await tester.drag(left, const Offset(-330, 0));
        await settlePages();
        expect(find.text('音频信息').hitTestable(), findsOneWidget);
        expect(find.byType(PlayerSeekSlider).hitTestable(), findsOneWidget);
        await screenshot(tester, 'landscape-details-$local');
        await tester.dragFrom(
          tester.getRect(right).topCenter + const Offset(0, 16),
          Offset(-tester.getSize(right).width * .8, 0),
        );
        await settlePages();
        expect(find.byType(PlayerSeekSlider).hitTestable(), findsNothing);
        expect(find.text('音频信息').hitTestable(), findsOneWidget);
        final lyrics = find.byWidgetPredicate(
          (w) => w is ListView && w.controller is LyricBrowseScrollController,
        );
        expect(lyrics.hitTestable(), findsOneWidget);
        final controller = tester.widget<ListView>(lyrics).controller;
        await screenshot(tester, 'landscape-lyrics-$local');
        await tester.drag(right, const Offset(330, 0));
        await settlePages();
        final area = tester.getRect(right);
        await tester.dragFrom(
          Offset(area.center.dx, area.top + 36),
          const Offset(0, -220),
        );
        await settlePages();
        expect(tester.widget<PageView>(vertical).controller!.page, 1);
        expect(find.text('播放队列').hitTestable(), findsOneWidget);
        expect(find.text('向下滑动返回播放界面'), findsNothing);
        expect(find.byTooltip('关闭').hitTestable(), findsNothing);
        expect(find.byTooltip('收起播放器'), findsNothing);
        await screenshot(tester, 'landscape-queue-$local');
        await tester.dragFrom(
          Offset(area.center.dx, area.top + 28),
          const Offset(0, 240),
        );
        await settlePages();
        expect(tester.widget<PageView>(vertical).controller!.page, 0);
        await tester.tap(find.byTooltip('播放队列').hitTestable());
        await settlePages();
        expect(tester.widget<PageView>(vertical).controller!.page, 1);
        await tester.binding.handlePopRoute();
        await settlePages();
        expect(tester.widget<PageView>(vertical).controller!.page, 0);
        expect(tester.state(find.byType(PlayerPage)), same(state));
        await tester.dragFrom(
          tester.getRect(right).topCenter + const Offset(0, 16),
          Offset(-tester.getSize(right).width * .8, 0),
        );
        await settlePages();
        expect(tester.widget<ListView>(lyrics).controller, same(controller));
        expect(player.currentTrack.value, same(track));
        expect([
          audio.plays,
          audio.pauses,
          audio.seeks,
          audio.stops,
        ], operations);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'safe area, large type and rotation keep playback and view choice',
    (tester) async {
      addTearDown(tester.view.reset);
      const safe = EdgeInsets.fromLTRB(44, 0, 44, 21);
      await mount(tester, const Size(844, 390), safe: safe, scale: 1.6);
      final state = tester.state(find.byType(PlayerPage));
      final toggleLabel = PlayerService.instance.isPlaying ? '暂停' : '播放';
      final pause = tester.getRect(find.byTooltip(toggleLabel));
      expect(pause.left, greaterThanOrEqualTo(44));
      expect(pause.bottom, lessThanOrEqualTo(369));
      await showDetails(tester);
      await tester.tap(find.byTooltip('播放页设置').hitTestable());
      await tester.pump();
      expect(find.text('歌词显示'), findsOneWidget);
      expect(find.text('显示歌词'), findsNothing);
      expect(find.byIcon(Icons.lyrics_outlined), findsNothing);
      final fontSize = find.byKey(const ValueKey('lyric-font-size'));
      tester.widget<Slider>(fontSize).onChanged!(32);
      await tester.pump();
      expect(find.text('32'), findsOneWidget);
      Navigator.of(tester.element(find.text('歌词显示'))).pop();
      await tester.pump();
      await mount(tester, const Size(390, 844), scale: 1.6);
      expect(tester.state(find.byType(PlayerPage)), same(state));
      expect(find.byIcon(Icons.lyrics_outlined), findsNothing);
      expect(
        tester
            .widget<NowPlayingLayout>(find.byType(NowPlayingLayout))
            .showLyrics,
        isFalse,
      );
      await mount(tester, const Size(844, 390), safe: safe, scale: 1.6);
      expect(tester.state(find.byType(PlayerPage)), same(state));
      expect(find.byIcon(Icons.lyrics_outlined), findsNothing);
      expect(find.byType(PlayerSeekSlider).hitTestable(), findsOneWidget);
      await showDetails(tester);
      await tester.tap(find.byTooltip('播放页设置').hitTestable());
      await tester.pump();
      expect(find.text('32'), findsOneWidget);
      expect(find.text('显示歌词'), findsNothing);
      Navigator.of(tester.element(find.text('歌词显示'))).pop();
      await tester.pump();
      expect(PlayerService.instance.currentTrack.value, same(track));
      expect(audio.stops, 0);
      expect(audio.source, isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final localWorkspace in [true, false]) {
    testWidgets('real player dismisses over WorkspaceShell: $localWorkspace', (
      tester,
    ) async {
      final statusBarRequests = <bool>[];
      const screen = MethodChannel('cc.baka.music/screen');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(screen, (call) async {
        if (call.method == 'setStatusBarHidden') {
          statusBarRequests.add(call.arguments as bool);
        }
        return null;
      });
      await PlayerStatusBarSettings.instance.setEnabled(true);
      addTearDown(() async {
        await PlayerStatusBarSettings.instance.setEnabled(false);
        messenger.setMockMethodCallHandler(screen, null);
      });
      addTearDown(tester.view.reset);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      final owner = Harness();
      final capture = GlobalKey();
      await owner.mount(
        tester,
        displayCornerRadii: const BorderRadius.all(Radius.circular(42)),
        wrap: (app) => RepaintBoundary(
          key: capture,
          child: MiuixSystemTheme(child: app),
        ),
      );
      Future<List<int>> originPixel({bool includeCorners = false}) async =>
          (await tester.runAsync(() async {
            final boundary =
                capture.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: 1);
            final bytes = (await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!;
            final pixel = [
              for (final position in [
                100 * image.width + 195,
                if (includeCorners) ...[
                  0,
                  image.width - 1,
                  (image.height - 1) * image.width,
                  image.height * image.width - 1,
                ],
              ])
                for (var channel = 0; channel < 4; channel++)
                  bytes.getUint8(position * 4 + channel),
            ];
            image.dispose();
            return pixel;
          }))!;
      final workspace = localWorkspace ? 'local' : 'online';
      if (!localWorkspace) {
        final unlock = owner.runtime.unlock(confirmed: true);
        await tester.pump();
        await unlock;
        await owner.mode(tester, WorkspaceMode.online);
      }
      await tester.tap(find.text('$workspace detail'));
      await tester.pumpAndSettle();
      final detail = find.byKey(ValueKey('$workspace-detail'));
      final origin = tester.element(detail);
      final originColor = await originPixel();
      final originCorners = await originPixel(includeCorners: true);
      final player = PlayerService.instance;
      final current = player.currentTrack.value;
      final operations = [audio.plays, audio.pauses, audio.seeks, audio.stops];
      final originalCover = PlayerCoverSettings.instance.value;
      addTearDown(() => PlayerCoverSettings.instance.value = originalCover);
      for (final (useButton, pv) in [
        (false, false),
        (true, false),
        (false, true),
        (true, true),
      ]) {
        PlayerCoverSettings.instance.value = pv
            ? PlayerCoverStyle.realtimePv
            : PlayerCoverStyle.classic;
        unawaited(openPlayerPage(origin, localWorkspace: localWorkspace));
        await tester.pump();
        expect(await originPixel(), originColor);
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(PlayerPage), findsOneWidget);
        expect(statusBarRequests.last, isTrue);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pump();
        expect(find.byTooltip('收起播放器').hitTestable(), findsOneWidget);
        if (useButton) {
          await tester.tap(find.byTooltip('收起播放器'));
        } else {
          final gesture = await tester.startGesture(const Offset(195, 175));
          await gesture.moveBy(const Offset(0, 30));
          await gesture.moveBy(const Offset(0, 280));
          await tester.pump();
          expect(await originPixel(), originColor);
          expect(
            tester
                .widget<FractionalTranslation>(
                  find.byKey(const ValueKey('player-page-slide')),
                )
                .translation
                .dy,
            greaterThan(.3),
          );
          await gesture.up();
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(PlayerPage), findsNothing);
        expect(statusBarRequests.last, isFalse);
        expect(tester.element(detail), same(origin));
        expect(await originPixel(includeCorners: true), originCorners);
      }
      PlayerCoverSettings.instance.value = PlayerCoverStyle.classic;
      unawaited(openPlayerPage(origin, localWorkspace: localWorkspace));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pump();
      await tester.drag(find.byType(PageView), const Offset(-330, 0));
      await tester.pump(const Duration(milliseconds: 400));
      final lyrics = find.descendant(
        of: find.byType(PlayerPage),
        matching: find.byType(ListView),
      );
      expect(lyrics, findsOneWidget);
      final lyricScroll = tester.widget<ListView>(lyrics).controller!;
      Future<void> predictiveBack(String method, [double progress = 0]) async {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'flutter/backgesture',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, {
              'touchOffset': [5.0 + progress * 300, 300.0],
              'progress': progress,
              'swipeEdge': 0,
            }),
          ),
          (_) {},
        );
        await tester.pump();
      }

      Future<void> dragWithLyricTicks() async {
        await predictiveBack('startBackGesture');
        for (final progress in [.12, .25, .4]) {
          await predictiveBack('updateBackGestureProgress', progress);
          lyricScroll.jumpTo(
            (lyricScroll.offset + 20).clamp(
              0.0,
              lyricScroll.position.maxScrollExtent,
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          expect(
            tester
                .widget<FractionalTranslation>(
                  find.byKey(const ValueKey('player-page-slide')),
                )
                .translation
                .dy,
            closeTo(progress, .001),
          );
          expect(await originPixel(), originColor);
        }
      }

      await dragWithLyricTicks();
      await predictiveBack('cancelBackGesture');
      await tester.pump(const Duration(milliseconds: 300));
      expect(statusBarRequests.last, isTrue);
      expect(
        tester
            .widget<FractionalTranslation>(
              find.byKey(const ValueKey('player-page-slide')),
            )
            .translation
            .dy,
        0,
      );
      unawaited(
        showDialog<void>(
          context: tester.element(find.byType(PlayerPage)),
          builder: (_) => const AlertDialog(content: Text('player popup')),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(statusBarRequests.last, isFalse);
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('player popup'), findsNothing);
      expect(find.byType(PlayerPage), findsOneWidget);
      expect(statusBarRequests.last, isTrue);
      await dragWithLyricTicks();
      await predictiveBack('commitBackGesture');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(find.byType(PlayerPage), findsNothing);
      expect(statusBarRequests.last, isFalse);
      expect(tester.element(detail), same(origin));
      expect(await originPixel(includeCorners: true), originCorners);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('$workspace detail'), findsOneWidget);
      expect(player.currentTrack.value, same(current));
      expect([audio.plays, audio.pauses, audio.seeks, audio.stops], operations);
      expect(tester.takeException(), isNull);
      await owner.finish(tester);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pump();
    });
  }

  testWidgets(
    'manual lyric browsing keeps its line when rotation rewraps text',
    (tester) async {
      addTearDown(tester.view.reset);
      await mount(tester, const Size(390, 844));
      expect(find.byIcon(Icons.lyrics_outlined), findsNothing);
      expect(find.byTooltip('收起播放器'), findsOneWidget);
      expect(find.byTooltip('歌曲选项'), findsOneWidget);
      await tester.drag(find.byType(PageView), const Offset(-330, 0));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      final list = find.byType(ListView);
      expect(
        tester
            .widget<NowPlayingLayout>(find.byType(NowPlayingLayout))
            .showLyrics,
        isTrue,
      );
      expect(
        tester.widget<PageView>(find.byType(PageView)).controller!.page,
        1,
      );
      expect(list, findsOneWidget, reason: 'loaded lyrics are visible');
      await tester.drag(list, const Offset(0, -680));
      await tester.pump(const Duration(milliseconds: 200));
      final scroll = tester.widget<ListView>(list).controller!;
      scroll.jumpTo(scroll.offset); // Stop the test gesture's ballistic tail.
      await tester.pump();
      String anchorLine() {
        final viewport = tester.getRect(list);
        final y = viewport.top + viewport.height * 7 / 16;
        final tile = find.byType(LyricLineTile).evaluate().singleWhere((
          element,
        ) {
          final rect = tester.getRect(find.byWidget(element.widget));
          return rect.top <= y && rect.bottom > y;
        });
        return (tile.widget as LyricLineTile).line.text;
      }

      final line = anchorLine();
      final oldOffset = tester.widget<ListView>(list).controller!.offset;
      await mount(tester, const Size(667, 375), scale: 1.6);
      expect(anchorLine(), line);
      expect(
        tester.widget<ListView>(list).controller!.offset,
        isNot(closeTo(oldOffset, 1)),
        reason: 'line anchoring, rather than restoring stale pixel coordinates',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final local in [false, true]) {
    testWidgets(
      'classic cover stays visible; lyrics respect shared auto hide local=$local',
      (tester) async {
        addTearDown(tester.view.reset);
        final original = PlayerControlsSettings.instance.value;
        addTearDown(() => PlayerControlsSettings.instance.value = original);
        PlayerControlsSettings.instance.value = true;
        PlayerCoverSettings.instance.value = PlayerCoverStyle.classic;
        if (!audio.loadStarted.isCompleted) {
          await tester.runAsync(() async {
            unawaited(PlayerService.instance.playQueue([track]));
            await Future<void>.delayed(const Duration(milliseconds: 100));
          });
        }
        expect(PlayerService.instance.isPlaying, isTrue);
        const portrait = Size(390, 844);
        await mount(tester, portrait, localWorkspace: local, animations: true);
        bool visible() => tester
            .widget<NowPlayingLayout>(find.byType(NowPlayingLayout))
            .controlsVisible;
        Future<void> idle() async {
          await tester.pump(const Duration(seconds: 6));
          await tester.pump(const Duration(milliseconds: 400));
        }

        await idle();
        expect(visible(), isTrue);
        expect(find.byTooltip('暂停').hitTestable(), findsOneWidget);
        await tester.tap(find.text('正在播放'));
        await tester.pump(const Duration(milliseconds: 300));
        await idle();
        expect(visible(), isTrue);
        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(milliseconds: 300));
        await idle();
        expect(visible(), isTrue);
        await tester.drag(find.byType(PageView), const Offset(-330, 0));
        await tester.pump(const Duration(milliseconds: 400));
        expect(visible(), isTrue);
        await tester.pump(const Duration(seconds: 4));
        expect(visible(), isTrue);
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(milliseconds: 400));
        expect(visible(), isFalse);
        expect(find.byTooltip('暂停').hitTestable(), findsNothing);
        final pauses = audio.pauses;
        await tester.tapAt(const Offset(195, 180));
        await tester.pump(const Duration(milliseconds: 400));
        expect(visible(), isTrue);
        expect(audio.pauses, pauses);
        await idle();
        expect(visible(), isFalse);
        await tester.runAsync(
          () => PlayerControlsSettings.instance.setEnabled(false),
        );
        await tester.pump(const Duration(milliseconds: 400));
        expect(visible(), isTrue);
        await idle();
        expect(visible(), isTrue);
        await tester.runAsync(
          () => PlayerControlsSettings.instance.setEnabled(true),
        );
        // Restart the idle period with a real user gesture in the test clock.
        await tester.tapAt(const Offset(195, 180));
        await tester.pump();
        await idle();
        expect(visible(), isFalse);
        // Rotation and accessibility must reveal even an already hidden bar.
        await mount(tester, const Size(844, 390), localWorkspace: local);
        await idle();
        expect(visible(), isTrue);
        await mount(
          tester,
          portrait,
          localWorkspace: local,
          accessibleNavigation: true,
        );
        await idle();
        expect(visible(), isTrue);
        await mount(tester, portrait, localWorkspace: local, animations: true);
        await idle();
        expect(visible(), isFalse);
        await tester.drag(find.byType(PageView), const Offset(330, 0));
        await tester.pump(const Duration(milliseconds: 400));
        expect(visible(), isTrue);
        await idle();
        expect(visible(), isTrue);
        expect(find.byTooltip('暂停').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  for (final size in [const Size(390, 844), const Size(844, 390)]) {
    testWidgets(
      'local quality badge refreshes on metadata hydration at $size',
      (tester) async {
        addTearDown(tester.view.reset);
        final player = PlayerService.instance;
        final previous = player.currentTrack.value;
        addTearDown(() => player.currentTrack.value = previous);
        Track local(Object? quality) => Track(
          providerId: Track.localProviderId,
          id: 'quality-refresh',
          title: 'Local quality refresh',
          raw: {'assetId': 'quality-refresh', 'localQuality': quality},
        );
        player.currentTrack.value = local(null);
        await mount(tester, size, localWorkspace: true);
        final state = tester.state(find.byType(PlayerPage));
        expect(find.text('--'), findsOneWidget);
        for (final quality in [
          'LQ',
          'MQ',
          'HQ',
          'SQ',
          'HR',
          'standard',
          null,
        ]) {
          // Same identity, new metadata: retain the mounted player's state.
          player.currentTrack.value = local(quality);
          await tester.pump();
          expect(tester.state(find.byType(PlayerPage)), same(state));
          expect(
            find.text(
              quality == null || quality == 'standard' ? '--' : quality,
            ),
            findsOneWidget,
          );
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  for (final size in [const Size(390, 844), const Size(844, 390)]) {
    testWidgets(
      'online badge retains last played quality before playback at $size',
      (tester) async {
        addTearDown(tester.view.reset);
        final player = PlayerService.instance;
        final previousTrack = player.currentTrack.value;
        final previousActive = player.activeQualityNotifier.value;
        final previousRemembered = player.lastPlayedQualityNotifier.value;
        final previousPreferred = player.preferredQualityNotifier.value;
        addTearDown(() {
          player.currentTrack.value = previousTrack;
          player.activeQualityNotifier.value = previousActive;
          player.lastPlayedQualityNotifier.value = previousRemembered;
          player.preferredQualityNotifier.value = previousPreferred;
        });
        player.currentTrack.value = track;
        player.activeQualityNotifier.value = null;
        player.lastPlayedQualityNotifier.value = 'flac';
        player.preferredQualityNotifier.value = 'master';
        await mount(tester, size);
        expect(find.text('SQ'), findsOneWidget);
        expect(find.text('MS'), findsNothing);
        // A preferences change cannot rewrite the last successfully heard tier.
        player.preferredQualityNotifier.value = '320k';
        await tester.pump();
        expect(find.text('SQ'), findsOneWidget);
        // Once a new source is loaded, its actual tier takes precedence.
        player.activeQualityNotifier.value = '128k';
        await tester.pump();
        expect(find.text('LQ'), findsOneWidget);
        player.activeQualityNotifier.value = null;
        await tester.pump();
        expect(find.text('SQ'), findsOneWidget);
        // Old snapshots without a remembered tier retain the preference fallback.
        player.lastPlayedQualityNotifier.value = null;
        await tester.pump();
        expect(find.text('HQ'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
