import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/local_music/local_listen_page.dart';
import 'package:baka_music/widgets/mini_player_bar.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_media_resolver.dart';
import 'package:baka_music/services/local_music_session.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Audio extends AudioPlayer {
  bool audible = false;
  bool ready = false;
  final installed = <Uri>[];
  Completer<void>? loadGate;
  @override
  bool get playing => audible;
  @override
  ProcessingState get processingState =>
      ready ? ProcessingState.ready : ProcessingState.idle;
  @override
  Future<void> pause() async => audible = false;
  @override
  Future<void> stop() async {
    audible = false;
    ready = false;
  }

  @override
  Future<void> play() async => audible = true;
  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    installed.add((source as UriAudioSource).uri);
    await loadGate?.future;
    ready = true;
    return const Duration(seconds: 1);
  }
}

Future<void> _wav(File file) async {
  final bytes = Uint8List(8044);
  final data = ByteData.sublistView(bytes);
  void text(int offset, String value) =>
      bytes.setRange(offset, offset + value.length, ascii.encode(value));
  text(0, 'RIFF');
  data.setUint32(4, bytes.length - 8, Endian.little);
  text(8, 'WAVEfmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little);
  data.setUint32(24, 8000, Endian.little);
  data.setUint32(28, 16000, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  text(36, 'data');
  data.setUint32(40, 8000, Endian.little);
  await file.writeAsBytes(bytes);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late LocalMusicSession session;
  late RustBridge bridge;
  late WorkspaceService policy;
  late LocalSource source;
  late Track track;
  late File original;
  late _Audio audio;
  late Future<LocalMusicSession> sessionFuture;
  var visits = 0;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    directory = await Directory.systemTemp.createTemp(
      'baka-continue-original-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    bridge = await RustBridge.ensureCore();
    final media = await Directory('${directory.path}/original').create();
    original = File('${media.path}/restored.wav');
    await _wav(original);
    await Directory('${directory.path}/index').create();
    session = await LocalMusicSession.open(
      bridge: bridge,
      directory: '${directory.path}/index',
    );
    sessionFuture = Future.value(session);
    source = await session.library.registerSource(
      label: 'Original directory',
      kind: LocalSourceKind.directory,
      grantRef: 'original-fixture',
    );
    source = await session.library.setSourceAvailability(
      source: source.id,
      generation: source.generation,
      availability: LocalSourceAvailability.available,
    );
    final root = await session.library.bindDirectoryImport(
      source: source.id,
      generation: source.generation,
      grantRef: source.grantRef!,
      directory: media.path,
    );
    final scan = await session.library.startDirectoryImport(
      source: source.id,
      directory: root,
    );
    var sequence = '0';
    while (true) {
      final step = await session.library.stepDirectoryImport(
        scan,
        sequence: sequence,
      );
      sequence = step.nextSequence;
      if (step.complete) break;
    }
    await session.library.releaseDirectoryImport(scan);
    source = await session.library.source(source.id);
    final entry = (await session.library.page(source.id)).single;
    track = LocalMediaResolver.track(entry, title: '重启后保留的歌曲');
    final saved = jsonEncode({
      'queue': [
        {'platform': track.platform, 'raw': track.toPluginJson()},
      ],
      'index': 0,
      'positionMs': 12000,
      'loopMode': 'off',
      'shuffle': false,
    });
    SharedPreferences.setMockInitialValues({
      'player.local.state.v1': saved,
      PlayerService.autoPlayOnStartupKey: true,
    });
    policy = WorkspaceService.native(bridge);
    await policy.restore();
    audio = _Audio();
    PlayerService.init(
      BakaAudioHandler(audioPlayer: audio),
      bridge,
      workspace: policy,
      workspaceQueues: true,
      localOnlyRestore: true,
    );
    PlayerService.instance.setLocalMediaResolver(session.resolver);
    await PlayerService.instance.restoreFromPrefs();
    source = await session.library.setSourceAvailability(
      source: source.id,
      generation: source.generation,
      availability: LocalSourceAvailability.offline,
    );
    await session.selectSource(source.id);
  });
  tearDownAll(() async {
    PlayerService.instance.setLocalMediaResolver(null);
    await session.close();
    session.dispose();
    policy.dispose();
    await (await LibraryDb.open()).database.close();
    await audio.dispose();
    await directory.delete(recursive: true);
  });
  Future<void> settleUntil(
    WidgetTester tester,
    bool Function() condition,
  ) async {
    final watch = Stopwatch()..start();
    while (!condition() && watch.elapsed < const Duration(seconds: 5)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(condition(), isTrue);
  }

  Future<void> runTask(
    WidgetTester tester,
    Future<void> Function() task,
  ) async {
    var complete = false;
    Object? failure;
    await tester.runAsync(() async {
      unawaited(
        task().then(
          (_) => complete = true,
          onError: (Object error) {
            failure = error;
            complete = true;
          },
        ),
      );
    });
    // UI reads share the serial native facade. Pump their fake-zone callbacks
    // while allowing the real isolate/file work to finish.
    await settleUntil(tester, () => complete);
    if (failure != null) throw failure!;
  }

  Widget page({Brightness brightness = Brightness.light, double scale = 1}) =>
      MiuixTheme(
        data: brightness == Brightness.dark
            ? MiuixThemeData.dark()
            : MiuixThemeData.light(),
        child: MaterialApp(
          theme: ThemeData(brightness: brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            bottomNavigationBar: const MiniPlayerBar(localWorkspace: true),
            body: LocalListenPage(
              session: sessionFuture,
              onOpenLibrary: () => visits++,
              onSearchLibrary: () {},
              onAddDirectory: () async {},
              onPlay: (session, track) =>
                  PlayerService.instance.playQueue([track]),
            ),
          ),
        ),
      );
  Finder playButton() => find.descendant(
    of: find.byType(MiniPlayerBar),
    matching: find.byIcon(Icons.play_arrow_rounded),
  );
  testWidgets(
    'shared playback bar retries unavailable original file without a duplicate home control',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      expect(audio.installed, isEmpty);
      expect(audio.audible, false);
      expect(PlayerService.instance.position, const Duration(seconds: 12));
      await tester.pumpWidget(page());
      expect(find.text('继续听'), findsNothing);
      expect(
        find.byKey(const ValueKey('local-home-playback-control')),
        findsNothing,
      );
      await tester.pump();
      await tester.runAsync(() => tester.tap(playButton()));
      await settleUntil(
        tester,
        () => PlayerService.instance.playbackError.value != null,
      );
      expect(audio.installed, isEmpty);
      expect(PlayerService.instance.queueNotifier.value.current!.id, track.id);
      expect(find.text('浏览曲库'), findsNothing);
      expect(visits, 0);
      for (final size in [const Size(320, 900), const Size(844, 390)]) {
        for (final brightness in Brightness.values) {
          tester.view.physicalSize = size;
          await tester.pumpWidget(page(brightness: brightness, scale: 2));
          await tester.pump();
          expect(find.byType(MiniPlayerBar), findsOneWidget);
          expect(
            find.byKey(const ValueKey('local-home-playback-control')),
            findsNothing,
          );
          expect(tester.takeException(), isNull);
        }
      }
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpWidget(page());
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(0);
      await tester.pump();
      await runTask(tester, () async {
        source = await session.library.setSourceAvailability(
          source: source.id,
          generation: source.generation,
          availability: LocalSourceAvailability.available,
        );
        await session.library.bindDirectoryImport(
          source: source.id,
          generation: source.generation,
          grantRef: source.grantRef!,
          directory: original.parent.path,
        );
        await session.selectSource(source.id);
        await tester.tap(playButton());
      });
      await settleUntil(
        tester,
        () => audio.installed.isNotEmpty && audio.audible,
      );
      await runTask(tester, () async {
        expect(
          await FileSystemEntity.identical(
            File.fromUri(audio.installed.single).path,
            original.path,
          ),
          isTrue,
        );
      });
      expect(PlayerService.instance.playbackError.value, isNull);
      expect(
        PlayerService.instance.queueNotifier.value.tracks.single.id,
        track.id,
      );
      await runTask(tester, () async {
        await PlayerService.instance.handler.pause();
        final prefs = await SharedPreferences.getInstance();
        final saved = jsonDecode(prefs.getString('player.local.state.v1')!);
        expect(saved['queue'].single['raw']['assetId'], track.raw['assetId']);
      });
      await runTask(tester, () async {
        expect(await original.length(), 8044);
        expect(
          (await Directory('${directory.path}/index')
              .list(recursive: true)
              .where((file) => file.path.endsWith('.wav'))
              .toList()),
          isEmpty,
        );
      });
      await tester.pumpWidget(const SizedBox.shrink());
      await runTask(tester, () async {
        await session.library.source(source.id);
      });
      // Drain reads enqueued by lazy history/album artwork before the test's
      // fake async zone disappears; later tests use the same serial facade.
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      // End the facade tail in runAsync, so the next test is not chained to a
      // completed Future owned by this test's retired fake async zone.
      await runTask(tester, () async {
        await session.library.source(source.id);
      });
      await tester.pump();
    },
  );
  testWidgets(
    'shared playback loading can finish after leaving the home without a stale widget update',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await runTask(tester, PlayerService.instance.stop);
      await runTask(tester, () async {
        source = await session.library.setSourceAvailability(
          source: source.id,
          generation: source.generation,
          availability: LocalSourceAvailability.available,
        );
        await session.library.bindDirectoryImport(
          source: source.id,
          generation: source.generation,
          grantRef: source.grantRef!,
          directory: original.parent.path,
        );
        await session.selectSource(source.id);
      });
      audio.loadGate = Completer<void>();
      addTearDown(() {
        if (audio.loadGate?.isCompleted == false) audio.loadGate!.complete();
        audio.loadGate = null;
      });
      final before = audio.installed.length;
      await tester.pumpWidget(page());
      await tester.pump();
      await tester.runAsync(() => tester.tap(playButton()));
      await settleUntil(tester, () => audio.installed.length == before + 1);
      expect(
        find.byKey(const ValueKey('local-home-playback-control')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await runTask(tester, () async {
        audio.loadGate!.completeError(StateError('fixture load failure'));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(PlayerService.instance.queueNotifier.value.current!.id, track.id);
      audio.loadGate = null;
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      // End the facade tail in runAsync, so the next test is not chained to a
      // completed Future owned by this test's retired fake async zone.
      await runTask(tester, () async {
        await session.library.source(source.id);
      });
      await tester.pump();
    },
  );
}
