import 'dart:async';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/lyric/lyric_browse_scroll_controller.dart';
import 'package:baka_music/lyric/lyric_clock.dart';
import 'package:baka_music/lyric/lyric_scroll_motion.dart';
import 'package:baka_music/player/player_page.dart';
import 'package:baka_music/player/now_playing_layout.dart';
import 'package:baka_music/player/player_seek_slider.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Audio extends AudioPlayer {
  final positions = StreamController<Duration>.broadcast(sync: true);
  final discontinuities = StreamController<PositionDiscontinuity>.broadcast(
    sync: true,
  );
  final playingChanges = StreamController<bool>.broadcast(sync: true);
  Duration currentPosition = const Duration(seconds: 10);
  bool audible = false;
  Completer<void>? seekGate;
  bool emitStaleSeekSample = false;
  bool emitSeekDiscontinuity = true;

  @override
  Duration get position => currentPosition;
  @override
  Stream<Duration> get positionStream => positions.stream;
  @override
  Stream<PositionDiscontinuity> get positionDiscontinuityStream =>
      discontinuities.stream;
  @override
  bool get playing => audible;
  @override
  Stream<bool> get playingStream => playingChanges.stream;
  @override
  ProcessingState get processingState => ProcessingState.ready;
  @override
  Duration? get duration => const Duration(minutes: 3);
  @override
  Stream<Duration?> get durationStream => Stream.value(duration);

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    currentPosition = initialPosition ?? Duration.zero;
    return duration;
  }

  @override
  Future<void> play() {
    audible = true;
    playingChanges.add(true);
    return Completer<void>().future;
  }

  @override
  Future<void> pause() async {
    audible = false;
    playingChanges.add(false);
  }

  @override
  Future<void> stop() => pause();

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    final previous = PlaybackEvent(updatePosition: currentPosition);
    currentPosition = position!;
    // just_audio reports a seek discontinuity before the native seek finishes.
    // Hold the routine position sample independently to exercise that window.
    if (emitSeekDiscontinuity) {
      discontinuities.add(
        PositionDiscontinuity(
          PositionDiscontinuityReason.seek,
          previous,
          PlaybackEvent(updatePosition: currentPosition),
        ),
      );
    }
    if (emitStaleSeekSample) positions.add(previous.updatePosition);
    await seekGate?.future;
  }

  @override
  Future<void> dispose() async {
    await super.dispose();
    await positions.close();
    await discontinuities.close();
    await playingChanges.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Audio audio;
  late Directory directory;
  final track = Track(providerId: 'test.lyric.sync', id: 1, title: 'Song');

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    directory = await Directory.systemTemp.createTemp('baka-lyric-sync-');
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final bridge = await RustBridge.ensure({});
    await bridge.importPlugin('lyric-sync.js', r'''
// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.lyric.sync',sourceId:'sync.v1',name:'Lyric sync fixture',author:'Fixture author',version:'1.0.0',capabilities:['media.resolve','lyrics.get']},handlers:{
media:{resolve:async()=>({url:'https://example.test/song.mp3'})},
lyrics:{get:async()=>({rawLrc:Array.from({length:90},(_,i)=>'['+String(Math.floor(i/60)).padStart(2,'0')+':'+String(i%60).padStart(2,'0')+'.00]Line '+i).join('\n')})}
}};
''');
    audio = _Audio();
    PlayerService.init(BakaAudioHandler(audioPlayer: audio), bridge);
  });

  tearDownAll(() async {
    await PlayerService.instance.clearQueue();
    await PlayerService.instance.handler.closeMediaArtwork();
    await audio.dispose();
    await (await LibraryDb.open()).database.close();
    await directory.delete(recursive: true);
  });

  final list = find.byWidgetPredicate(
    (widget) =>
        widget is ListView && widget.controller is LyricBrowseScrollController,
  );

  Future<void> mount(
    WidgetTester tester, {
    required bool playing,
    Size size = const Size(844, 390),
    bool animations = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final player = PlayerService.instance;
    await tester.runAsync(() async {
      await player.playQueue([track]);
      await player.setLyricOffset(track, 0);
      if (!playing) await player.handler.pause();
    });
    audio.currentPosition = const Duration(seconds: 10);
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(size: size, disableAnimations: !animations),
            child: const PlayerPage(),
          ),
        ),
      ),
    );
    if (size.width < size.height) {
      await tester.drag(find.byType(PageView), Offset(-size.width * .85, 0));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
    } else {
      tester
          .widget<NowPlayingLayout>(find.byType(NowPlayingLayout))
          .onPageChanged!(true);
    }
    await tester.pump();
    if (animations) {
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
    }
    for (var i = 0; i < 30 && list.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pump();
    expect(list, findsOneWidget);
    expect(
      tester
          .widgetList<LyricLineTile>(find.byType(LyricLineTile))
          .where((tile) => tile.isActive)
          .single
          .line
          .text,
      'Line 10',
    );
  }

  Future<void> browse(WidgetTester tester) async {
    await tester.drag(list, const Offset(0, -180));
    final scroll = tester.widget<ListView>(list).controller!;
    scroll.jumpTo(scroll.offset);
    await tester.pump();
    final target = tester
        .widget<LyricScrollMotion>(find.byType(LyricScrollMotion).first)
        .target
        .value!;
    expect((scroll.offset - target.offset).abs(), greaterThan(20));
  }

  void expectFollowing(WidgetTester tester, int line) {
    final scroll = tester.widget<ListView>(list).controller!;
    final target = tester
        .widget<LyricScrollMotion>(find.byType(LyricScrollMotion).first)
        .target
        .value!;
    expect(target.anchor, line);
    expect(
      scroll.offset,
      closeTo(target.offset, .5),
      reason: 'Explicit timing changes restore the current lyric position',
    );
    expect(
      tester
          .widgetList<LyricLineTile>(find.byType(LyricLineTile))
          .where((tile) => tile.isActive)
          .single
          .line
          .text,
      'Line $line',
    );
  }

  test(
    'explicit small seeks bypass jitter and hidden lyrics resume with offsets',
    () async {
      final positions = StreamController<Duration>(sync: true);
      final seeks = StreamController<Duration>(sync: true);
      final offset = ValueNotifier(0);
      var revisions = 0;
      final clock = LyricClock(onDiscontinuity: () => revisions++);
      clock.bind(
        positionStream: positions.stream,
        playingStream: const Stream.empty(),
        seekStream: seeks.stream,
        offsetMs: offset,
        initialPosition: const Duration(seconds: 10),
        initialPlaying: true,
      );
      positions.add(const Duration(milliseconds: 10100));
      expect(clock.position.value, const Duration(seconds: 10));
      expect(revisions, 0);
      seeks.add(const Duration(milliseconds: 10100));
      expect(clock.position.value, const Duration(milliseconds: 10100));
      expect(clock.lyricPosition.value, clock.position.value);
      expect(revisions, 1);
      clock.setLyricsVisible(false);
      seeks.add(const Duration(seconds: 5));
      offset.value = -200;
      expect(revisions, 3);
      expect(clock.position.value, const Duration(seconds: 5));
      expect(clock.lyricPosition.value, const Duration(milliseconds: 10100));
      clock.setLyricsVisible(true);
      expect(clock.lyricPosition.value, const Duration(milliseconds: 4800));
      clock.dispose();
      seeks.add(const Duration(seconds: 20));
      offset.value = 200;
      expect(revisions, 3);
      offset.dispose();
      await positions.close();
      await seeks.close();
    },
  );

  test(
    'seek completion reconciles native position and fences older requests',
    () async {
      final audio = _Audio();
      final handler = BakaAudioHandler(audioPlayer: audio);
      final firstGate = Completer<void>();
      audio.seekGate = firstGate;
      final first = handler.seek(const Duration(seconds: 30));
      final secondGate = Completer<void>();
      audio.seekGate = secondGate;
      final second = handler.seek(const Duration(seconds: 5));
      audio.currentPosition = const Duration(seconds: 30);
      firstGate.complete();
      await first;
      expect(handler.seekState.value, (
        position: const Duration(seconds: 5),
        pending: true,
      ));
      audio.currentPosition = const Duration(milliseconds: 4900);
      secondGate.complete();
      await second;
      expect(handler.seekState.value, (
        position: const Duration(milliseconds: 4900),
        pending: false,
      ));
      await audio.dispose();
    },
  );

  test('failed and stopped seeks retire their optimistic position', () async {
    final audio = _Audio();
    final handler = BakaAudioHandler(audioPlayer: audio);
    audio.seekGate = Completer<void>();
    final failed = handler.seek(const Duration(seconds: 30));
    final failure = expectLater(failed, throwsStateError);
    audio.currentPosition = const Duration(seconds: 10);
    audio.seekGate!.completeError(StateError('native_seek_failed'));
    await failure;
    expect(handler.seekState.value, (
      position: const Duration(seconds: 10),
      pending: false,
    ));
    audio.seekGate = Completer<void>();
    final stopped = handler.seek(const Duration(seconds: 5));
    await handler.stop();
    expect(handler.seekState.value, isNull);
    audio.seekGate!.complete();
    await stopped;
    expect(handler.seekState.value, isNull);
    await audio.dispose();
  });

  test('new selection ignores a previous source seek completion', () async {
    final audio = _Audio();
    final handler = BakaAudioHandler(audioPlayer: audio);
    audio.seekGate = Completer<void>();
    final pending = handler.seek(const Duration(seconds: 5));
    handler.setSelectionState(pending: true, playing: true);
    expect(handler.seekState.value, isNull);
    audio.seekGate!.complete();
    await pending;
    expect(handler.seekState.value, isNull);
    await audio.dispose();
  });

  test('disposed playback ignores a late seek completion', () async {
    final audio = _Audio();
    final handler = BakaAudioHandler(audioPlayer: audio);
    audio.seekGate = Completer<void>();
    final pending = handler.seek(const Duration(seconds: 5));
    await audio.dispose();
    audio.seekGate!.complete();
    await pending;
  });

  testWidgets('iOS portrait restores following with animations enabled', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await mount(
      tester,
      playing: false,
      size: const Size(390, 844),
      animations: true,
    );
    for (final second in [30, 5, 5]) {
      await browse(tester);
      final scroll = tester.widget<ListView>(list).controller!;
      final before = scroll.offset;
      final seek = PlayerService.instance.handler.seek(
        Duration(seconds: second),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      final target = tester
          .widget<LyricScrollMotion>(find.byType(LyricScrollMotion).first)
          .target
          .value!;
      expect(target.anchor, second);
      expect(MediaQuery.disableAnimationsOf(tester.element(list)), isFalse);
      expect(
        (scroll.offset - target.offset).abs(),
        lessThan((before - target.offset).abs()),
      );
      await tester.runAsync(() => seek);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expectFollowing(tester, second);
    }
    await browse(tester);
    await tester.runAsync(
      () => PlayerService.instance.setLyricOffset(track, -200),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expectFollowing(tester, 4);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final playing in [false, true]) {
    testWidgets('iOS progress seek ignores old samples playing=$playing', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await mount(tester, playing: playing);
      audio.emitStaleSeekSample = true;
      audio.emitSeekDiscontinuity = false;
      audio.seekGate = Completer<void>();
      addTearDown(() {
        audio.emitStaleSeekSample = false;
        audio.emitSeekDiscontinuity = true;
        audio.seekGate?.complete();
        audio.seekGate = null;
      });
      if (playing) {
        // Exercise the transport API independently of the slider callback.
        unawaited(
          PlayerService.instance.handler.seek(const Duration(seconds: 30)),
        );
      } else {
        tester
            .widget<PlayerSeekSlider>(
              find.byType(PlayerSeekSlider, skipOffstage: false).first,
            )
            .onChangeEnd!(30 / 180);
      }
      await tester.pump();
      await tester.pump();
      expectFollowing(tester, 30);
      audio.seekGate!.complete();
      audio.seekGate = null;
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      await tester.pump();
      expectFollowing(tester, 30);
      // A paused native seek need not emit another distinct periodic sample.
      expect(audio.currentPosition, const Duration(seconds: 30));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'iOS portrait tap and drag keep highlighting and scroll together',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await mount(
        tester,
        playing: false,
        size: const Size(390, 844),
        animations: true,
      );
      audio.emitStaleSeekSample = true;
      addTearDown(() {
        audio.emitStaleSeekSample = false;
        audio.seekGate?.complete();
        audio.seekGate = null;
      });
      for (final second in [30, 5]) {
        audio.seekGate = Completer<void>();
        final slider = find.byType(PlayerSeekSlider).hitTestable().first;
        final rect = tester.getRect(slider);
        final end = Offset(
          rect.left + rect.width * second / 180,
          rect.center.dy,
        );
        if (second == 30) {
          await tester.tapAt(end);
        } else {
          final start = Offset(
            rect.left + rect.width * 30 / 180,
            rect.center.dy,
          );
          await tester.dragFrom(start, end - start);
        }
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        await tester.pump();
        expectFollowing(tester, second);
        audio.seekGate!.complete();
        audio.seekGate = null;
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        await tester.pump();
        expectFollowing(tester, second);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final playing in [false, true]) {
      testWidgets(
        'seek follows before periodic position sample: $platform playing=$playing',
        (tester) async {
          debugDefaultTargetPlatformOverride = platform;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
          await mount(tester, playing: playing);
          await browse(tester);
          audio.seekGate = Completer<void>();
          addTearDown(() {
            audio.seekGate?.complete();
            audio.seekGate = null;
          });
          tester
              .widget<PlayerSeekSlider>(
                find.byType(PlayerSeekSlider, skipOffstage: false).first,
              )
              .onChangeEnd!(30 / 180);
          await tester.pump();
          await tester.pump();
          expectFollowing(tester, 30);
          audio.seekGate!.complete();
          audio.seekGate = null;
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          audio.positions.add(const Duration(seconds: 30));
          await tester.pump();
          await tester.pump();
          expectFollowing(tester, 30);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );

      testWidgets(
        'saved offsets restore lyric following immediately: $platform playing=$playing',
        (tester) async {
          debugDefaultTargetPlatformOverride = platform;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
          await mount(tester, playing: playing);
          final step = playing ? 2000 : 200;
          for (final offset in [step, -step, 0]) {
            await browse(tester);
            await tester.runAsync(
              () => PlayerService.instance.setLyricOffset(track, offset),
            );
            await tester.pump();
            await tester.pump();
            expect(PlayerService.instance.lyricOffsetMs.value, offset);
            expectFollowing(
              tester,
              offset < 0
                  ? (playing ? 8 : 9)
                  : (offset > 0 && playing ? 12 : 10),
            );
            final clock = tester
                .widget<LyricLineTile>(find.byType(LyricLineTile).first)
                .clock;
            expect(
              clock.lyricPosition.value - clock.position.value,
              Duration(milliseconds: offset),
            );
            expect(audio.currentPosition, const Duration(seconds: 10));
          }
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
}
