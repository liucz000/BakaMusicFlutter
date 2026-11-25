import 'dart:convert';
import 'dart:io';
import 'dart:ui' show DisplayFeature, DisplayFeatureType, DisplayFeatureState;
import 'dart:ui' as ui;

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/features/queue/player_queue_page.dart';
import 'package:baka_music/features/local_music/local_startup_home.dart';
import 'package:baka_music/features/local_music/android_local_music_page.dart';
import 'package:baka_music/features/queue/player_queue_presenter.dart';
import 'package:baka_music/features/queue/queue_swipe_tile.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/player/player_page.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_music_session.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/ui/adaptive/adaptive_display_region.dart';
import 'package:baka_music/ui/adaptive/adaptive_sheet.dart';
import 'package:baka_music/ui/shell/app_shell.dart';
import 'package:baka_music/widgets/mini_player_bar.dart';
import 'package:baka_music/widgets/track_artwork.dart';
import 'package:baka_music/widgets/saved_track_artwork.dart';
import 'package:baka_music/widgets/alphabetic_rail.dart';
import 'package:baka_music/widgets/current_track_locator.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scroll_to_index/scroll_to_index.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;

class _CoverLibrary extends Fake implements LocalLibraryService {
  _CoverLibrary(this.cover);
  final String cover;
  final reads = <String>[];
  @override
  Future<LocalAsset> asset(String id) async => LocalAsset.fromJson({
    'id': id,
    'trackId': id == '2' ? 'wrong-track' : 'track-$id',
    'sourceId': 'originals',
    'available': id != '3',
    'metadataRevision': 1,
    'observed': {'locator': '$id.flac', 'size': 42, 'modifiedMs': 1},
  });
  @override
  Future<String?> resolveArtwork(String id) async {
    reads.add(id);
    return cover;
  }
}

DisplayFeature hinge(Rect rect) => DisplayFeature(
  bounds: rect,
  type: DisplayFeatureType.hinge,
  state: DisplayFeatureState.unknown,
);

