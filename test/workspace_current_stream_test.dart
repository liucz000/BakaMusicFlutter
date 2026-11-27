import 'support/v2_fixture.dart';

import 'package:baka_music/features/queue/player_queue_page.dart';
import 'package:baka_music/features/queue/player_queue_presenter.dart';

import 'dart:async';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/workspace_playback_binding.dart';
import 'package:baka_music/services/workspace_plugin_binding.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/workspace_runtime.dart';
import 'package:baka_music/services/workspace_startup.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:baka_music/l10n/strings.dart' show tr;
import 'package:flutter_miuix/miuix.dart';
import 'package:baka_music/widgets/mini_player_bar.dart';
import 'package:baka_music/widgets/workspace_mode_control.dart';
import 'package:baka_music/features/local_music/local_workspace_mini_player.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _RealHttp extends HttpOverrides {}

class _Audio extends AudioPlayer {
  final states = StreamController<ProcessingState>.broadcast(sync: true);
  final errors = StreamController<PlayerException>.broadcast(sync: true);
  final installed = <String>[];
  bool audible = false;
  int plays = 0;
  int pauses = 0;
  int stops = 0;
  @override
  Stream<ProcessingState> get processingStateStream => states.stream;
  @override
  Stream<PlayerException> get errorStream => errors.stream;
  @override
  bool get playing => audible;
  @override
  ProcessingState get processingState =>
      installed.isEmpty ? ProcessingState.idle : ProcessingState.ready;
  @override
  Duration get position => const Duration(seconds: 42);
  @override
  Future<void> pause() async {
    pauses++;
    audible = false;
  }

  @override
  Future<void> stop() async {
    stops++;
    audible = false;
  }

  @override
  Future<void> play() async {
    plays++;
    audible = true;
  }

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    installed.add((source as UriAudioSource).uri.toString());
    return const Duration(minutes: 3);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'current stream continues its installed source and revokes on every terminal path',
    (tester) async {
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('com.ryanheise.audio_session'),
              (_) async => null,
            );
        sqfliteFfiInit();
        databaseFactory = databaseFactoryFfi;
        final directory = await Directory.systemTemp.createTemp(
          'baka-current-stream-',
        );
        await databaseFactory.setDatabasesPath(directory.path);
        await LibraryService.open();
        final db = await LibraryDb.open();
        final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        var originCalls = 0;
        final requests = origin.listen((request) async {
          originCalls++;
          request.response.headers.contentType = ContentType('audio', 'wav');
          request.response.write('pcm');
          await request.response.close();
        });
        final bridge = await RustBridge.ensureCore();
        final policy = WorkspaceService.native(bridge);
        await policy.restore();
        final plugins = WorkspacePluginBinding(policy: policy, bridge: bridge);
        var starts = 0;
        var stops = 0;
        var failStop = false;
        final stopping = Completer<void>();
        Completer<void>? stopBarrier = Completer<void>();
        final runtime = WorkspaceRuntime(
          policy: policy,
          onlineSteps: [
            WorkspaceStartupStep(
              WorkspaceNetworkCapability.download,
              (policy, permit) async {
                expect(policy.snapshot!.networkAllowed, true);
                starts++;
              },
              stop: () async {
                expect(policy.snapshot!.networkAllowed, false);
                stops++;
                if (!stopping.isCompleted) stopping.complete();
                await stopBarrier?.future;
                if (failStop) throw StateError('producer_stop_failed');
              },
            ),
          ],
        );
        await runtime.unlock(confirmed: true);
        await runtime.switchMode(WorkspaceMode.online);
        final binding = WorkspacePlaybackBinding(
          policy: policy,
          bridge: bridge,
        );
        await bridge.importPlugin(
          'current-stream.js',
          v2Fixture(
            id: 'fixture.currentstream',
            capabilities: ['media.resolve', 'auth.status'],
            metadata: {
              'supportedQualities': ['128k'],
            },
            prelude: 'let count=0;',
            handlers:
                """media:{resolve:async({entity:t})=>{count++;return {url:'http://127.0.0.1:${origin.port}/'+t.id+'.wav'}}},auth:{status:async()=>count}""",
          ),
        );
        final audio = _Audio();
        final handler = BakaAudioHandler(audioPlayer: audio);
        PlayerService.init(handler, bridge, workspace: policy);
        final player = PlayerService.instance;
        await player.restoreFromPrefs();
        final http = HttpOverrides.runWithHttpOverrides(
          () => HttpClient()..findProxy = (_) => 'DIRECT',
          _RealHttp(),
        );
        addTearDown(() async {
          failStop = false;
          await tester.pumpWidget(const SizedBox.shrink());
          await player.clearQueue();
          if (stopBarrier?.isCompleted == false) stopBarrier!.complete();
          await runtime.close();
          runtime.dispose();
          binding.dispose();
          plugins.dispose();
          policy.dispose();
          await audio.states.close();
          await audio.errors.close();
          await audio.dispose();
          http.close(force: true);
          await requests.cancel();
          await origin.close(force: true);
          await db.database.close();
          await directory.delete(recursive: true);
        });
        final tracks = [
          Track(providerId: 'fixture.currentstream', id: 1, title: 'One'),
          Track(providerId: 'fixture.currentstream', id: 2, title: 'Two'),
        ];
        Future<void> until(bool Function() check) async {
          await (() async {
            while (!check()) {
              await Future<void>.delayed(const Duration(milliseconds: 1));
            }
          })().timeout(const Duration(seconds: 3));
        }

