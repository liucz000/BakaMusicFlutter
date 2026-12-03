import 'package:baka_music/ui/shell/app_shell.dart';
import 'package:baka_music/widgets/mini_player_bar.dart';

import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:baka_music/features/queue/player_queue_page.dart';
import 'package:baka_music/widgets/alphabetic_rail.dart';
import 'package:baka_music/features/library/library_page.dart';
import 'package:baka_music/features/queue/queue_swipe_tile.dart';
import 'package:baka_music/features/queue/workspace_queue_selector.dart';
import 'package:baka_music/features/queue/queue_insertion_feedback.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/widgets/track_artwork.dart';

class _Audio extends AudioPlayer {
  bool audible = false;
  final sources = <String>[];
  Duration? initial;
  int stops = 0, plays = 0;
  @override
  bool get playing => audible;
  @override
  Duration get position => const Duration(seconds: 12);
  @override
  Future<void> play() async {
    plays++;
    audible = true;
  }

  @override
  Future<void> pause() async {
    audible = false;
  }

  @override
  Future<void> stop() async {
    stops++;
    audible = false;
  }

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    sources.add((source as UriAudioSource).uri.toString());
    initial = initialPosition;
    return const Duration(minutes: 3);
  }
}

class _Resolver extends QualityResolver {
  _Resolver(super.bridge);
  final tracks = <Track>[];
  bool failNext = false;
  @override
  Future<ResolvedMedia> resolveDetailed(
    Track track, {
    String? preferred,
    int? token,
    bool fresh = false,
    bool fallback = true,
    bool softwareFlac = false,
  }) async {
    tracks.add(track);
    if (failNext) {
      failNext = false;
      throw StateError('source_unavailable');
    }
    return ResolvedMedia(
      requestedTrack: track,
      resolvedTrack: track,
      source: MediaSource(
        url: track.isLocal
            ? File('rust/crates/baka-ffi/tests/tag_fixtures/tone.flac')
                  .absolute
                  .uri
                  .toString()
            : 'https://example.test/audio',
      ),
      quality: '128k',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late WorkspaceService policy;
  late PlayerService player;
  late _Audio audio;
  late _Resolver resolver;
  late LibraryDb db;
  late Directory directory;
  setUpAll(() async {
    const qaFont = String.fromEnvironment('queue.qaFont');
    const qaIcons = String.fromEnvironment('queue.qaIcons');
    // Optional host rendering proof only; ordinary regressions keep Ahem.
    for (final entry in {'QueueQA': qaFont, 'MaterialIcons': qaIcons}.entries) {
      if (entry.value.isEmpty) continue;
      await (FontLoader(entry.key)..addFont(
            File(entry.value).readAsBytes().then(ByteData.sublistView),
          ))
          .load();
    }
    WidgetController.hitTestWarningShouldBeFatal = true;
    activeLanguage = 'zh-Hans';
    SharedPreferences.setMockInitialValues({
      'player.local.state.v1': false,
      'player.state.v1': 55,
      PlayerService.autoPlayOnStartupKey: 'not a boolean',
      PlayerService.trackTapBehaviorKey: 1,
      'playback.preferredQuality': true,
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    directory = await Directory.systemTemp.createTemp('baka-draft-panel-');
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    db = await LibraryDb.open();
    final bridge = await RustBridge.ensure({});
    policy = WorkspaceService.native(bridge);
    await policy.restore();
    audio = _Audio();
    resolver = _Resolver(bridge);
    PlayerService.init(
      BakaAudioHandler(audioPlayer: audio),
      bridge,
      resolver: resolver,
      workspace: policy,
      workspaceQueues: true,
    );
    player = PlayerService.instance;
    await player.restoreFromPrefs();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.get('player.local.state.v1'), false);
    expect(prefs.get('player.state.v1'), 55);
    expect(player.queueNotifier.value.workspace, WorkspaceMode.local);
    expect(player.queueNotifier.value.tracks, isEmpty);
    expect(player.autoPlayOnStartupNotifier.value, false);
    expect(resolver.tracks, isEmpty);
  });
  tearDownAll(() async {
    await player.clearQueue(workspace: WorkspaceMode.local);
    await player.clearQueue(workspace: WorkspaceMode.online);
    await audio.dispose();
    await db.database.close();
    policy.dispose();
    await directory.delete(recursive: true);
  });
  Future<void> until(bool Function() check) => (() async {
    while (!check()) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  })().timeout(const Duration(seconds: 4));
  Future<void> populate() async {
    await player.clearQueue(workspace: WorkspaceMode.local);
    await player.clearQueue(workspace: WorkspaceMode.online);
    await player.playQueue([
      Track(
        providerId: Track.localProviderId,
        id: 'a',
        title: 'Local One',
        raw: {'assetId': 'asset-a'},
      ),
      Track(
        providerId: Track.localProviderId,
        id: 'b',
        title: 'Local Two',
        raw: {'assetId': 'asset-b'},
      ),
    ]);
    for (var i = 1; i <= 3; i++) {
      await player.insertNext(
        Track(
          providerId: 'test',
          id: i,
          title: 'Remote $i',
          artwork: i == 1 ? 'https://example.test/cover' : null,
        ),
      );
    }
  }

  Future<void> mount(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double scale = 1,
    Brightness brightness = Brightness.light,
    GlobalKey? capture,
    bool embedded = false,
  }) async {
    await tester.binding.setSurfaceSize(size);
    final defaults = defaultTextStyles();
    final styles = const String.fromEnvironment('queue.qaFont').isEmpty
        ? defaults
        : defaults.copy(body2: defaults.body2.copyWith(fontFamily: 'QueueQA'));
    await tester.pumpWidget(
      MiuixTheme(
        data: brightness == Brightness.dark
            ? MiuixThemeData.dark(textStyles: styles)
            : MiuixThemeData.light(textStyles: styles),
        child: MaterialApp(
          theme: ThemeData(
            brightness: brightness,
            fontFamily: const String.fromEnvironment('queue.qaFont').isEmpty
                ? null
                : 'QueueQA',
          ),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: RepaintBoundary(
                key: capture,
                child: PlayerQueuePage(
                  localWorkspace: true,
                  embedded: embedded,
                  sidePanel: embedded,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> viewOnline(WidgetTester tester) async {
    expect(find.byType(AlphabeticRail), findsNothing);
    // Opening locates the playing row, which can scroll this header away.
    // Return to the selector as a listener would before inspecting a draft.
    final scroll = tester
        .widget<CustomScrollView>(
          find
              .descendant(
                of: find.byType(PlayerQueuePage),
                matching: find.byType(CustomScrollView),
              )
              .first,
        )
        .controller!;
    if (scroll.offset > 0) {
      await tester.drag(
        find.byKey(const PageStorageKey('queue-scroll')),
        Offset(0, scroll.offset + 100),
      );
      await tester.pumpAndSettle();
    }
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('workspace-queue-tabs')),
        matching: find.text(tr('在线队列')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AlphabeticRail), findsNothing);
  }

  void widgetCase(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (tester) async {
        addTearDown(() async {
          activeLanguage = 'zh-Hans';
          await tester.binding.setSurfaceSize(null);
        });
        await tester.runAsync(() => body(tester));
      });

  widgetCase(
    'locked panel hides online drafts and unlocked inspection edits without replacing audio',
    (tester) async {
      await mount(tester);
      expect(find.text(tr('播放队列为空')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await populate();
      await tester.pumpAndSettle();
      await mount(tester, size: const Size(420, 390), embedded: true);
      expect(find.byType(WorkspaceQueueSelector), findsNothing);
      expect(find.text(tr('当前播放队列')), findsNothing);
      expect(find.text('Local Two').hitTestable(), findsOneWidget);
      expect(
        find.byKey(const ValueKey('queue-playback-mode')).hitTestable(),
        findsOneWidget,
      );
      await mount(tester);
      expect(find.text(tr('在线队列')), findsNothing);
      expect(find.text('Remote 1'), findsNothing);
      await policy.unlock(confirmed: true);
      await tester.pumpAndSettle();
      final installs = audio.sources.length,
          stops = audio.stops,
          plays = audio.plays;
      await mount(tester, size: const Size(420, 390), embedded: true);
      expect(find.text(tr('当前播放队列')), findsNothing);
      expect(
        tester
            .widget<WorkspaceQueueSelector>(find.byType(WorkspaceQueueSelector))
            .compact,
        isTrue,
      );
      await viewOnline(tester);
      expect(find.byKey(const ValueKey('queue-playback-footer')), findsNothing);
      expect(
        find.byKey(const ValueKey('adopt-workspace-queue')),
        findsOneWidget,
      );
      expect(audio.sources.length, installs);
      // Restore the ordinary panel and its initial active view for the rest of
      // the existing draft-adoption journey.
      await tester.pumpWidget(const SizedBox());
      await mount(tester);
      await viewOnline(tester);
      expect(find.text(tr('已保留的队列')), findsOneWidget);
      expect(find.text('Remote 1'), findsOneWidget);
      expect(
        tester
            .widget<MiuixButton>(
              find.byKey(const ValueKey('adopt-workspace-queue')),
            )
            .onPressed,
        isNull,
      );
      expect(find.text(tr('切换至在线工作区后可播放此队列。')), findsOneWidget);
      expect(
        tester
            .widgetList<TrackArtwork>(find.byType(TrackArtwork))
            .every((w) => w.url == null),
        true,
      );
      expect(audio.sources.length, installs);
      expect(audio.plays, plays);
      expect(audio.audible, true);
      final row = find.ancestor(
        of: find.text('Remote 1'),
        matching: find.byType(QueueSwipeTile),
      );
      await tester.ensureVisible(row);
      await tester.drag(row, const Offset(-340, 0));
      await tester.pumpAndSettle();
      await until(
        () => player.workspaceDraft(WorkspaceMode.online).tracks.length == 2,
      );
      await tester.pumpAndSettle();
      expect(player.queueNotifier.value.current!.id, 'a');
      expect(audio.stops, stops);
      expect(audio.sources.length, installs);
      await tester.tap(find.byTooltip(tr('清空播放队列')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(tr('清空')));
      await tester.pumpAndSettle();
      await until(
        () => player.workspaceDraft(WorkspaceMode.online).tracks.isEmpty,
      );
      await tester.pumpAndSettle();
      expect(find.text(tr('播放队列为空')), findsOneWidget);
      expect(find.byType(WorkspaceQueueSelector), findsOneWidget);
      expect(player.queueNotifier.value.tracks.length, 2);
      expect(audio.stops, stops);
      expect(audio.audible, true);
    },
  );

  widgetCase(
    'adoption uses selected draft row and panel retains original components',
    (tester) async {
      await populate();
      await policy.switchMode(WorkspaceMode.online);
      await mount(tester);
      await viewOnline(tester);
      final installs = audio.sources.length;
      await tester.ensureVisible(find.text('Remote 3'));
      await tester.tap(find.text('Remote 3'));
      await tester.pumpAndSettle();
      await until(() => audio.sources.length > installs);
      await tester.pumpAndSettle();
      expect(player.queueNotifier.value.workspace, WorkspaceMode.online);
      expect(player.queueNotifier.value.current!.id, 3);
      expect(audio.initial, Duration.zero);
      expect(find.text(tr('当前播放队列')), findsOneWidget);
      expect(player.workspaceDraft(WorkspaceMode.local).tracks.length, 2);
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('workspace-queue-tabs')),
          matching: find.text(tr('本地队列')),
        ),
      );
      await tester.pumpAndSettle();
      final before = audio.sources.length;
      await (() async {
        while (tester
            .widget<WorkspaceQueueSelector>(find.byType(WorkspaceQueueSelector))
            .busy) {
          await tester.pump();
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
      })().timeout(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('adopt-workspace-queue')));
      await tester.pumpAndSettle();
      await until(() => audio.sources.length > before);
      await tester.pumpAndSettle();
      expect(player.queueNotifier.value.workspace, WorkspaceMode.local);
      expect(player.workspaceDraft(WorkspaceMode.online).current!.id, 3);
      final receipt = await player.insertNext(
        Track(providerId: 'test', id: 4, title: 'Remote 4'),
      );
      expect(receipt.intoDraft, true);
      expect(
        queueInsertionMessage(receipt, 'Remote 4'),
        tr('已加入在线队列草稿：{0}', ['Remote 4']),
      );
    },
  );

  widgetCase('failed source adoption keeps both drafts and allows retry', (
    tester,
  ) async {
    await populate();
    await player.playWorkspaceDraft(WorkspaceMode.online);
    await mount(tester);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('workspace-queue-tabs')),
        matching: find.text(tr('本地队列')),
      ),
    );
    await tester.pumpAndSettle();
    resolver.failNext = true;
    await tester.tap(find.byKey(const ValueKey('adopt-workspace-queue')));
    await (() async {
      while (!tester
          .widget<WorkspaceQueueSelector>(find.byType(WorkspaceQueueSelector))
          .failed) {
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
    })().timeout(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text(tr('队列操作失败，请重试')), findsOneWidget);
    expect(player.workspaceDraft(WorkspaceMode.online).tracks.length, 3);
    expect(player.workspaceDraft(WorkspaceMode.local).tracks.length, 2);
    final installs = audio.sources.length;
    await tester.tap(find.text('Local One'));
    await until(() => audio.sources.length > installs);
    await tester.pumpAndSettle();
    expect(player.queueNotifier.value.current!.id, 'a');
    expect(player.playbackError.value, isNull);
    expect(find.text(tr('队列操作失败，请重试')), findsNothing);
  });

  widgetCase(
    'draft selector fits narrow large text and renders actual light and dark panel',
    (tester) async {
      await policy.switchMode(WorkspaceMode.local);
      await populate();
      for (final config in [
        (const Size(320, 568), 2.0, Brightness.light),
        (const Size(640, 320), 2.0, Brightness.dark),
      ]) {
        await mount(
          tester,
          size: config.$1,
          scale: config.$2,
          brightness: config.$3,
        );
        await viewOnline(tester);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      }
      for (final language in ['en', 'zh-Hant']) {
        activeLanguage = language;
        await mount(tester, size: const Size(320, 568), scale: 2);
        await viewOnline(tester);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      }
      activeLanguage = 'zh-Hans';
      for (final brightness in [Brightness.light, Brightness.dark]) {
        final capture = GlobalKey();
        await mount(tester, brightness: brightness, capture: capture);
        await viewOnline(tester);
        final image =
            await (capture.currentContext!.findRenderObject()
                    as RenderRepaintBoundary)
                .toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        await File(
          'artifacts/local-ui-redesign/slice131-queue-${brightness.name}${const String.fromEnvironment('queue.qaFont').isEmpty ? '-test-font' : ''}.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      }
    },
  );

  widgetCase(
    'library has no duplicate queue entry and preserves inactive drafts without autoplay',
    (tester) async {
      await player.clearQueue(workspace: WorkspaceMode.local);
      await player.clearQueue(workspace: WorkspaceMode.online);
      await player.stop();
      await policy.restoreLocalOnly();
      // Native restoration is once per process. Seed an inactive online draft
      // through its production edit path; cold-start migration is device proof.
      await policy.unlock(confirmed: true);
      for (final track in [
        Track(providerId: 'test', id: 'legacy-a', title: 'Saved one'),
        Track(providerId: 'test', id: 'legacy-b', title: 'Saved two'),
      ]) {
        await player.insertNext(track);
      }
      await policy.restoreLocalOnly();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(PlayerService.autoPlayOnStartupKey, true);
      final saved = prefs.getString('player.state.v1');
      expect(player.currentTrack.value, isNull);
      final installs = audio.sources.length,
          plays = audio.plays,
          stops = audio.stops,
          resolutions = resolver.tracks.length;
      Future<void> settleLibrary() async {
        // Library SQLite futures run in real time. Yield between frames so
        // loading animations do not starve pending database responses.
        for (var i = 0; i < 200; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump(const Duration(milliseconds: 16));
          if (!tester.binding.hasScheduledFrame) break;
        }
        await tester.pumpAndSettle();
      }

      final tabs = ValueNotifier(2);
      try {
        for (final config in [
          (const Size(320, 700), Brightness.light, 2.0),
          (const Size(844, 390), Brightness.dark, 2.0),
        ]) {
          await tester.binding.setSurfaceSize(config.$1);
          await tester.pumpWidget(
            MiuixTheme(
              data: config.$2 == Brightness.dark
                  ? MiuixThemeData.dark()
                  : MiuixThemeData.light(),
              child: MaterialApp(
                theme: ThemeData(brightness: config.$2),
                home: Builder(
                  builder: (context) => MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: TextScaler.linear(config.$3)),
                    child: LibraryPage(
                      padding: EdgeInsets.zero,
                      tabNotifier: tabs,
                      snackbarHost: MiuixSnackbarHostState(),
                    ),
                  ),
                ),
              ),
            ),
          );
          await (await LibraryDb.open()).database.rawQuery('SELECT 1');
          await settleLibrary();
          expect(
            find.byKey(const ValueKey('library-playback-queue')),
            findsNothing,
          );
          expect(find.byType(PlayerQueuePage), findsNothing);
          expect(
            player.workspaceDraft(WorkspaceMode.online).tracks.map((t) => t.id),
            ['legacy-a', 'legacy-b'],
          );
          expect(player.currentTrack.value, isNull);
          expect(audio.sources.length, installs);
          expect(audio.plays, plays);
          expect(audio.stops, stops);
          expect(resolver.tracks.length, resolutions);
          expect(prefs.getString('player.state.v1'), saved);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          await settleLibrary();
          await policy.unlock(confirmed: true);
          await policy.switchMode(WorkspaceMode.online);
        }
      } finally {
        await tester.pumpWidget(const SizedBox());
        await settleLibrary();
        tabs.dispose();
      }
    },
  );
  widgetCase(
    'saved online queue is reachable through the shared dock without autoplay',
    (tester) async {
      await player.clearQueue(workspace: WorkspaceMode.local);
      await player.clearQueue(workspace: WorkspaceMode.online);
      await player.stop();
      await policy.unlock(confirmed: true);
      await player.insertNext(
        Track(providerId: 'test', id: 'saved-dock', title: 'Saved draft'),
      );
      await policy.switchMode(WorkspaceMode.online);
      final plays = audio.plays, installs = audio.sources.length;
      expect(player.currentTrack.value, isNull);
      await tester.pumpWidget(
        MiuixSystemTheme(child: MaterialApp(home: const AppShell())),
      );
      for (var i = 0; i < 30; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.byType(MiniPlayerBar), findsOneWidget);
      await tester.tap(find.byTooltip('播放队列'));
      await tester.pumpAndSettle();
      expect(find.text('Saved draft'), findsOneWidget);
      expect(audio.plays, plays);
      expect(audio.sources.length, installs);
      expect(player.currentTrack.value, isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );
}
