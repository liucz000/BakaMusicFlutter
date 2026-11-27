import 'dart:async';
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/ios_audio_route.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Audio extends AudioPlayer {
  bool audible = false;
  bool installed = false;
  Completer<void>? playback;

  @override
  bool get playing => audible;
  @override
  ProcessingState get processingState =>
      installed ? ProcessingState.ready : ProcessingState.idle;
  @override
  Future<void> play() {
    audible = true;
    // Match just_audio: this future stays pending until pause/stop/end.
    return (playback ??= Completer<void>()).future;
  }

  @override
  Future<void> pause() async {
    audible = false;
    playback?.complete();
    playback = null;
  }

  @override
  Future<void> stop() => pause();
  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    installed = true;
    return const Duration(minutes: 3);
  }
}

class _Resolver extends QualityResolver {
  _Resolver(super.bridge);
  Completer<void>? gate;
  Completer<void>? entered;
  @override
  Future<ResolvedMedia> resolveDetailed(
    Track track, {
    String? preferred,
    int? token,
    bool fresh = false,
    bool fallback = true,
    bool softwareFlac = false,
  }) async {
    entered?.complete();
    await gate?.future;
    return ResolvedMedia(
      requestedTrack: track,
      resolvedTrack: track,
      source: MediaSource(url: 'https://example.test/audio'),
      quality: '128k',
    );
  }
}

Future<void> until(bool Function() ready) => (() async {
  while (!ready()) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
})().timeout(const Duration(seconds: 3));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('iOS route/interruption ownership preserves music intent across loads and MV', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp('baka-ios-audio-');
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final db = await LibraryDb.open();
    final bridge = await RustBridge.ensure({});
    final audio = _Audio();
    final handler = BakaAudioHandler(audioPlayer: audio);
    final resolver = _Resolver(bridge);
    final routes = StreamController<IosAudioRouteChange>.broadcast(sync: true);
    final interruptions = StreamController<AudioInterruptionEvent>.broadcast(
      sync: true,
    );
    PlayerService.init(
      handler,
      bridge,
      resolver: resolver,
      audioRouteEvents: routes.stream,
      audioInterruptionEvents: interruptions.stream,
    );
    final service = PlayerService.instance;
    await service.restoreFromPrefs();
    addTearDown(() async {
      await service.clearQueue();
      await routes.close();
      await interruptions.close();
      await audio.dispose();
      await db.database.close();
      await directory.delete(recursive: true);
    });
    final tracks = [Track(providerId: 'fixture', id: 1, title: 'Song')];
    void loseRoute() => routes.add(
      const IosAudioRouteChange(
        hadExternalOutput: true,
        hasExternalOutput: false,
      ),
    );
    void begin() => interruptions.add(
      AudioInterruptionEvent(true, AudioInterruptionType.unknown),
    );
    void end() => interruptions.add(
      AudioInterruptionEvent(false, AudioInterruptionType.pause),
    );
    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 20));

    await service.playQueue(tracks);
    expect(audio.audible, isTrue);
    // The first native snapshot alone suffices; no initial device cache needed.
    loseRoute();
    expect(audio.audible, isFalse);
    await settle();
    unawaited(handler.play());
    await until(() => audio.audible);
    routes.add(
      const IosAudioRouteChange(
        hadExternalOutput: true,
        hasExternalOutput: true,
      ),
    );
    expect(audio.audible, isTrue);

    begin();
    await until(() => !audio.audible);
    end();
    await until(() => audio.audible);
    // A resumed play future must not block the next interruption.
    begin();
    await until(() => !audio.audible);
    loseRoute();
    end();
    await settle();
    expect(audio.audible, isFalse);

    // A source resolving during the interruption must not autoplay on completion.
    resolver.gate = Completer<void>();
    resolver.entered = Completer<void>();
    final loading = service.playQueue(tracks);
    await resolver.entered!.future;
    expect(service.isPlaying, isTrue);
    begin();
    await until(() => !service.isPlaying);
    resolver.gate!.complete();
    await loading;
    expect(audio.audible, isFalse);
    end();
    await until(() => audio.audible);

    resolver.gate = Completer<void>();
    resolver.entered = Completer<void>();
    final routeLoading = service.playQueue(tracks);
    await resolver.entered!.future;
    loseRoute();
    expect(service.isPlaying, isFalse);
    resolver.gate!.complete();
    await routeLoading;
    expect(audio.audible, isFalse);

    unawaited(handler.play());
    await until(() => audio.audible);
    final release = await service.suspendForVideo();
    expect(audio.audible, isFalse);
    begin();
    end();
    loseRoute();
    await release(true);
    await settle();
    expect(
      audio.audible,
      isFalse,
      reason: 'MV exit must not restore music to the speaker',
    );
    expect(service.playbackError.value, isNull);

    // Clear an interruption that began in music and ended while MV was open.
    unawaited(handler.play());
    await until(() => audio.audible);
    begin();
    await until(() => !audio.audible);
    final interruptedRelease = await service.suspendForVideo();
    end();
    await settle();
    await interruptedRelease(true);
    unawaited(handler.play());
    await until(() => audio.audible);
    begin();
    await until(() => !audio.audible);
    end();
    await until(() => audio.audible);
  });
}