        Future<int> fetch(String url) async {
          final response = await (await http.getUrl(Uri.parse(url))).close();
          await response.drain<void>();
          return response.statusCode;
        }

        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              home: Scaffold(
                body: Column(
                  children: [
                    WorkspaceModeControl(runtime: runtime, player: player),
                    const LocalWorkspaceMiniPlayer(),
                  ],
                ),
              ),
            ),
          ),
        );
        expect(find.byType(MiniPlayerBar), findsNothing);
        await player.playQueue(tracks);
        await tester.pump();
        expect(find.byType(MiniPlayerBar), findsNothing);
        final first = audio.installed.last;
        final installs = audio.installed.length;
        final pauses = audio.pauses;
        final count = await bridge.callEntry(
          'fixture.currentstream',
          'auth.status',
          [{}],
        );
        await expectLater(
          runtime.continueCurrent('invalid-session'),
          throwsA(
            isA<RustBridgeException>().having(
              (e) => e.message,
              'message',
              'playback_installation_expired',
            ),
          ),
        );
        expect(runtime.mode, WorkspaceMode.online);
        expect(policy.snapshot!.networkAllowed, true);
        expect(audio.audible, true);
        expect(stops, 0);
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('workspace-mode-control')),
            matching: find.text(tr('本地音乐')),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(tr('只听完当前曲')), findsOneWidget);
        await tester.tap(find.text(tr('取消')));
        await tester.pumpAndSettle();
        expect(policy.snapshot!.networkAllowed, true);
        expect(audio.audible, true);
        expect(stops, 0);
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('workspace-mode-control')),
            matching: find.text(tr('本地音乐')),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(tr('只听完当前曲')));
        await tester.pump();
        await stopping.future.timeout(const Duration(seconds: 3));
        expect(runtime.busy, true);
        expect(runtime.mode, WorkspaceMode.online);
        expect(policy.snapshot!.networkAllowed, false);
        expect(audio.audible, true);
        expect(await fetch(first), 200);
        stopBarrier.complete();
        stopBarrier = null;
        await until(() => !runtime.busy && runtime.mode == WorkspaceMode.local);
        await tester.pumpAndSettle();
        expect(runtime.mode, WorkspaceMode.local);
        expect(runtime.busy, false);
        expect(starts, 1);
        expect(stops, 1);
        await tester.pump();
        expect(find.byType(MiniPlayerBar), findsOneWidget);
        expect(find.text(tr('在线音源 · 只听完当前曲')), findsOneWidget);
        expect(find.text('One'), findsOneWidget);
        for (final dark in [false, true]) {
          for (final size in [const Size(320, 600), const Size(844, 390)]) {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            await tester.pumpWidget(
              MiuixSystemTheme(
                child: MaterialApp(
                  theme: ThemeData(brightness: Brightness.light),
                  darkTheme: ThemeData(brightness: Brightness.dark),
                  themeMode: dark ? ThemeMode.dark : ThemeMode.light,
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: const TextScaler.linear(2)),
                    child: child!,
                  ),
                  home: Scaffold(body: const LocalWorkspaceMiniPlayer()),
                ),
              ),
            );
            await tester.pump();
            expect(find.byType(MiniPlayerBar), findsOneWidget);
            expect(find.text(tr('在线音源 · 只听完当前曲')), findsOneWidget);
            expect(tester.takeException(), isNull);
          }
        }
        tester.view.reset();
        expect(tester.takeException(), isNull);

        expect(policy.snapshot!.activeMode, WorkspaceMode.local);
        expect(policy.snapshot!.networkAllowed, false);
        expect(policy.snapshot!.currentStream?.trackId, 1);
        expect(player.continuingCurrentInLocal, true);
        expect(audio.audible, true);
        expect(audio.pauses, pauses);
        expect(audio.installed, hasLength(installs));
        await player.continueCurrentInLocalWorkspace();
        await policy.setStartupMode(WorkspaceStartupMode.rememberLast);
        expect(audio.pauses, pauses);
        expect(audio.installed, hasLength(installs));
        expect(
          (await SharedPreferences.getInstance()).getString(
            WorkspaceService.preferenceKey,
          ),
          isNot(contains('currentStream')),
        );
        expect(await fetch(first), 200);
        final session = int.parse(
          policy.snapshot!.currentStream!.playbackSession,
        );
        expect(
          await bridge.callEntry('', '__playbackProgress', [
            {
              'token': session,
              'positionMs': 50000,
              'durationMs': 60000,
              'playing': true,
              'preferred': '128k',
            },
          ]),
          isNull,
        );
        await bridge.playbackProgress(
          token: session,
          positionMs: 50000,
          durationMs: 60000,
          playing: true,
          preferred: '128k',
        );
        final queueClosed = openPlayerQueue(
          tester.element(find.byType(LocalWorkspaceMiniPlayer)),
          localWorkspace: true,
        );
        await tester.pumpAndSettle();
        Finder queueRow(String title) => find.ancestor(
          of: find.descendant(
            of: find.byType(PlayerQueuePage),
            matching: find.text(title),
          ),
          matching: find.byType(InkWell),
        );
        expect(player.queueNotifier.value.currentIndex, 0);
        expect(player.continuingCurrentInLocal, true);
        expect(tester.widget<InkWell>(queueRow('One')).onTap, isNotNull);
        expect(tester.widget<InkWell>(queueRow('Two')).onTap, isNull);
        await tester.tap(queueRow('One'));
        await tester.pump();
        await until(() => !audio.audible);
        await (() async {
          while (tester.widget<InkWell>(queueRow('One')).onTap == null) {
            await tester.pump();
            await Future<void>.delayed(const Duration(milliseconds: 1));
          }
        })().timeout(const Duration(seconds: 3));
        await tester.tap(queueRow('One'));
        await tester.pump();
        await until(() => audio.audible);
        expect(audio.installed, hasLength(installs));
        expect(await fetch(first), 200);
        await tester.tap(find.byTooltip(tr('返回')));
        await tester.pumpAndSettle();
        await queueClosed;
        expect(find.byType(MiniPlayerBar), findsOneWidget);
        expect(find.text('在线音源 · 只听完当前曲'), findsOneWidget);
        final completed = Completer<void>();
        void changed() {
          if (policy.snapshot?.currentStream == null &&
              !completed.isCompleted) {
            completed.complete();
          }
        }

        policy.addListener(changed);
        audio.states.add(ProcessingState.completed);
        await completed.future.timeout(const Duration(seconds: 3));
        await until(() => !audio.audible);
        policy.removeListener(changed);
        expect(player.currentTrack.value?.id, 1);
        expect(player.continuingCurrentInLocal, false);
        await tester.pump();
        expect(find.byType(MiniPlayerBar), findsNothing);
        expect(find.text('在线音源 · 只听完当前曲'), findsNothing);
        expect(await fetch(first), 403);
        final callsAfter = originCalls;
        await handler.play();
        expect(audio.audible, false);
        expect(audio.installed, hasLength(installs));
        expect(originCalls, callsAfter);
        await runtime.switchMode(WorkspaceMode.online);
        // Re-entry creates a fresh lazy context; it cannot revive the old one.
        expect(count, 1);
        final profile =
            await bridge.callEntry('', '__startupProfile', []) as Map;
        final pluginId = bridge.pluginFor('fixture.currentstream')!.id;
        expect(profile['runtimeStates'][pluginId]['state'], 'pending');
        expect(
          await bridge.callEntry('fixture.currentstream', 'auth.status', [{}]),
          0,
        );
        // Repeat-one still stops after the explicitly leased current song.
        await player.playQueue(tracks);
        while (player.loopMode != BakaLoopMode.one) {
          await player.cycleLoopMode();
        }
        await player.continueCurrentInLocalWorkspace();
        audio.states.add(ProcessingState.completed);
        await until(
          () => policy.snapshot!.currentStream == null && !audio.audible,
        );
        expect(player.currentTrack.value?.id, 1);
        // Notification stop and a runtime error revoke the native chain.
        for (final failure in [false, true]) {
          await runtime.switchMode(WorkspaceMode.online);
          await player.playQueue(tracks);
          await player.continueCurrentInLocalWorkspace();
          final url = audio.installed.last;
          if (failure) {
            audio.errors.add(PlayerException(500, 'fixture failed', null));
            await until(
              () => policy.snapshot!.currentStream == null && !audio.audible,
            );
            expect(player.playbackError.value, contains('fixture failed'));
          } else {
            await handler.stop();
            expect(policy.snapshot!.currentStream, isNull);
          }
          expect(await fetch(url), 403);
          expect(player.continuingCurrentInLocal, false);
        }
        await runtime.switchMode(WorkspaceMode.online);
        await player.playQueue(tracks);
        await player.continueCurrentInLocalWorkspace();
        await policy.restoreLocalOnly();
        expect(audio.audible, false);
        expect(policy.snapshot!.currentStream, isNull);
        expect(policy.snapshot!.onlineUnlocked, false);
        // Producer cleanup failure closes the exception and preserves retry ownership.
        await runtime.unlock(confirmed: true);
        await runtime.switchMode(WorkspaceMode.online);
        await player.playQueue(tracks);
        failStop = true;
        await expectLater(
          runtime.continueCurrent(player.continuablePlaybackSession!),
          throwsA(isA<WorkspaceRuntimeFailure>()),
        );
        expect(policy.operational, false);
        expect(policy.snapshot!.currentStream, isNull);
        expect(audio.audible, false);
        expect(runtime.hasPendingCleanup, true);
        failStop = false;
        await runtime.retryCleanup();
        expect(runtime.hasPendingCleanup, false);
      });
    },
  );
}
