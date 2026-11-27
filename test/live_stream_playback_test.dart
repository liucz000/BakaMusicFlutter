import 'dart:async';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class LiveAudio extends AudioPlayer {
  final states = StreamController<ProcessingState>.broadcast(sync: true);
  final errors = StreamController<PlayerException>.broadcast(sync: true);
  var plays = 0;
  var audible = false;
  final initialPositions = <Duration?>[];
  @override
  Stream<ProcessingState> get processingStateStream => states.stream;
  @override
  Stream<PlayerException> get errorStream => errors.stream;
  @override
  bool get playing => audible;
  @override
  ProcessingState get processingState => ProcessingState.ready;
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
    audible = false;
  }

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    initialPositions.add(initialPosition);
    return null;
  }

  @override
  Future<void> dispose() async {
    await states.close();
    await errors.close();
    await super.dispose();
  }
}

class LiveResolver extends QualityResolver {
  LiveResolver(super.bridge);
  final requests = <({bool fresh, bool fallback, Object? id})>[];
  bool live = true;
  bool reconnect = true;
  bool fail = false;
  @override
  Future<ResolvedMedia> resolveDetailed(
    Track track, {
    String? preferred,
    int? token,
    bool fresh = false,
    bool fallback = true,
    bool softwareFlac = false,
  }) async {
    requests.add((fresh: fresh, fallback: fallback, id: track.id));
    if (fail) throw StateError('offline');
    return ResolvedMedia(
      requestedTrack: track,
      resolvedTrack: track,
      source: MediaSource(
        url: 'https://example.test/live.m3u8',
        isLive: live,
        reconnect: reconnect,
      ),
      quality: '128k',
    );
  }
}

Future<void> until(bool Function() condition) async {
  await (() async {
    while (!condition()) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  })().timeout(const Duration(seconds: 15));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('retains live source contract without inferring HLS VOD as live', () {
    expect(MediaSource.fromJson({'url': 'vod.m3u8'}).isLive, false);
    expect(MediaSource.fromJson({'url': 'live', 'isLive': true}).isLive, true);
    final source = MediaSource.fromJson({
      'url': 'live',
      'is_live': true,
      'reconnect': false,
    });
    expect(source.isLive, true);
    expect(source.reconnect, false);
  });

  test('live EOF/errors refresh the same station; user actions cancel retries', () async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp('baka-live-');
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final db = await LibraryDb.open();
    final bridge = await RustBridge.ensure({});
    final audio = LiveAudio();
    final handler = BakaAudioHandler(audioPlayer: audio);
    final resolver = LiveResolver(bridge);
    PlayerService.init(handler, bridge, resolver: resolver);
    final service = PlayerService.instance;
    await service.restoreFromPrefs();
    addTearDown(() async {
      await service.clearQueue();
      await audio.dispose();
      await db.database.close();
      await directory.delete(recursive: true);
    });
    final station = Track(providerId: 'test', id: 1, title: 'Radio');
    final other = Track(providerId: 'test', id: 2, title: 'Other');
    await service.playQueue([station, other]);
    expect(audio.plays, 1);
    audio.states.add(ProcessingState.completed);
    audio.errors.add(PlayerException(2001, 'connection closed', null));
    expect(service.isPlaying, true);
    await until(() => audio.plays == 2);
    expect(resolver.requests, hasLength(2));
    expect(resolver.requests.last, (fresh: true, fallback: false, id: 1));
    expect(audio.initialPositions, everyElement(isNull));
    expect(service.currentTrack.value?.id, 1);

    audio.errors.add(PlayerException(2001, 'connection closed', null));
    await handler.pause();
    await Future<void>.delayed(const Duration(milliseconds: 1700));
    expect(resolver.requests, hasLength(2));
    expect(service.isPlaying, false);

    await service.playQueue([station, other]);
    audio.errors.add(PlayerException(2001, 'connection closed', null));
    await service.playAt(1);
    await Future<void>.delayed(const Duration(milliseconds: 1700));
    expect(resolver.requests, hasLength(4));
    expect(service.currentTrack.value?.id, 2);

    audio.errors.add(PlayerException(2001, 'connection closed', null));
    await service.stop();
    await Future<void>.delayed(const Duration(milliseconds: 1700));
    expect(resolver.requests, hasLength(4));

    // A provider can explicitly disable automatic reconnection.
    resolver.reconnect = false;
    await service.playQueue([station, other]);
    audio.states.add(ProcessingState.completed);
    await Future<void>.delayed(const Duration(milliseconds: 1700));
    expect(resolver.requests, hasLength(5));
    expect(service.currentTrack.value?.id, 1);

    // Failed re-resolution is bounded and does not substitute another station.
    resolver.reconnect = true;
    await service.playQueue([station, other]);
    resolver.fail = true;
    audio.errors.add(PlayerException(2001, 'connection closed', null));
    await until(() => resolver.requests.length == 9);
    await until(() => !service.isPlaying);
    expect(service.playbackError.value, contains('offline'));
    expect(
      resolver.requests
          .skip(6)
          .every((r) => r.fresh && !r.fallback && r.id == 1),
      true,
    );
  });
}
