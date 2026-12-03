import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_media_resolver.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/playback_state_persistence.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// Valid generated PCM fixture, not a platform decoder test.
class _RealHttp extends HttpOverrides {}

Future<List<int>> _readRange(Uri uri) async {
  final client = _RealHttp().createHttpClient(null)
    ..findProxy = (_) => 'DIRECT';
  try {
    final request = await client.getUrl(uri);
    request.headers.set('Range', 'bytes=0-31');
    final response = await request.close();
    expect(response.statusCode, 206);
    return await response.fold<List<int>>(
      [],
      (all, chunk) => all..addAll(chunk),
    );
  } finally {
    client.close(force: true);
  }
}

Future<void> _expectOriginalBytes(
  MediaSource source,
  List<int> expected,
) async {
  try {
    expect(await _readRange(Uri.parse(source.url)), expected.take(32));
  } finally {
    await LocalMediaResolver.releasePlaybackLease(source.playbackLease);
  }
}

Uint8List _wave(String title) {
  List<int> number(int value, int width) {
    final data = ByteData(width);
    if (width == 2) {
      data.setUint16(0, value, Endian.little);
    } else {
      data.setUint32(0, value, Endian.little);
    }
    return data.buffer.asUint8List();
  }

  List<int> chunk(String id, List<int> payload) => [
    ...ascii.encode(id),
    ...number(payload.length, 4),
    ...payload,
    if (payload.length.isOdd) 0,
  ];
  return Uint8List.fromList(
    chunk('RIFF', [
      ...ascii.encode('WAVE'),
      ...chunk('fmt ', [
        ...number(1, 2),
        ...number(1, 2),
        ...number(8000, 4),
        ...number(16000, 4),
        ...number(2, 2),
        ...number(16, 2),
      ]),
      ...chunk('data', List<int>.filled(16000, 0)),
      ...chunk('LIST', [
        ...ascii.encode('INFO'),
        ...chunk('INAM', [...ascii.encode(title), 0]),
        ...chunk('IART', [...ascii.encode('Artist / Duo'), 0]),
        ...chunk('IPRD', [...ascii.encode('Local album'), 0]),
      ]),
    ]),
  );
}

// Platform sink only is fake; directory import, SQLite, resolution and queue use Rust.
class _Audio extends AudioPlayer {
  bool audible = false;
  final installed = <Uri>[];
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
    expect((await _readRange(uri)).take(4), ascii.encode('RIFF'));
    installed.add(uri);
    return const Duration(seconds: 1);
  }
}