void queueWidgetTest(String description, WidgetTesterCallback body) {
  testWidgets(description, (tester) async {
    // Keep the singleton's serialized persistence futures on the real I/O
    // scheduler across fixtures; tester.pump still drives animation frames.
    await tester.runAsync(() => body(tester));
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ControlledAudioPlayer audio;
  late LibraryDb db;
  late Directory directory;
  setUpAll(() async {
    const font = String.fromEnvironment('queue.qaFont');
    const icons = String.fromEnvironment('queue.qaIcons');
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
    WidgetController.hitTestWarningShouldBeFatal = true;
    activeLanguage = 'zh-Hans';
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    directory = await Directory.systemTemp.createTemp('baka-side-queue-');
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    db = await LibraryDb.open();
    final bridge = await RustBridge.ensure({});
    audio = ControlledAudioPlayer();
    audio.loaded.complete(const Duration(minutes: 3));
    PlayerService.init(BakaAudioHandler(audioPlayer: audio), bridge);
  });
  tearDownAll(() async {
    await audio.dispose();
    await db.database.close();
    await databaseFactory.deleteDatabase(db.database.path);
    await directory.delete();
  });
  tearDown(() => activeLanguage = 'zh-Hans');

  Future<void> queue(WidgetTester tester, int count, {int index = 0}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'player.state.v1',
      jsonEncode({
        'index': index,
        'queue': List.generate(
          count,
          (i) => {
            'platform': 'fixture',
            'raw': {
              'id': i,
              'title': 'Queue $i',
              'artist': 'Fixture artist',
              'artwork': const String.fromEnvironment('queue.qaArtwork'),
            },
          },
        ),
      }),
    );
    await PlayerService.instance.restoreFromPrefs();
  }

  Future<void> waitForQueueStop(WidgetTester tester, int previousStops) async {
    final player = PlayerService.instance;
    // Native queue publication precedes async stop/persistence. Wait for both
    // before checking the empty state and moving on to the next fixture.
    for (var i = 0; i < 80 && player.currentTrack.value != null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tester.pump();
    }
    expect(player.currentTrack.value, isNull);
    expect(audio.stops, greaterThan(previousStops));
  }

  Future<void> mount(
    WidgetTester tester,
    Size size, {
    double scale = 1,
    double keyboard = 0,
    bool reduced = false,
    EdgeInsets safe = EdgeInsets.zero,
    TextDirection direction = TextDirection.ltr,
    List<DisplayFeature> features = const [],
    FocusNode? origin,
    bool nested = false,
    bool shell = false,
    bool localWorkspace = false,
    bool playerPage = false,
    Brightness brightness = Brightness.light,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MiuixTheme(
        data: MiuixThemeData.of(brightness),
        child: MaterialApp(
          theme: ThemeData(brightness: brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQueryData(
              size: size,
              padding: safe.copyWith(bottom: keyboard > 0 ? 0 : safe.bottom),
              viewPadding: safe,
              viewInsets: EdgeInsets.only(bottom: keyboard),
              textScaler: TextScaler.linear(scale),
              displayFeatures: features,
              disableAnimations: reduced,
            ),
            child: RepaintBoundary(
              key: const ValueKey('queue-qa'),
              child: Directionality(textDirection: direction, child: child!),
            ),
          ),
          home: shell
              ? const AppShell()
              : playerPage
              ? const PlayerPage()
              : _Opener(
                  focus: origin,
                  nested: nested,
                  localWorkspace: localWorkspace,
                ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.text('Open queue'));
    await tester.pumpAndSettle();
  }

  queueWidgetTest(
    'local queue resolves visible original covers lazily and retains them on rebuild',
    (tester) async {
      final cover = File('${directory.path}/queue-cover.png');
      await cover.writeAsBytes(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg==',
        ),
      );
      final library = _CoverLibrary(cover.uri.toString());
      LibraryService.bindLocalLibrary(library);
      addTearDown(() async {
        LibraryService.bindLocalLibrary(null);
        await cover.delete();
      });
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'player.state.v1',
        jsonEncode({
          'index': 0,
          'queue': List.generate(
            120,
            (i) => {
              'platform': '__local_library__',
              'raw': {
                'id': 'track-$i',
                'assetId': '$i',
                'title': 'Original $i',
              },
            },
          ),
        }),
      );
      await PlayerService.instance.restoreFromPrefs();
      await mount(tester, const Size(390, 844), localWorkspace: true);
      await open(tester);
      for (var i = 0; i < 50 && library.reads.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      final covers = find.descendant(
        of: find.byType(PlayerQueuePage),
        matching: find.byType(SavedTrackArtwork),
      );
      expect(covers, findsWidgets);
      final current = covers.evaluate().first;
      final artwork = find.descendant(
        of: find.byElementPredicate((element) => identical(element, current)),
        matching: find.byType(TrackArtwork),
      );
      expect(tester.widget<TrackArtwork>(artwork).url, cover.uri.toString());
      expect(library.reads, contains('0'));
      expect(library.reads, isNot(contains('2')));
      expect(library.reads, isNot(contains('3')));
      expect(library.reads.length, lessThan(20));
      final reads = List.of(library.reads);
      final snapshot = PlayerService.instance.queueNotifier.value;
      PlayerService.instance.queueNotifier.value = PlayerQueueSnapshot(
        tracks: snapshot.tracks,
        currentIndex: 1,
        workspace: snapshot.workspace,
      );
      await tester.pumpAndSettle();
      expect(covers.evaluate().first, same(current));
      expect(tester.widget<TrackArtwork>(artwork).url, cover.uri.toString());
      expect(library.reads, reads);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await mount(tester, const Size(390, 844), localWorkspace: true);
      await open(tester);
      await tester.pumpAndSettle();
      expect(library.reads.where((id) => id == '0'), hasLength(1));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  queueWidgetTest(
    'production local home shares its library session and opens local queue without autoplay',
    (tester) async {
      final storage = await Directory.systemTemp.createTemp('baka-home-queue-');
      final session = await LocalMusicSession.open(
        bridge: RustBridge.instance,
        directory: storage.path,
      );
      addTearDown(() async {
        await session.close();
        session.dispose();
        await storage.delete(recursive: true);
      });
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'player.state.v1',
        jsonEncode({
          'queue': [
            {
              'platform': '__local_library__',
              'raw': {
                'id': 'local-home',
                'assetId': 'home-asset',
                'title': 'Saved local song',
              },
            },
          ],
          'index': 0,
        }),
      );
      await PlayerService.instance.restoreFromPrefs();
      final plays = audio.plays;
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: LocalStartupHome(session: Future.value(session)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AndroidLocalMusicPage), findsNothing);
      expect(find.byKey(const ValueKey('local-record-shelf')), findsOneWidget);
      expect(find.text('Saved local song'), findsNWidgets(2));
      expect(audio.plays, plays);
      await tester.tap(find.byTooltip('播放队列'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<PlayerQueuePage>(find.byType(PlayerQueuePage))
            .localWorkspace,
        isTrue,
      );
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('local-record-shelf')), findsOneWidget);
      expect(audio.plays, plays);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  queueWidgetTest(
    'local queue excludes remote presentation and supports removal and clear',
    (tester) async {
      final player = PlayerService.instance;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'player.state.v1',
        jsonEncode({
          'index': 0,
          'queue': [
            for (var i = 0; i < 3; i++)
              {
                'platform': '__local_library__',
                'raw': {
                  'id': 'local-$i',
                  'assetId': 'asset-$i',
                  'title': 'Local $i',
                  'artwork': 'https://example.invalid/local-current.jpg',
                },
              },
          ],
        }),
      );
      var clients = 0;
      await HttpOverrides.runZoned(
        () async {
          await player.restoreFromPrefs();
          await Future<void>.delayed(Duration.zero);
        },
        createHttpClient: (_) {
          clients++;
          throw StateError('local artwork must not create an HTTP client');
        },
      );
      expect(clients, 0);
      for (final size in [const Size(390, 844), const Size(1000, 600)]) {
        await mount(tester, size, localWorkspace: true);
        await open(tester);
        expect(
          tester
              .widget<PlayerQueuePage>(find.byType(PlayerQueuePage))
              .localWorkspace,
          isTrue,
        );
        expect(find.byTooltip('歌曲选项'), findsNWidgets(3));
        expect(find.byTooltip('从列表移除'), findsNothing);
        expect(
          tester
              .widgetList<TrackArtwork>(find.byType(TrackArtwork))
              .every((art) => art.url == null),
          isTrue,
        );
        expect(find.byType(ReorderableDragStartListener), findsNWidgets(3));
        await tester.tap(find.byTooltip('随机播放'));
        await tester.pumpAndSettle();
        expect(player.shuffle, size.width < 500);
        await tester.tap(find.byTooltip(size.width < 500 ? '返回' : '关闭'));
        await tester.pumpAndSettle();
      }
      await open(tester);
      // Real local songs now expose the shared menu. Swipe removal remains
      // available without initializing the native library in this fixture.
      await tester.drag(
        find.ancestor(
          of: find.text('Local 2'),
          matching: find.byType(QueueSwipeTile),
        ),
        const Offset(-400, 0),
      );
      await tester.pumpAndSettle();
      expect(player.queueNotifier.value.tracks.map((t) => t.id), [
        'local-0',
        'local-1',
      ]);
      expect(player.currentTrack.value?.id, 'local-0');
      await tester.tap(find.byTooltip('清空播放队列'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(player.queueNotifier.value.tracks, hasLength(2));
      await tester.tap(find.byTooltip('清空播放队列'));
      await tester.pumpAndSettle();
      final stops = audio.stops;
      await tester.tap(find.text('清空'));
      await waitForQueueStop(tester, stops);
      await tester.pumpAndSettle();
      expect(find.text('播放队列为空'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  final scroll = find.byKey(const PageStorageKey('queue-scroll'));
  Future<void> screenshot(WidgetTester tester, String name) async {
    const directory = String.fromEnvironment('queue.qaDirectory');
    if (directory.isEmpty) return;
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('queue-qa')),
    );
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final file = File('$directory/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
  }

  for (final brightness in Brightness.values) {
    for (final (size, scale) in [
      (const Size(568, 320), 1.0),
      (const Size(844, 390), 1.0),
      (const Size(844, 390), 1.6),
    ]) {
      queueWidgetTest(
        'embedded queue footer, locator and song sheet follow their surfaces $brightness $size scale=$scale',
        (tester) async {
          addTearDown(tester.view.reset);
          await queue(tester, 30);
          final player = PlayerService.instance;
          await mount(
            tester,
            size,
            playerPage: true,
            brightness: brightness,
            scale: scale,
            safe: scale > 1
                ? const EdgeInsets.fromLTRB(44, 0, 44, 21)
                : EdgeInsets.zero,
          );
          final pager = find.byWidgetPredicate(
            (widget) =>
                widget is PageView && widget.scrollDirection == Axis.vertical,
          );
          final pane = tester.getRect(pager);
          await tester.dragFrom(
            Offset(pane.center.dx, pane.top + 28),
            const Offset(0, -220),
          );
          await tester.pumpAndSettle();
          expect(find.byType(PlayerQueuePage).hitTestable(), findsOneWidget);
          expect(find.text('当前播放队列'), findsNothing);
          expect(find.textContaining('长按右侧把手'), findsNothing);
          expect(find.text('1 / 30'), findsOneWidget);
          final footer = find.byKey(const ValueKey('queue-playback-footer'));
          final mode = find.byKey(const ValueKey('queue-playback-mode'));
          expect(mode.hitTestable(), findsOneWidget);
          expect(
            tester.getRect(scroll).bottom,
            lessThanOrEqualTo(tester.getRect(footer).top),
          );
          expect(tester.getRect(footer).bottom, lessThanOrEqualTo(pane.bottom));
          expect(tester.getRect(mode).height, greaterThanOrEqualTo(48));
          final currentRowTitle = find.descendant(
            of: find.byType(QueueSwipeTile).first,
            matching: find.text('Queue 0'),
          );
          expect(currentRowTitle.hitTestable(), findsOneWidget);
          final before = player.loopMode;
          await tester.tap(mode);
          await tester.pumpAndSettle();
          expect(player.loopMode, isNot(before));
          final shuffle = player.shuffle;
          await tester.tap(find.byTooltip('随机播放').hitTestable());
          await tester.pumpAndSettle();
          expect(player.shuffle, !shuffle);

          await tester.drag(scroll, const Offset(0, -200));
          await tester.pumpAndSettle();
          final locator = find.widgetWithIcon(
            IconButton,
            Icons.my_location_rounded,
          );
          expect(locator.hitTestable(), findsOneWidget);
          final style = tester.widget<IconButton>(locator).style!;
          final fill = style.backgroundColor!.resolve({})!;
          final ink = style.foregroundColor!.resolve({})!;
          expect(
            fill.a,
            inExclusiveRange(0, .3),
            reason: 'artwork remains visible through the locator',
          );
          expect(ink.computeLuminance(), greaterThan(.8));
          expect(style.elevation!.resolve({}), 0);
          expect(
            tester.getRect(locator).bottom,
            lessThan(tester.getRect(footer).top),
          );
          await screenshot(
            tester,
            'embedded-${brightness.name}-${size.width.toInt()}-$scale',
          );
          await tester.tap(locator);
          await tester.pumpAndSettle();
          expect(currentRowTitle.hitTestable(), findsOneWidget);

          final options = find.descendant(
            of: find.byType(QueueSwipeTile).first,
            matching: find.byTooltip('歌曲选项'),
          );
          await tester.tap(options);
          for (
            var i = 0;
            i < 80 && find.byType(AdaptiveSheetBody).evaluate().isEmpty;
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
            await tester.pump();
          }
          await tester.pumpAndSettle();
          final sheet = find.byType(AdaptiveSheetBody);
          expect(sheet, findsOneWidget);
          final context = tester.element(sheet);
          final appTheme = MiuixThemeData.of(brightness);
          expect(Theme.of(context).brightness, brightness);
          expect(MiuixTheme.of(context).brightness, brightness);
          final surface = tester.widget<Material>(
            find
                .ancestor(
                  of: sheet,
                  matching: find.byWidgetPredicate(
                    (widget) =>
                        widget is Material &&
                        widget.type != MaterialType.transparency,
                  ),
                )
                .first,
          );
          expect(surface.color, appTheme.colors.surface);
          final title = find.descendant(
            of: sheet,
            matching: find.text('Queue 0'),
          );
          final titleInk =
              tester.widget<Text>(title).style?.color ??
              DefaultTextStyle.of(tester.element(title)).style.color!;
          expect(
            titleInk.computeLuminance(),
            brightness == Brightness.light ? lessThan(.3) : greaterThan(.5),
            reason: 'the song header must use the sheet foreground, including under a dark player Theme',
          );
          await screenshot(
            tester,
            'song-sheet-${brightness.name}-${size.width.toInt()}-$scale',
          );
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(sheet, findsNothing);
          expect(mode.hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  AutoScrollController controller(WidgetTester tester) =>
      tester.widget<CustomScrollView>(scroll).controller!
          as AutoScrollController;

  for (final config in [
    (const Size(390, 844), Brightness.light),
    (const Size(844, 390), Brightness.dark),
  ]) {
    queueWidgetTest(
      'first visible queue frame locates a distant current row and later edits preserve browsing $config',
      (tester) async {
        addTearDown(tester.view.reset);
        await queue(tester, 120, index: 97);
        tester.view.physicalSize = config.$1;
        tester.view.devicePixelRatio = 1;
        await tester.pumpWidget(
          MiuixTheme(
            data: MiuixThemeData.of(config.$2),
            child: MaterialApp(
              theme: ThemeData(brightness: config.$2),
              home: const PlayerQueuePage(),
            ),
          ),
        );
        var revealed = false;
        for (var frame = 0; frame < 100; frame++) {
          final visibility = tester.widget<Visibility>(
            find.ancestor(of: scroll, matching: find.byType(Visibility)).first,
          );
          if (visibility.visible) {
            expect(
              find.text('Queue 97').hitTestable(),
              findsOneWidget,
              reason:
                  'the first painted list must already show the current row',
            );
            revealed = true;
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 2));
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(
          revealed,
          isTrue,
          reason: 'positioning must finish and reveal the queue',
        );
        await tester.pumpAndSettle();
        controller(tester).jumpTo(0);
        await tester.pumpAndSettle();
        await PlayerService.instance.reorder(97, 96);
        await tester.pumpAndSettle();
        expect(controller(tester).offset, 0);
        expect(find.text('Queue 0').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  queueWidgetTest(
    'closing while initial queue positioning is pending is safe',
    (tester) async {
      await queue(tester, 120, index: 97);
      await tester.pumpWidget(
        const MiuixSystemTheme(child: MaterialApp(home: PlayerQueuePage())),
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  (int, double) anchor(WidgetTester tester) {
    final top = tester.getTopLeft(scroll).dy;
    for (final entry in controller(tester).tagMap.entries) {
      final box = entry.value.context.findRenderObject()! as RenderBox;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (rect.top <= top && rect.bottom > top) {
        return (entry.key, (top - rect.top) / rect.height);
      }
    }
    throw StateError('No row at viewport start');
  }

  for (final entry in <Size, bool>{
    const Size(839, 800): false,
    const Size(840, 800): true,
    const Size(1280, 800): true,
    const Size(840, 279): false,
    const Size(390, 844): false,
    const Size(600, 1000): false,
    const Size(1200, 2000): false,
    const Size(1200, 1200): false,
    const Size(2000, 1200): true,
  }.entries) {
    test('queue panel breakpoint ${entry.key}', () {
      final layout = QueuePanelLayout(
        AdaptiveDisplayRegions(MediaQueryData(size: entry.key)),
        TextDirection.ltr,
      );
      expect(layout.sidePanel, entry.value);
      expect(layout.region.right, entry.key.width);
      if (layout.sidePanel) {
        expect(layout.region.width, inInclusiveRange(360, 420));
      } else {
        expect(layout.region.size, entry.key);
      }
    });
  }
  test('portrait queue stays full-width when the keyboard shortens it', () {
    final layout = QueuePanelLayout(
      AdaptiveDisplayRegions(
        const MediaQueryData(
          size: Size(1200, 2000),
          viewInsets: EdgeInsets.only(bottom: 1000),
        ),
      ),
      TextDirection.ltr,
    );
    expect(layout.sidePanel, isFalse);
    expect(layout.region.size, const Size(1200, 2000));
  });
  test(
    'panel owns trailing cutout, mirrors RTL and budgets real safe width',
    () {
      final display = AdaptiveDisplayRegions(
        const MediaQueryData(
          size: Size(1280, 800),
          viewPadding: EdgeInsets.fromLTRB(32, 24, 40, 20),
        ),
      );
      final ltr = QueuePanelLayout(display, TextDirection.ltr);
      final rtl = QueuePanelLayout(display, TextDirection.rtl);
      expect(ltr.region.width, 460);
      expect(rtl.region.width, 452);
      expect(display.mediaFor(ltr.region).viewPadding.left, 0);
      expect(display.mediaFor(rtl.region).viewPadding.right, 0);
      final phone = QueuePanelLayout(
        AdaptiveDisplayRegions(
          const MediaQueryData(
            size: Size(844, 390),
            viewPadding: EdgeInsets.symmetric(horizontal: 44),
          ),
        ),
        TextDirection.ltr,
      );
      expect(phone.sidePanel, isFalse);
    },
  );
  test(
    'book/tabletop queue and IME stay inside physical continuous regions',
    () {
      for (final entry in [
        (const Size(1440, 900), const Rect.fromLTWH(700, 0, 40, 900)),
        (const Size(900, 900), const Rect.fromLTWH(0, 430, 900, 40)),
      ]) {
        final display = AdaptiveDisplayRegions(
          MediaQueryData(size: entry.$1, displayFeatures: [hinge(entry.$2)]),
        );
        final layout = QueuePanelLayout(display, TextDirection.ltr);
        expect(layout.sidePanel, isTrue);
        expect(layout.region.overlaps(entry.$2), isFalse);
        expect(layout.region.bottom, entry.$1.height);
        final keyboard = QueuePanelLayout(
          AdaptiveDisplayRegions(
            display.media.copyWith(
              viewInsets: const EdgeInsets.only(bottom: 300),
            ),
          ),
          TextDirection.ltr,
        );
        expect(keyboard.region.overlaps(entry.$2), isFalse);
        if (entry.$1.width == 900) expect(keyboard.region.bottom, 430);
      }
    },
  );

  queueWidgetTest(
    'queue has no alphabetic rail or reserved gutter and preserves playback order',
    (tester) async {
      addTearDown(tester.view.reset);
      await queue(tester, 125);
      final player = PlayerService.instance;
      final before = player.queueNotifier.value;
      for (final size in [const Size(390, 844), const Size(1280, 800)]) {
        await mount(tester, size);
        await open(tester);
        await tester.pumpAndSettle();
        expect(find.byType(AlphabeticRail), findsNothing);
        expect(find.byTooltip('按名称 A–Z 排序'), findsNothing);
        expect(find.text('Q'), findsNothing);
        expect(
          tester.getRect(find.byKey(const PageStorageKey('queue-scroll'))),
          tester.getRect(find.byType(CurrentTrackLocator)),
        );
        expect(player.queueNotifier.value, same(before));
        expect(player.queueNotifier.value.tracks, orderedEquals(before.tracks));
        expect(player.queueNotifier.value.currentIndex, before.currentIndex);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
    },
  );

  queueWidgetTest(
    'one lazy queue retains state and reading anchor through all postures',
    (tester) async {
      addTearDown(tester.view.reset);
      await queue(tester, 3000);
      await mount(tester, const Size(1280, 800));
      await open(tester);
      final state = tester.state(find.byType(PlayerQueuePage));
      final savedController = controller(tester);
      expect(
        tester.getSize(find.byType(PlayerQueuePage)),
        const Size(420, 800),
      );
      expect(find.byType(QueueSwipeTile).evaluate().length, lessThan(30));
      await tester.drag(scroll, const Offset(0, -1400));
      await tester.pumpAndSettle();
      final before = anchor(tester);
      for (final entry in [
        (const Size(390, 844), <DisplayFeature>[], 2.0),
        (const Size(1200, 2000), <DisplayFeature>[], 1.0),
        (const Size(2000, 1200), <DisplayFeature>[], 1.0),
        (
          const Size(1440, 900),
          [hinge(const Rect.fromLTWH(700, 0, 40, 900))],
          2.0,
        ),
        (
          const Size(900, 900),
          [hinge(const Rect.fromLTWH(0, 430, 900, 40))],
          1.0,
        ),
        (const Size(1280, 800), <DisplayFeature>[], 1.0),
      ]) {
        await mount(tester, entry.$1, features: entry.$2, scale: entry.$3);
        expect(tester.state(find.byType(PlayerQueuePage)), same(state));
        expect(controller(tester), same(savedController));
        expect(anchor(tester).$1, before.$1);
        expect(anchor(tester).$2, closeTo(before.$2, .03));
        expect(PlayerService.instance.queueLength, 3000);
        for (final feature in entry.$2) {
          expect(
            tester
                .getRect(find.byType(PlayerQueuePage))
                .overlaps(feature.bounds),
            isFalse,
          );
        }
      }
      await tester.tap(find.byTooltip('定位当前播放歌曲'));
      await tester.pumpAndSettle();
      expect(find.text('Queue 0').hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(PlayerQueuePage), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  queueWidgetTest(
    'modal is rooted above nested content, traps focus and restores it on Esc/back/barrier',
    (tester) async {
      addTearDown(tester.view.reset);
      final origin = FocusNode();
      addTearDown(origin.dispose);
      await queue(tester, 8);
      await mount(tester, const Size(1280, 800), nested: true, origin: origin);
      expect(origin.hasFocus, isTrue);
      for (final dismissal in ['escape', 'back', 'barrier']) {
        await open(tester);
        expect(tester.getRect(find.byType(PlayerQueuePage)).right, 1280);
        expect(origin.hasFocus, isFalse);
        for (var i = 0; i < 12; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          expect(origin.hasFocus, isFalse);
        }
        if (dismissal == 'escape') {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        } else if (dismissal == 'back') {
          await tester.binding.handlePopRoute();
        } else {
          await tester.tapAt(const Offset(60, 60));
        }
        await tester.pumpAndSettle();
        expect(find.byType(PlayerQueuePage), findsNothing);
        expect(origin.hasFocus, isTrue);
        expect(PlayerService.instance.queueLength, 8);
      }
      expect(tester.takeException(), isNull);
    },
  );

  for (final language in ['en', 'zh-Hant']) {
    queueWidgetTest(
      'large text clear confirmation survives tabletop IME ($language)',
      (tester) async {
        addTearDown(tester.view.reset);
        activeLanguage = language;
        await queue(tester, 20);
        final features = [hinge(const Rect.fromLTWH(0, 430, 900, 40))];
        const safe = EdgeInsets.fromLTRB(24, 24, 32, 20);
        await mount(
          tester,
          const Size(900, 900),
          features: features,
          scale: 2,
          safe: safe,
        );
        await open(tester);
        final state = tester.state(find.byType(PlayerQueuePage));
        await tester.tap(find.byTooltip(tr('清空播放队列')));
        await tester.pumpAndSettle();
        await mount(
          tester,
          const Size(900, 900),
          features: features,
          scale: 2,
          keyboard: 300,
          safe: safe,
        );
        expect(tester.state(find.byType(PlayerQueuePage)), same(state));
        expect(tester.getRect(find.byType(PlayerQueuePage)).bottom, 430);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(PlayerQueuePage), findsOneWidget);
        expect(PlayerService.instance.queueLength, 20);
        await tester.tap(find.byTooltip(tr('清空播放队列')));
        await tester.pumpAndSettle();
        final clear = find.widgetWithText(MiuixButton, tr('清空'));
        await tester.ensureVisible(clear);
        expect(tester.getRect(clear).bottom, lessThanOrEqualTo(430));
        final stops = audio.stops;
        await tester.tap(clear);
        await tester.pumpAndSettle();
        expect(PlayerService.instance.queueLength, 0);
        await waitForQueueStop(tester, stops);
        expect(find.text(tr('播放队列为空')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final direction in TextDirection.values) {
    queueWidgetTest(
      'side queue keeps native drag, edge scroll, swipe and last removal ($direction)',
      (tester) async {
        addTearDown(tester.view.reset);
        await queue(tester, 20);
        await mount(tester, const Size(1280, 800), direction: direction);
        await open(tester);
        final player = PlayerService.instance;
        final offset = controller(tester);
        Finder row(String title) => find.ancestor(
          of: find.text(title),
          matching: find.byType(QueueSwipeTile),
        );
        offset.jumpTo(
          tester.getTopLeft(row('Queue 0')).dy - tester.getTopLeft(scroll).dy,
        );
        await tester.pumpAndSettle();
        final handle = find.descendant(
          of: row('Queue 0'),
          matching: find.byType(ReorderableDragStartListener),
        );
        expect(tester.getSize(handle).shortestSide, greaterThanOrEqualTo(48));
        final from = tester.getCenter(handle);
        final rowHeight = tester.getSize(row('Queue 0')).height;
        final gesture = await tester.startGesture(from);
        await tester.pump(const Duration(milliseconds: 600));
        for (var step = 1; step <= 8; step++) {
          await gesture.moveTo(from + Offset(0, (rowHeight + 24) * step / 8));
          await tester.pump(const Duration(milliseconds: 100));
        }
        await gesture.up();
        await tester.pumpAndSettle();
        expect(
          player.queueNotifier.value.tracks.take(3).map((track) => track.id),
          [1, 0, 2],
        );
        expect(player.currentTrack.value?.id, 0);
        await tester.drag(row('Queue 1'), const Offset(-300, 0));
        await tester.pumpAndSettle();
        expect(player.queueLength, 19);
        expect(
          player.queueNotifier.value.tracks.any((track) => track.id == 1),
          isFalse,
        );
        final edgeFrom = tester.getCenter(handle);
        final edge = await tester.startGesture(edgeFrom);
        await tester.pump(const Duration(milliseconds: 600));
        final before = offset.offset;
        await edge.moveTo(
          Offset(edgeFrom.dx, tester.getRect(scroll).bottom - 8),
        );
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(offset.offset, greaterThan(before));
        await edge.up();
        await tester.pumpAndSettle();
        expect(player.queueLength, 19);
        await queue(tester, 1);
        await tester.pumpAndSettle();
        final stops = audio.stops;
        await tester.drag(row('Queue 0'), const Offset(300, 0));
        await tester.pumpAndSettle();
        expect(player.queueLength, 0);
        await waitForQueueStop(tester, stops);
        final clear = tester.widget<MiuixIconButton>(
          find.descendant(
            of: find.byTooltip('清空播放队列'),
            matching: find.byType(MiuixIconButton),
          ),
        );
        expect(clear.onPressed, isNull);
        expect(find.byType(PlayerQueuePage), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  queueWidgetTest('reduced motion and RTL keep title away from 48 dp actions', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    await queue(tester, 4);
    await mount(
      tester,
      const Size(1280, 800),
      direction: TextDirection.rtl,
      reduced: true,
      scale: 2,
    );
    await tester.tap(find.text('Open queue'));
    await tester.pump();
    await tester.pump();
    final page = find.byType(PlayerQueuePage);
    expect(
      ModalRoute.of(tester.element(page))!.transitionDuration,
      Duration.zero,
    );
    expect(tester.getRect(page).left, 0);
    final close = find.byTooltip('关闭');
    final clear = find.byTooltip('清空播放队列');
    expect(
      tester.getRect(close).left,
      greaterThan(tester.getRect(clear).right),
    );
    expect(tester.getSize(close).shortestSide, greaterThanOrEqualTo(48));
    expect(tester.getSize(clear).shortestSide, greaterThanOrEqualTo(48));
    await tester.tap(clear);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(page, findsOneWidget);
    expect(PlayerService.instance.queueLength, 4);
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(tester.takeException(), isNull);
  });

  queueWidgetTest(
    'mini player opens queue route and landscape player embeds the shared queue',
    (tester) async {
      addTearDown(tester.view.reset);
      await queue(tester, 20);
      await mount(tester, const Size(1280, 800), shell: true);
      await tester.tap(find.byKey(const ValueKey('navigation-rail-2')));
      for (var i = 0; i < 15; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('播放队列'));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(PlayerQueuePage)).width, 420);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(MiniPlayerBar),
          matching: find.text('Queue 0'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final player = tester.state(find.byType(PlayerPage));
      await tester.tap(find.byTooltip('播放队列').hitTestable());
      for (var frame = 0; frame < 8; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        tester.widget<PlayerQueuePage>(find.byType(PlayerQueuePage)).embedded,
        isTrue,
      );
      final artwork = tester.getRect(
        find.byKey(const PageStorageKey('landscape-artwork-pages')),
      );
      final queueBounds = tester.getRect(find.byType(PlayerQueuePage));
      expect(queueBounds.width, artwork.width);
      expect(queueBounds.left, greaterThan(artwork.right));
      expect(find.text('向下滑动返回播放界面'), findsNothing);
      expect(find.byTooltip('关闭').hitTestable(), findsNothing);
      final snapshot = PlayerService.instance.queueNotifier.value;
      await tester.tap(find.byTooltip('清空播放队列').hitTestable());
      for (var frame = 0; frame < 8; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('清空').hitTestable(), findsOneWidget);
      await tester.binding.handlePopRoute();
      for (var frame = 0; frame < 8; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('清空').hitTestable(), findsNothing);
      expect(find.byType(PlayerQueuePage).hitTestable(), findsOneWidget);
      expect(PlayerService.instance.queueNotifier.value, same(snapshot));
      await tester.binding.handlePopRoute();
      for (var frame = 0; frame < 8; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.state(find.byType(PlayerPage)), same(player));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}

class _Opener extends StatelessWidget {
  const _Opener({
    this.focus,
    required this.nested,
    this.localWorkspace = false,
  });
  final FocusNode? focus;
  final bool nested;
  final bool localWorkspace;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: nested
        ? Row(
            children: [
              SizedBox(
                width: 320,
                child: Navigator(
                  onGenerateRoute: (_) => MaterialPageRoute<void>(
                    builder: (_) => _Opener(focus: focus, nested: false),
                  ),
                ),
              ),
              const Expanded(child: Text('Other pane')),
            ],
          )
        : Builder(
            builder: (context) => Center(
              child: OutlinedButton(
                autofocus: true,
                focusNode: focus,
                onPressed: () =>
                    openPlayerQueue(context, localWorkspace: localWorkspace),
                child: const Text('Open queue'),
              ),
            ),
          ),
  );
}
