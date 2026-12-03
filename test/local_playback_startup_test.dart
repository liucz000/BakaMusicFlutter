import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_media_resolver.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _RealHttp extends HttpOverrides {}

Uint8List _wave() {
  final bytes = Uint8List(44 + 16000);
  final data = ByteData.sublistView(bytes);
  bytes.setRange(0, 4, ascii.encode('RIFF'));
  data.setUint32(4, bytes.length - 8, Endian.little);
  bytes.setRange(8, 16, ascii.encode('WAVEfmt '));
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little);
  data.setUint32(24, 8000, Endian.little);
  data.setUint32(28, 16000, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  bytes.setRange(36, 40, ascii.encode('data'));
  data.setUint32(40, 16000, Endian.little);
  return bytes;
}

// Models the original-access adapter's shared serial admission for audio/lyrics.
// All operations still resolve authorized files and prepare sources in Rust.
class _SerializedAccess implements LocalLyricAssetAccess {
  Future<void> _tail = Future<void>.value();
  final events = <String>[];
  final firstEntry = Completer<String>();
  final lyricEntered = Completer<void>();
  final lyricRelease = Completer<void>();
  String? heldAsset;
  final prepared = Completer<LocalMediaSource>();
  final preparationRelease = Completer<void>();

  Future<T> _enqueue<T>(
    String kind,
    String assetId,
    Future<T> Function() operation,
  ) {
    events.add('admit:$kind:$assetId');
    final next = _tail.then((_) async {
      if (!firstEntry.isCompleted) firstEntry.complete(kind);
      events.add('enter:$kind:$assetId');
      if (kind == 'lyric') {
        if (!lyricEntered.isCompleted) lyricEntered.complete();
        await lyricRelease.future;
      }
      final result = await operation();
      if (kind == 'audio' && assetId == heldAsset) {
        prepared.complete(result as LocalMediaSource);
        await preparationRelease.future;
      }
      return result;
    });
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  @override
  Future<T> read<T>(String assetId, Future<T> Function() operation) =>
      _enqueue('audio', assetId, operation);

  @override
  Future<Map<String, dynamic>> readLyrics(
    String assetId,
    Future<Map<String, dynamic>> Function() operation,
  ) => _enqueue('lyric', assetId, operation);

  Future<void> close() async {
    if (!lyricRelease.isCompleted) lyricRelease.complete();
    if (!preparationRelease.isCompleted) preparationRelease.complete();
    await _tail;
  }
}

// The platform sink is fake; it verifies bytes from the actual native lease.
class _Audio extends AudioPlayer {
  _Audio(this.client, this.original);
  final HttpClient client;
  final Uint8List original;
  final installed = <Uri>[];
  final loaded = Completer<void>();
  bool audible = false;
  int plays = 0;

