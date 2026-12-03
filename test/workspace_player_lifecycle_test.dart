// Track quality is request-scoped; global settings remain unchanged.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/playback_state_persistence.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Audio extends AudioPlayer {
  bool audible = false;
  int plays = 0;
  int stops = 0;
  final installed = <String>[];
  Duration? initial;
  Completer<void>? pauseGate;
  Completer<Duration?>? loadGate;
  Completer<void>? loadEntered;

  @override
  bool get playing => audible;
  @override
  Duration get position => const Duration(seconds: 42);
  @override
  ProcessingState get processingState =>
      installed.isEmpty ? ProcessingState.idle : ProcessingState.ready;
  @override
  Future<void> pause() async {
    audible = false;
    await pauseGate?.future;
  }

  @override
  Future<void> stop() async {
    stops++;
    audible = false;
    final loading = loadGate;
    if (loading != null && !loading.isCompleted) {
      loading.completeError(StateError('cancelled by workspace'));
    }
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
    initial = initialPosition;
    loadEntered?.complete();
    if (loadGate != null) return await loadGate!.future;
    return const Duration(minutes: 3);
  }
}

class _Request {
  _Request(this.track, this.preferred);
  final String preferred;
  final Track track;
  final result = Completer<ResolvedMedia>();
  void succeed() => result.complete(
    ResolvedMedia(
      requestedTrack: track,
      resolvedTrack: track,
      source: MediaSource(
        url: track.isLocal
            ? File('rust/crates/baka-ffi/tests/tag_fixtures/tone.flac')
                  .absolute
                  .uri
                  .toString()
            : 'https://example.test/${track.id}',
      ),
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
    final request = _Request(track, preferred ?? preferredQuality);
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
  test('workspace switch cancels stale resolution/load, saves position and preserves local playback', () async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp(
      'baka-workspace-player-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final db = await LibraryDb.open();
    final bridge = await RustBridge.ensure({});
    final policy = WorkspaceService.native(bridge);
    await policy.restore();
    await policy.unlock(confirmed: true);
    await policy.switchMode(WorkspaceMode.online);
    final audio = _Audio();
    final handler = BakaAudioHandler(audioPlayer: audio);
    final resolver = _Resolver(bridge);
    PlayerService.init(handler, bridge, resolver: resolver, workspace: policy);
    final service = PlayerService.instance;
    await service.restoreFromPrefs();
    addTearDown(() async {
      await service.clearQueue();
      await audio.dispose();
      await db.database.close();
      policy.dispose();
      await directory.delete(recursive: true);
    });
    final remote = Track(providerId: 'test', id: 1, title: 'Remote');
    final local = Track(
      providerId: Track.localProviderId,
      id: 'local-track',
      title: 'Local',
      raw: {'assetId': 'local-asset'},
    );
    var starting = service.playQueue([remote]);
    (await resolver.request(0)).succeed();
    await starting;
    expect(audio.audible, true);

    // Switch completion includes platform pause. The notification play command
    // must neither resume the stale source nor bypass the in-flight boundary.
    audio.pauseGate = Completer<void>();
    final localPublished = Completer<void>();
    void listener() {
      if (policy.snapshot?.activeMode == WorkspaceMode.local &&
          !localPublished.isCompleted) {
        localPublished.complete();
      }
    }

    policy.addListener(listener);
    var switched = false;
    final switching = policy
        .switchMode(WorkspaceMode.local)
        .then((_) => switched = true);
    await localPublished.future.timeout(const Duration(seconds: 3));
    expect(switched, false);
    expect(service.isPlaying, false);
    final notificationPlay = handler.play();
    audio.pauseGate!.complete();
    await switching;
    await notificationPlay;
    audio.pauseGate = null;
    policy.removeListener(listener);
    expect(audio.plays, 1);
    expect(service.position, const Duration(seconds: 42));
    expect(resolver.requests, hasLength(1));
    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(
      prefs.getString(PlaybackStatePersistence.prefsKey)!,
    ) as Map<String, dynamic>;
    final progress = jsonDecode(
      prefs.getString(PlaybackStatePersistence.progressPrefsKey)!,
    ) as Map<String, dynamic>;
    // The queue checkpoint is reused while only progress changes. Its paired
    // sidecar must contain the position and match this queue's checkpoint.
    expect(progress['checkpointId'], saved['checkpointId']);
    expect(progress['positionMs'], 42000);
    await policy.switchMode(WorkspaceMode.online);
    expect(audio.plays, 1); // Reentry is silent.
    starting = handler.play();
    (await resolver.request(1)).succeed();
    await starting;
    expect(audio.initial, const Duration(seconds: 42));
    expect(audio.plays, 2);

    // A provider result arriving after revocation never installs its source.
    starting = service.playAt(0);
    final stale = await resolver.request(2);
    await policy.switchMode(WorkspaceMode.local);
    final installed = audio.installed.length;
    stale.succeed();
    await starting;
    expect(audio.installed, hasLength(installed));
    expect(audio.plays, 2);

    // A source already being installed is stopped, and its late completion
    // cannot issue play or trigger compatibility retry.
    await policy.switchMode(WorkspaceMode.online);
    audio.loadGate = Completer<Duration?>();
    audio.loadEntered = Completer<void>();
    starting = service.playAt(0);
    (await resolver.request(3)).succeed();
    await audio.loadEntered!.future;
    await policy.switchMode(WorkspaceMode.local);
    await starting;
    expect(audio.stops, greaterThan(0));
    expect(audio.plays, 2);
    expect(resolver.requests, hasLength(4));
    audio.loadGate = null;
    audio.loadEntered = null;

    // Local music keeps its installed session across mode changes. Its mixed
    // queue does not automatically select the remote next track in local mode.
    starting = service.playQueue([local, remote]);
    (await resolver.request(4)).succeed();
    await starting;
    final localInstalls = audio.installed.length;
    final localPlays = audio.plays;
    await policy.switchMode(WorkspaceMode.online);
    await policy.switchMode(WorkspaceMode.local);
    expect(audio.audible, true);
    expect(audio.plays, localPlays);
    expect(audio.installed, hasLength(localInstalls));
    await service.next(auto: true);
    expect(service.currentTrack.value?.id, local.id);
    expect(resolver.requests, hasLength(5));
    expect(audio.audible, false);

    // Terminal policy faults also silence remote playback.
    await policy.switchMode(WorkspaceMode.online);
    starting = service.playQueue([remote]);
    (await resolver.request(5)).succeed();
    await starting;
    audio.pauseGate = Completer<void>();
    final faultPublished = Completer<void>();
    void faultListener() {
      if (policy.nativeFaultConfirmed && !faultPublished.isCompleted) {
        faultPublished.complete();
      }
    }

    policy.addListener(faultListener);
    var faultFinished = false;
    final faulting = policy.fault().then((_) => faultFinished = true);
    await faultPublished.future.timeout(const Duration(seconds: 3));
    expect(faultFinished, false);
    final nativeFault = await bridge.callEntry('', '__workspace', [
      {
        'version': 1,
        'command': {'op': 'snapshot'},
      },
    ]) as Map;
    expect(nativeFault['faulted'], true);
    expect(nativeFault['networkAllowed'], false);
    audio.pauseGate!.complete();
    await faulting;
    audio.pauseGate = null;
    policy.removeListener(faultListener);
    expect(audio.audible, false);
    final playsBefore = audio.plays;
    await handler.play();
    expect(audio.plays, playsBefore);
    expect(resolver.requests, hasLength(6));
    // Native revocation and platform pause are distinct acknowledgements.
    // A failed platform boundary must remain visible even after native fault.
    final removeFailure = policy.addPlaybackBoundary(() async {
      throw StateError('fixture_platform_pause_failed');
    });
    await expectLater(policy.fault(), throwsStateError);
    expect(policy.nativeFaultConfirmed, true);
    removeFailure();
  });
}