class _DelayedResolver extends LocalMediaResolver {
  _DelayedResolver(super.library);
  final result = Completer<LocalPlaybackMedia>();
  @override
  Future<LocalPlaybackMedia> resolveDetailed(
    Track track, {
    bool softwareFlac = false,
  }) => result.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('local queue resolves files without online routing and fails closed', () async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final temp = await Directory.systemTemp.createTemp('baka-local-play-');
    await databaseFactory.setDatabasesPath(temp.path);
    await LibraryService.open();
    final db = await LibraryDb.open();
    final media = await Directory('${temp.path}/media').create();
    await File('${media.path}/first.wav').writeAsBytes(_wave('First title'));
    await File('${media.path}/second.wav').writeAsBytes(_wave('Second title'));
    final bridge = await RustBridge.ensureCore();
    var library = await LocalLibraryService.open(
      bridge: bridge,
      directory: temp.path,
    );
    final audio = _Audio();
    final handler = BakaAudioHandler(audioPlayer: audio);
    Future<void> Function()? prepare;
    var preparations = 0;
    PlayerService.init(
      handler,
      bridge,
      localOnlyRestore: true,
      prepareLocalPlayback: () async {
        preparations++;
        await prepare?.call();
      },
    );
    final player = PlayerService.instance;
    await player.restoreFromPrefs();
    addTearDown(() async {
      await player.clearQueue();
      player.setLocalMediaResolver(null);
      await library.close();
      await audio.dispose();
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
      directory: media.path,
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
        .map((a) => LocalMediaResolver.track(a, title: 'Local ${a.id}'))
        .toList();
    expect(tracks, hasLength(2));
    expect(tracks.first.id, assets.first.trackId);
    final local = LocalMediaResolver(library);
    final resolver = QualityResolver(bridge, localResolver: local);
    final detailed = await resolver.resolveDetailed(
      tracks.first,
      fallback: true,
      fresh: true,
    );
    expect(detailed.quality, 'local');
    final persisted = (await library.metadataPage(source.id, limit: 1)).single;
    expect(persisted.asset.id, assets.first.id);
    expect(persisted.asset.metadataRevision, 1);
    expect(persisted.stale, isFalse);
    expect(persisted.metadata?.status, 'parsed');
    final groups = await library.albumGroupsPage(source.id, limit: 1);
    // Import enriches both songs before playback; shared directory/album
    // evidence must already produce the full album and artist projections.
    expect(groups.single.trackCount, 2);
    final albumSnapshot = await library.albumPlayback(
      source.id,
      groups.single.key,
    );
    expect(
      albumSnapshot.tracks.map((entry) => entry.asset.id),
      assets.map((asset) => asset.id),
    );
    expect(albumSnapshot.skipped, 0);
    expect(
      (await library.albumPlayback(source.id, 'missing-key')).tracks,
      isEmpty,
    );
    expect(groups.single.candidate.sourceId, source.id);
    final members = await library.albumGroupTracks(
      source.id,
      groups.single.key,
      limit: 1,
    );
    expect(members.single.asset.id, assets.first.id);
    expect(
      (await library.albumGroupTracks(
        source.id,
        groups.single.key,
        afterId: members.single.asset.id,
      )).single.asset.id,
      assets.last.id,
    );
    expect(await library.albumGroupTracks('other', groups.single.key), isEmpty);
    expect(
      await library.albumGroupsPage(source.id, afterKey: groups.single.key),
      isEmpty,
    );
    await expectLater(
      library.albumGroupsPage(source.id, limit: 0),
      throwsA(isA<RustBridgeException>()),
    );
    await expectLater(
      library.albumGroupTracks(source.id, '', limit: 1),
      throwsA(isA<RustBridgeException>()),
    );
    final folders = await library.foldersPage(source.id, limit: 1);
    expect(folders.single.relativeDirectory, '');
    expect(folders.single.trackCount, 2);
    final folderSnapshot = await library.folderPlayback(
      source.id,
      folders.single.directoryId,
    );
    expect(
      folderSnapshot.tracks.map((entry) => entry.asset.id),
      assets.map((asset) => asset.id),
    );
    expect(folderSnapshot.skipped, 0);
    expect(
      (await library.folderPlayback(source.id, 'missing-directory')).tracks,
      isEmpty,
    );
    expect(
      await library.foldersPage(source.id, afterId: folders.single.directoryId),
      isEmpty,
    );
    final folderMembers = await library.folderTracks(
      source.id,
      folders.single.directoryId,
      limit: 1,
    );
    expect(folderMembers.single.asset.id, persisted.asset.id);
    expect(
      (await library.folderTracks(
        source.id,
        folders.single.directoryId,
        afterId: persisted.asset.id,
      )).length,
      1,
    );
    expect(
      await library.folderTracks('other', folders.single.directoryId),
      isEmpty,
    );
    await expectLater(
      library.foldersPage(source.id, limit: 0),
      throwsA(isA<RustBridgeException>()),
    );
    final candidatePage = await library.albumCandidatesPage(
      source.id,
      limit: 1,
    );
    expect(candidatePage.single.entry.asset.trackId, persisted.asset.trackId);
    expect(candidatePage.single.candidate.kind, 'directory');
    expect(
      candidatePage.single.candidate.directoryId,
      folders.single.directoryId,
    );
    expect(candidatePage.single.candidate.sourceId, source.id);
    expect(
      (await library.albumCandidatesPage(
        source.id,
        afterId: persisted.asset.id,
      )).length,
      1,
    );
    await expectLater(
      library.albumCandidatesPage(source.id, limit: 0),
      throwsA(isA<RustBridgeException>()),
    );
    expect(
      (await library.metadataPage(
        source.id,
        afterId: persisted.asset.id,
        limit: 1,
      )).single.metadata?.status,
      'parsed',
    );
    final expectedTitle = assets.first.observation.locator.endsWith('first.wav')
        ? 'First title'
        : 'Second title';
    expect(detailed.resolvedTrack.title, expectedTitle);
    expect(detailed.resolvedTrack.artists, ['Artist / Duo']);
    final artists = await library.artistsPage(source.id, limit: 1);
    expect(artists.single.name, 'Artist / Duo');
    expect(artists.single.trackCount, 2);
    expect(
      await library.artistsPage(source.id, afterName: artists.single.name),
      isEmpty,
    );
    final byArtist = await library.artistTracks(source.id, artists.single.name);
    expect(
      byArtist.map((entry) => entry.asset.id),
      assets.map((asset) => asset.id),
    );
    final artistSnapshot = await library.artistPlayback(
      source.id,
      artists.single.name,
    );
    expect(
      artistSnapshot.tracks.map((entry) => entry.asset.id),
      assets.map((asset) => asset.id),
    );
    expect(artistSnapshot.skipped, 0);
    expect((await library.artistPlayback(source.id, 'Artist')).tracks, isEmpty);
    expect(await library.artistTracks(source.id, 'Artist'), isEmpty);
    expect(
      (await library.artistTracks(
        source.id,
        artists.single.name,
        afterId: persisted.asset.id,
      )).single.asset.id,
      assets.last.id,
    );
    await expectLater(
      library.artistsPage(source.id, limit: 0),
      throwsA(isA<RustBridgeException>()),
    );

    expect(detailed.resolvedTrack.album, 'Local album');
    expect(detailed.resolvedTrack.durationMs, 1000);
    expect(detailed.resolvedTrack.toPluginJson()['duration'], 1);
    expect(detailed.source.audioInfo['sampleRate'], 8000);
    expect(detailed.source.audioInfo['metadataStatus'], 'parsed');
    expect(detailed.source.headers, isEmpty);
    expect(detailed.source.compatibilitySource, isNull);
    final original = await library.resolveAsset(assets.first.id);
    final originalBytes = await File.fromUri(original.uri).readAsBytes();
    expect(
      (await resolver.resolveOnce(tracks.first, 'master')).url,
      original.originalUri,
    );
    await _expectOriginalBytes(detailed.source, originalBytes);
    expect((await bridge.getLyric(tracks.first)).rawLrc, isEmpty);
    expect(await bridge.getMusicInfo(tracks.first), same(tracks.first));
    await expectLater(bridge.getMediaSource(tracks.first), throwsStateError);
    await expectLater(
      bridge.resolvePlayback(tracks.first, preferred: 'master'),
      throwsA(isA<RustBridgeException>()),
    );
    await expectLater(
      local.resolve(
        Track(
          providerId: Track.localProviderId,
          id: 'wrong',
          title: 'Wrong',
          raw: tracks.first.raw,
        ),
      ),
      throwsStateError,
    );

    final delayed = _DelayedResolver(library);
    final changing = QualityResolver(bridge, localResolver: delayed);
    final pending = changing.resolveDetailed(tracks.first);
    final rejected = expectLater(pending, throwsStateError);
    changing.localResolver = null;
    delayed.result.complete(
      LocalPlaybackMedia(
        track: detailed.resolvedTrack,
        source: detailed.source,
      ),
    );
    await rejected;

    // No owner bound: selecting local must not install an online replacement.
    await player.playQueue(tracks);
    expect(
      player.playbackError.value,
      contains('local_playback_library_not_open'),
    );
    expect(audio.installed, isEmpty);
    player.setLocalMediaResolver(local);
    final lyricFile = File(
      assets.first.observation.locator.replaceFirst(
        RegExp(r'\.[^.]+$'),
        '.lrc',
      ),
    );
    await lyricFile.writeAsString('[00:02.00]Local lyric');
    final localLyric = await bridge.getLyric(tracks.first);
    expect(localLyric.rawLrc, '[00:02.00]Local lyric');
    expect(localLyric.parsedLines, hasLength(1));
    expect(localLyric.systemLrc, contains('[00:02.00]Local lyric'));
    await lyricFile.writeAsString('[00:03.00]Changed lyric');
    expect(
      (await bridge.getLyric(tracks.first)).rawLrc,
      '[00:03.00]Changed lyric',
    );
    final stem = lyricFile.path.substring(0, lyricFile.path.length - 4);
    await File('$stem.yrc')
        .writeAsString('[1000,2000](1000,800,0)そ(1800,1200,0)ら');
    await File('$stem.translation.lrc').writeAsString('[00:01.00]天空');
    await File('$stem.romanization.yrc')
        .writeAsString('[1000,2000](1000,800,0)so (1800,1200,0)ra');
    final rich = await bridge.getLyric(tracks.first);
    final line = rich.parsedLines!.single;
    expect(line.text, 'そら');
    expect(line.hasWordByWord, isTrue);
    expect(line.words!.first.startTime, const Duration(seconds: 1));
    expect(line.words!.first.endTime, const Duration(milliseconds: 1800));
    expect(line.translation, '天空');
    expect(line.romanization, 'so ra');
    expect(line.romanizationWords, hasLength(2));
    expect(line.romanizationWords.last.endTime, const Duration(seconds: 3));
    expect(rich.translation, '[00:01.00]天空');
    expect(rich.romanization, contains('so '));
    expect(rich.downloadLrc, contains('天空'));
    await expectLater(
      local.resolveLyrics(
        Track(
          providerId: Track.localProviderId,
          id: 'wrong',
          title: 'Wrong',
          raw: tracks.first.raw,
        ),
      ),
      throwsStateError,
    );
    final lyricPending = Completer<LyricText>();
    bridge.localLyricLoader = (_) => lyricPending.future;
    final lateLyric = bridge.getLyric(tracks.first);
    final lateRejected = expectLater(lateLyric, throwsStateError);
    player.setLocalMediaResolver(local);
    lyricPending.complete(localLyric);
    await lateRejected;
    final playlist = await library.createPlaylist('Queue fixture');
    for (final asset in assets) {
      await library.setPlaylistTrack(
        playlist.id,
        trackId: asset.trackId,
        assetId: asset.id,
        present: true,
      );
    }
    final snapshot = await library.playlistPlayback(playlist.id);
    await player.playQueue(
      snapshot.tracks
          .map(
            (entry) => Track(
              providerId: Track.localProviderId,
              id: entry.asset.trackId,
              title: entry.metadata?.title ?? 'Unknown',
              artists: entry.metadata?.artists ?? const [],
              raw: {'assetId': entry.asset.id},
            ),
          )
          .toList(),
    );
    expect(player.playbackError.value, isNull);
    expect(player.currentTrack.value?.id, assets.first.trackId);
    expect(player.activeQualityNotifier.value, 'local');
    expect(player.currentTrack.value?.title, expectedTitle);
    expect(handler.mediaItem.value?.title, expectedTitle);
    expect(handler.mediaItem.value?.artist, 'Artist / Duo');
    expect(handler.mediaItem.value?.duration, const Duration(seconds: 1));
    expect(audio.plays, 1);
    final queueBeforeReorder = bridge.playbackQueue({'command': 'snapshot'});
    final firstEntry = (await library.playlistPage(playlist.id)).first;
    await library.movePlaylistTrack(
      playlist.id,
      trackId: firstEntry.track.asset.trackId,
      assetId: firstEntry.track.asset.id,
      expectedPosition: firstEntry.position,
      up: false,
    );
    expect(
      (await library.playlistPage(playlist.id)).first.track.asset.id,
      assets.last.id,
    );
    expect(bridge.playbackQueue({'command': 'snapshot'}), queueBeforeReorder);
    expect(audio.installed, hasLength(1));
    await library.deletePlaylist(playlist.id);
    // Adopt only valid legacy local identities; online/orphaned/corrupt rows
    // remain untouched. Playback and notification actions share native state.
    final legacyFavorite = tracks.first;
    for (final row in [
      {
        'provider_id': Track.localProviderId,
        'track_key': jsonEncode(['music', legacyFavorite.id]),
        'track_json': jsonEncode(legacyFavorite.toPluginJson()),
        'added_at': 1,
      },
      {
        'provider_id': Track.localProviderId,
        'track_key': 'orphan',
        'track_json': jsonEncode({'assetId': 'unknown'}),
        'added_at': 2,
      },
      {
        'provider_id': Track.localProviderId,
        'track_key': 'broken',
        'track_json': '{',
        'added_at': 3,
      },
      {
        'provider_id': 'online-fixture',
        'track_key': jsonEncode(['music', 7]),
        'track_json': jsonEncode({
          'providerId': 'online-fixture',
          'kind': 'music',
          'id': 7,
          'title': 'Online',
        }),
        'added_at': 4,
      },
    ]) {
      await db.database.insert('favorites', row);
    }
    final shared = LibraryService.instance;
    await shared.adoptLocalFavorites(library);
    await shared.adoptLocalFavorites(library);
    expect(await library.isFavorite(assets.first.trackId), isTrue);
    expect(await shared.isFavorite(legacyFavorite), isTrue);
    expect(await db.database.query('favorites'), hasLength(3));
    expect(
      await shared.isFavorite(
        Track(providerId: 'online-fixture', id: 7, title: 'Online'),
      ),
      isTrue,
    );
    await handler.customAction('toggleFavorite');
    expect(await library.isFavorite(assets.first.trackId), isFalse);
    expect(await shared.toggleFavorite(legacyFavorite), isTrue);
    expect(await shared.isFavorite(legacyFavorite), isTrue);
    expect(audio.plays, 1);
    expect(audio.installed, hasLength(1));
    await player.switchQuality('128k');
    expect(audio.installed, hasLength(1));
    await player.next();
    expect(player.currentTrack.value?.id, assets.last.trackId);
    expect(audio.installed, hasLength(2));
    expect(audio.plays, 2);
    final restored = Track.fromJson(
      tracks.first.toPluginJson(),
      providerId: Track.localProviderId,
    );
    await _expectOriginalBytes(await local.resolve(restored), originalBytes);
    await File.fromUri(original.uri).delete();
    await expectLater(
      bridge.getLyric(tracks.first),
      throwsA(isA<RustBridgeException>()),
    );
    await player.playAt(0);
    expect(
      player.playbackError.value,
      contains('local_library_asset_file_missing'),
    );
    expect(audio.installed, hasLength(2));
    expect(audio.audible, isFalse);
    expect(player.currentTrack.value?.id, assets.first.trackId);
    player.setLocalMediaResolver(null);
    await library.close();
    library = await LocalLibraryService.open(
      bridge: bridge,
      directory: temp.path,
    );
    final reopened = await library.metadataPage(source.id);
    expect(await library.isFavorite(assets.first.trackId), isTrue);
    expect(reopened, hasLength(2));
    expect(reopened.first.metadata?.title, expectedTitle);
    expect(
      reopened.every((entry) => entry.asset.metadataRevision == 1),
      isTrue,
    );
    // Listing saved tags needs no root binding; playback still does.
    await expectLater(
      library.resolveAsset(assets.last.id),
      throwsA(isA<RustBridgeException>()),
    );
    // Recreate cold state from durable queue, without opening a local page.
    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(
      prefs.getString(PlaybackStatePersistence.prefsKey)!,
    ) as Map<String, dynamic>;
    saved['index'] = 1;
    saved['positionMs'] = 42000;
    await prefs.setString(PlaybackStatePersistence.prefsKey, jsonEncode(saved));
    await prefs.setBool(PlayerService.autoPlayOnStartupKey, false);
    final attemptsBefore = preparations;
    await player.restoreFromPrefs();
    expect(player.currentTrack.value?.id, assets.last.trackId);
    expect(player.currentTrack.value?.raw['assetId'], assets.last.id);
    expect(player.queueNotifier.value.tracks, hasLength(2));
    expect(player.position, Duration.zero);
    // Silent restore opens a selected local library, but never prepares audio.
    // This fixture's initial opener is a no-op, so explicit play retries below.
    expect(preparations, attemptsBefore + 1);
    expect(audio.plays, 2);
    expect(audio.installed, hasLength(2));
    prepare = () async {
      throw StateError('local_rebind_failed');
    };
    await handler.play();
    expect(player.playbackError.value, contains('local_rebind_failed'));
    expect(audio.installed, hasLength(2));
    expect(player.queueNotifier.value.tracks, hasLength(2));
    prepare = () async {
      final latest = await library.source(source.id);
      await library.bindDirectoryImport(
        source: latest.id,
        generation: latest.generation,
        grantRef: 'fixture',
        directory: media.path,
      );
      player.setLocalMediaResolver(LocalMediaResolver(library));
    };
    await handler.play();
    expect(player.playbackError.value, isNull);
    expect(audio.plays, 3);
    expect(player.currentTrack.value?.id, assets.last.trackId);
    // A late reopen may bind the owner, but cannot revive a cleared selection.
    await player.stop();
    player.setLocalMediaResolver(null);
    // Leave the library unbound through silent restore so the play request,
    // rather than restoration, owns the delayed opening exercised below.
    prepare = () async {};
    await player.restoreFromPrefs();
    final attemptsBeforePendingPlay = preparations;
    final gate = Completer<void>();
    prepare = () async {
      await gate.future;
      player.setLocalMediaResolver(LocalMediaResolver(library));
    };
    final pendingPlay = handler.play();
    for (
      var i = 0;
      i < 100 && preparations < attemptsBeforePendingPlay + 1;
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(preparations, attemptsBeforePendingPlay + 1);
    await player.clearQueue();
    gate.complete();
    await pendingPlay;
    expect(audio.plays, 3);
    expect(player.currentTrack.value, isNull);
    // A contaminated local save must never install or autoplay a remote URL.
    final installedBefore = audio.installed.length;
    await prefs.setBool(PlayerService.autoPlayOnStartupKey, true);
    for (final queue in [
      [
        {
          'platform': 'online',
          'raw': {'id': 'remote'},
        },
      ],
      [
        ...saved['queue'] as List,
        {
          'platform': 'online',
          'raw': {'id': 'remote'},
        },
      ],
    ]) {
      await prefs.setString(
        PlaybackStatePersistence.prefsKey,
        jsonEncode({...saved, 'queue': queue}),
      );
      await player.restoreFromPrefs();
      await Future<void>.delayed(Duration.zero);
      expect(player.currentTrack.value, isNull);
      expect(player.queueNotifier.value.tracks, isEmpty);
      expect(audio.installed.length, installedBefore);
      expect(audio.plays, 3);
    }
    await prefs.setString(PlaybackStatePersistence.prefsKey, jsonEncode(saved));
    await player.restoreFromPrefs();
    for (var attempt = 0; attempt < 100 && audio.plays < 4; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(audio.plays, 4);
    final originalSource = await library.resolveAsset(assets.last.id);
    expect(
      await _readRange(audio.installed.last),
      (await File.fromUri(originalSource.uri).readAsBytes()).take(32),
    );
    expect(player.currentTrack.value?.id, assets.last.trackId);
    expect(player.playbackError.value, isNull);
    await player.stop();
    player.setLocalMediaResolver(null);
    prepare = () async {
      throw StateError('local_rebind_failed');
    };
    await player.restoreFromPrefs();
    for (
      var attempt = 0;
      attempt < 100 && player.playbackError.value == null;
      attempt++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(player.playbackError.value, contains('local_rebind_failed'));
    expect(audio.plays, 4);
    expect(audio.installed, hasLength(4));
    expect(player.currentTrack.value?.id, assets.last.trackId);
    expect(player.queueNotifier.value.tracks, hasLength(2));
  });
}