  @override
  bool get playing => audible;
  @override
  ProcessingState get processingState =>
      installed.isEmpty ? ProcessingState.idle : ProcessingState.ready;
  @override
  Future<void> pause() async => audible = false;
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
    final uri = (source as UriAudioSource).uri;
    expect(uri.scheme, 'http');
    final request = await client.getUrl(uri);
    request.headers.set('Range', 'bytes=0-43');
    final response = await request.close();
    expect(response.statusCode, 206);
    final bytes = await response.fold<List<int>>(
      [],
      (all, b) => all..addAll(b),
    );
    expect(bytes, original.take(44));
    installed.add(uri);
    if (!loaded.isCompleted) loaded.complete();
    return const Duration(seconds: 1);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('local audio precedes synchronous lyric consumers and retires stale preparation', () async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final temp = await Directory.systemTemp.createTemp('baka-local-startup-');
    await databaseFactory.setDatabasesPath(temp.path);
    await LibraryService.open();
    final db = await LibraryDb.open();
    final media = await Directory('${temp.path}/music').create();
    final original = _wave();
    for (final name in ['first', 'second']) {
      await File('${media.path}/$name.wav').writeAsBytes(original);
      await File('${media.path}/$name.lrc')
          .writeAsString('[00:00.00]$name lyric');
    }
    final bridge = await RustBridge.ensureCore();
    final library = await LocalLibraryService.open(
      bridge: bridge,
      directory: temp.path,
    );
    final access = _SerializedAccess();
    final client = _RealHttp().createHttpClient(null)
      ..findProxy = (_) => 'DIRECT';
    final audio = _Audio(client, original);
    final handler = BakaAudioHandler(audioPlayer: audio);
    PlayerService.init(handler, bridge, localOnlyRestore: true);
    final player = PlayerService.instance;
    final lyricRequests = <Future<void>>[];
    final pendingPlayback = <Future<void>>[];
    var lyricRevision = 0;
    String? displayedLyric;
    void observeTrack() {
      final revision = ++lyricRevision;
      final track = player.currentTrack.value;
      if (track == null) return;
      // Like an already open player, request real lyrics synchronously from the
      // track listener; a prefetch-only reorder would still lose this race.
      lyricRequests.add(
        bridge.getLyric(track, playbackToken: player.lyricPlaybackToken).then((
          lyric,
        ) {
          if (revision == lyricRevision) displayedLyric = lyric.rawLrc;
        }),
      );
    }

    addTearDown(() async {
      player.currentTrack.removeListener(observeTrack);
      await access.close();
      await Future.wait(pendingPlayback);
      await Future.wait(lyricRequests);
      await player.clearQueue();
      player.setLocalMediaResolver(null);
      await handler.closeMediaArtwork();
      await audio.dispose();
      client.close(force: true);
      await library.close();
      await db.database.close();
      await temp.delete(recursive: true);
    });

    var source = await library.registerSource(
      label: 'Music',
      kind: LocalSourceKind.directory,
      grantRef: 'fixture',
    );
    source = await library.setSourceAvailability(
      source: source.id,
      generation: source.generation,
      availability: LocalSourceAvailability.available,
    );
    final root = await library.bindDirectoryImport(
      source: source.id,
      generation: source.generation,
      grantRef: 'fixture',
      directory: media.absolute.path,
    );
    final session = await library.startDirectoryImport(
      source: source.id,
      directory: root,
    );
    var sequence = '0';
    while (true) {
      final step = await library.stepDirectoryImport(
        session,
        sequence: sequence,
      );
      sequence = step.nextSequence;
      if (step.complete) break;
    }
    await library.releaseDirectoryImport(session);
    final assets = await library.page(source.id);
    final tracks = assets
        .map(
          (asset) =>
              LocalMediaResolver.track(asset, title: 'Local ${asset.id}'),
        )
        .toList();
    expect(tracks, hasLength(2));
    for (final asset in assets) {
      final resolved = await library.resolveAsset(asset.id);
      expect(resolved.uri.isAbsolute, isTrue);
      expect(resolved.uri.scheme, 'file');
    }
    library.assetAccess = access;
    player.setLocalMediaResolver(LocalMediaResolver(library));
    await player.restoreFromPrefs();
    player.currentTrack.addListener(observeTrack);

    final playback = player.playQueue(tracks);
    pendingPlayback.add(playback);
    // Baseline fails immediately with 'lyric'; cleanup releases the gate.
    expect(
      await access.firstEntry.future.timeout(const Duration(seconds: 5)),
      'audio',
    );
    await access.lyricEntered.future.timeout(const Duration(seconds: 5));
    expect(access.events.first, 'admit:audio:${assets.first.id}');
    expect(access.lyricRelease.isCompleted, isFalse);
    await audio.loaded.future.timeout(const Duration(seconds: 5));
    await playback.timeout(const Duration(seconds: 5));
    expect(audio.plays, 1);
    expect(player.playbackError.value, isNull);
    expect(displayedLyric, isNull);
    expect(access.lyricRelease.isCompleted, isFalse);
    access.lyricRelease.complete();
    await Future.wait(lyricRequests);
    final expectedFirst = assets.first.observation.locator.endsWith('first.wav')
        ? 'first'
        : 'second';
    expect(displayedLyric, '[00:00.00]$expectedFirst lyric');

    // Hold a genuinely prepared native source before returning its owned lease.
    // Publication must not wait for preparation, and a newer selection owns load.
    expect(player.currentTrack.value?.id, tracks.first.id);
    access.heldAsset = assets.last.id;
    final abandoned = player.playAt(1);
    pendingPlayback.add(abandoned);
    final prepared = await access.prepared.future.timeout(
      const Duration(seconds: 5),
    );
    expect(player.currentTrack.value?.id, tracks.last.id);
    expect(player.currentTrack.value?.title, tracks.last.title);
    expect(access.preparationRelease.isCompleted, isFalse);
    final abandonedUrl = prepared.playbackSource!['url'] as String;
    final abandonedLease = prepared.playbackSource!['_playbackLease'] as String;
    final replacement = player.playAt(0);
    pendingPlayback.add(replacement);
    access.preparationRelease.complete();
    await Future.wait([abandoned, replacement])
        .timeout(const Duration(seconds: 5));
    await Future.wait(lyricRequests);
    expect(audio.installed, hasLength(2));
    expect(
      audio.installed.map((uri) => uri.toString()),
      isNot(contains(abandonedUrl)),
    );
    expect(audio.plays, 2);
    expect(player.currentTrack.value?.id, tracks.first.id);
    expect(player.playbackError.value, isNull);
    final released = await (await client.headUrl(Uri.parse(abandonedLease)))
        .close();
    await released.drain<void>();
    expect(released.statusCode, 404);
    expect(displayedLyric, '[00:00.00]$expectedFirst lyric');
  });
}
