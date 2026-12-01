// Track quality is request-scoped; global settings remain unchanged.
import 'dart:async';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Audio extends AudioPlayer {
  bool audible = false;
  String? installed;
  int pauses = 0;
  int plays = 0;
  Completer<void>? loadGate;
  Completer<void>? loadEntered;

  @override
  bool get playing => audible;

  @override
  ProcessingState get processingState =>
      installed == null ? ProcessingState.idle : ProcessingState.ready;

  @override
  Future<void> pause() async {
    pauses++;
    audible = false;
  }

  @override
  Future<void> stop() async => audible = false;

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
    installed = (source as UriAudioSource).uri.toString();
    loadEntered?.complete();
    await loadGate?.future;
    return const Duration(minutes: 3);
  }
}

class _Request {
  _Request(this.track, this.preferred, this.softwareFlac, this.fresh);
  final bool fresh;
  final bool softwareFlac;
  final String preferred;
  final Track track;
  final result = Completer<ResolvedMedia>();
  void succeed() => result.complete(
    ResolvedMedia(
      requestedTrack: track,
      resolvedTrack: track,
      source: MediaSource(url: 'https://example.test/${track.id}'),
      quality: '128k',
    ),
  );
}

class _Resolver extends QualityResolver {
  _Resolver(super.bridge);
  final requests = <_Request>[];

  @override
  Future<ResolvedMedia> resolveDetailed(
    Track track, {
    String? preferred,
    int? token,
    bool fresh = false,
    bool fallback = true,
    bool softwareFlac = false,
  }) {
    final request = _Request(
      track,
      preferred ?? preferredQuality,
      softwareFlac,
      fresh,
    );
    requests.add(request);
    return request.result.future;
  }

  Future<_Request> request(int index) async {
    // Wait for entry into the resolver, not an arbitrary network delay.
    await (() async {
      while (requests.length <= index) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
    })().timeout(const Duration(seconds: 3));
    return requests[index];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'track quality override leaves global preference and next track unchanged',
    () async {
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
      final directory = await Directory.systemTemp.createTemp('baka-switch-');
      await databaseFactory.setDatabasesPath(directory.path);
      await LibraryService.open();
      final db = await LibraryDb.open();
      final bridge = await RustBridge.ensure({});
      final audio = _Audio();
      final handler = BakaAudioHandler(audioPlayer: audio);
      final resolver = _Resolver(bridge);
      PlayerService.init(handler, bridge, resolver: resolver);
      final service = PlayerService.instance;
      final intents = <bool>[];
      final intentSubscription = service.playingStream.listen(intents.add);
      addTearDown(() async {
        await service.clearQueue();
        await intentSubscription.cancel();
        await audio.dispose();
        await db.database.close();
        await directory.delete(recursive: true);
      });
      await service.setPreferredQuality('master');
      await service.switchQuality('128k');
      expect(service.preferredQuality, 'master');
      final tracks = [
        Track(providerId: 'test', id: 1, title: 'First'),
        Track(providerId: 'test', id: 2, title: 'Next'),
      ];
      final initial = service.playQueue(tracks);
      final first = await resolver.request(0);
      expect(first.softwareFlac, isTrue);
      first.succeed();
      await initial;
      final originalToken = service.lyricPlaybackToken;
      final refreshed = Track(
        providerId: 'test',
        id: 1,
        title: 'Refreshed first',
        raw: {
          'qualities': {'master': {}, '320k': {}},
        },
      );
      final switching = service.switchQuality(
        '320k',
        track: refreshed,
        expectedPlaybackToken: originalToken,
      );
      final selected = await resolver.request(1);
      expect(selected.preferred, '320k');
      expect(selected.softwareFlac, isTrue);
      expect(selected.fresh, isTrue);
      expect(
        (selected.track.raw['qualities'] as Map).containsKey('master'),
        isTrue,
      );
      selected.succeed();
      await switching;
      expect(service.preferredQuality, 'master');
      expect(service.preferredQualityNotifier.value, 'master');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('playback.preferredQuality'), 'master');
      final next = service.playAt(1);
      final nextRequest = await resolver.request(2);
      expect(nextRequest.preferred, 'master');
      expect(nextRequest.softwareFlac, isTrue);
      nextRequest.succeed();
      await next;
      await service.switchQuality(
        'master',
        track: refreshed,
        expectedPlaybackToken: originalToken,
      );
      expect(resolver.requests, hasLength(3));
    },
  );
}
