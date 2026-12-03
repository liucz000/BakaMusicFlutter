import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/download/embedded_lyric_options.dart';
import 'package:baka_music/download/embedded_lyric_preferences.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_media_resolver.dart';
import 'package:baka_music/services/local_track_media_editor.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:just_audio/just_audio.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;
import 'support/local_tagged_flac.dart';
import 'support/v2_fixture.dart';

const _richSelectedLyrics =
    '<tt xmlns="http://www.w3.org/ns/ttml" '
    'xmlns:ttm="http://www.w3.org/ns/ttml#metadata"><body><div>'
    '<p begin="1s" end="4s" ttm:agent="v1">'
    '<span begin="1s" end="2s">Selected </span>'
    '<span begin="2s" end="4s">replacement lyric</span>'
    '<span ttm:role="x-translation">Main translation</span>'
    '<span ttm:role="x-roman"><span begin="1s" end="2s">Main </span>'
    '<span begin="2s" end="4s">romanization</span></span>'
    '<span ttm:role="x-bg" begin="1.5s" end="3.5s">'
    '<span begin="1.5s" end="2.5s">Background </span>'
    '<span begin="2.5s" end="3.5s">vocal</span>'
    '<span ttm:role="x-translation">Background translation</span>'
    '<span ttm:role="x-roman">Background romanization</span></span></p>'
    '<p begin="3s" end="5s" ttm:agent="v2">Duet reply'
    '<span ttm:role="x-translation">Duet translation</span>'
    '<span ttm:role="x-roman">Duet romanization</span></p>'
    '<p begin="6s" end="8s" ttm:agent="v1">Line timed ending'
    '<span ttm:role="x-translation">Ending translation</span>'
    '<span ttm:role="x-roman">Ending romanization</span></p>'
    '</div></body></tt>';

class EditingAudioPlayer extends ControlledAudioPlayer {
  int loads = 0;

  @override
  Future<Duration?> setAudioSource(
    AudioSource audioSource, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    loads++;
    source = audioSource;
    initial = initialPosition;
    return const Duration(seconds: 30);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'local media edits update original tags and survive library reopen',
    () async {
      SharedPreferences.setMockInitialValues({});
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('com.ryanheise.audio_session'),
            (_) async => null,
          );
      final bridge = await RustBridge.ensure({});
      await bridge.importPlugin(
        'local-media-editor-fixture.js',
        v2Fixture(
          id: 'fixture.localmediaeditor',
          capabilities: ['lyrics.get'],
          handlers: 'lyrics:{get:async ({entity})=>({rawLrc:entity.lyric})}',
        ),
      );
      final platform = bridge.pluginCatalog
          .singleWhere((plugin) => plugin.id == 'fixture.localmediaeditor')
          .id;
      addTearDown(() => bridge.removePlugin(platform));
      final directory = await Directory.systemTemp.createTemp(
        'baka-media-editor-',
      );
      addTearDown(() => directory.delete(recursive: true));
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      await databaseFactory.setDatabasesPath(directory.path);
      await LibraryService.open();
      addTearDown(() async => (await LibraryDb.open()).database.close());
      final originals = await Directory('${directory.path}/originals').create();
      final original = File('${originals.path}/target.flac');
      await original.writeAsBytes(await localTaggedFlac());
      final sibling = File('${originals.path}/target.lrc');
      const oldLyrics = '[00:01.00]Old sibling lyric';
      await sibling.writeAsString(oldLyrics);
      final otherFile = File('${originals.path}/other.flac');
      await otherFile.writeAsBytes(await localTaggedFlac());
      final otherBytes = await otherFile.readAsBytes();
      final nativeDirectory = await Directory('${directory.path}/native')
          .create();
      var library = await LocalLibraryService.open(
        bridge: bridge,
        directory: nativeDirectory.path,
      );
      var playerInitialized = false;
      addTearDown(() async {
        if (playerInitialized) {
          PlayerService.instance.setLocalMediaResolver(null);
        }
        await library.close();
      });
      var source = await library.registerSource(
        label: 'Originals',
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
        directory: originals.path,
      );
      final scan = await library.startDirectoryImport(
        source: source.id,
        directory: root,
      );
      var sequence = '0';
      while (true) {
        final step = await library.stepDirectoryImport(
          scan,
          sequence: sequence,
        );
        sequence = step.nextSequence;
        if (step.complete) break;
      }
      await library.releaseDirectoryImport(scan);
      final assets = await library.page(source.id);
      final asset = assets.singleWhere(
        (item) => item.observation.locator.endsWith('target.flac'),
      );
      final other = LocalMediaResolver.track(
        assets.singleWhere((item) => item.id != asset.id),
        title: 'Other song',
      );
      final resolver = LocalMediaResolver(library);
      final before = await library.resolveAsset(asset.id);
      final target = Track(
        providerId: Track.localProviderId,
        id: asset.trackId,
        title: before.metadata.title ?? 'Fallback',
        artists: before.metadata.artists,
        album: before.metadata.album,
        durationMs: before.metadata.durationMs,
        artwork: before.artwork,
        raw: {'assetId': asset.id},
      );
      expect(
        await File.fromUri(Uri.parse(before.originalUri))
            .resolveSymbolicLinks(),
        await original.resolveSymbolicLinks(),
      );
      expect(
        (await resolver.resolveLyrics(target)).rawLrc,
        contains('Old sibling'),
      );
      final audio = EditingAudioPlayer();
      audio.loaded.complete(const Duration(seconds: 1));
      PlayerService.init(BakaAudioHandler(audioPlayer: audio), bridge);
      playerInitialized = true;
      final player = PlayerService.instance;
      player.setLocalMediaResolver(resolver);

      Future<void> restoreQueue(int index, {int positionMs = 0}) async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          'player.state.v1',
          jsonEncode({
            'queue': [
              for (final track in [other, target])
                {'platform': track.providerId, 'raw': track.toPluginJson()},
            ],
            'index': index,
            'loopMode': 'all',
            'shuffle': false,
            'positionMs': positionMs,
          }),
        );
        await player.restoreFromPrefs();
        // Artwork restore is intentionally asynchronous; let the real read finish.
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }

      await restoreQueue(0);
      Track lyricSource(String lyric, String id) => Track(
        providerId: platform,
        id: id,
        title: 'Remote lyric',
        raw: {'lyric': lyric},
      );
      final editor = LocalTrackMediaEditor(library, bridge, player);
      final originalBytes = await original.readAsBytes();
      final queueBefore = player.queueNotifier.value.tracks
          .map((track) => track.toPluginJson())
          .toList();
      await expectLater(
        editor.applyLyrics(target, lyricSource('', 'empty')),
        throwsStateError,
      );
      final png = await File(
        'rust/crates/baka-ffi/tests/tag_fixtures/cover.png',
      ).readAsBytes();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        if (request.uri.path == '/cover.png') {
          request.response.headers.contentType = ContentType('image', 'png');
          request.response.add(png);
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      });
      final base = 'http://127.0.0.1:${server.port}';
      await expectLater(
        editor.applyCover(target, '$base/missing'),
        throwsA(isA<HttpException>()),
      );
      expect(await original.readAsBytes(), originalBytes);
      expect(
        player.queueNotifier.value.tracks.map((track) => track.toPluginJson()),
        queueBefore,
      );
      expect(player.currentTrack.value!.id, other.id);

      final selected = lyricSource(_richSelectedLyrics, 'selected');
      final online = await bridge.getLyric(selected);
      final expectedLines = online.nativeLines!;
      expect(expectedLines, hasLength(4));
      expect(expectedLines.where((line) => line['isBG'] == true), hasLength(1));
      expect(expectedLines.where((line) => line['isDuet'] == true), isNotEmpty);
      expect(expectedLines.first['translation'], 'Main translation');
      expect(expectedLines.first['romanization'], 'Main romanization');
      expect(expectedLines.first['hasRomanizationWordTimeline'], isTrue);
      expect(expectedLines.first['words'], hasLength(2));
      expect(expectedLines.last['hasWordTimeline'], isFalse);
      final lyricPrefs = await SharedPreferences.getInstance();
      // The editor shares download settings even without an open download
      // service, and each manual write observes the latest saved policy.
      await editor.applyLyrics(target, selected);
      var embedded = utf8.decode(
        await original.readAsBytes(),
        allowMalformed: true,
      );
      expect(embedded, contains('[00:01.000]'));
      expect(embedded, isNot(contains('<tt ')));
      for (final format in [
        EmbeddedLyricFormat.ttml,
        EmbeddedLyricFormat.complexTtml,
      ]) {
        await lyricPrefs.setString(
          EmbeddedLyricPreferences.key,
          jsonEncode(EmbeddedLyricOptions(format: format).toJson()),
        );
        await editor.applyLyrics(target, selected);
        embedded = utf8.decode(
          await original.readAsBytes(),
          allowMalformed: true,
        );
        expect(embedded, contains('<tt '));
        expect(embedded, contains('ttm:role="x-bg"'));
      }
      await player.updateLyricSource(target, selected);
      await editor.applyLyrics(target, selected);
      expect(await original.readAsBytes(), isNot(originalBytes));
      expect(
        (await library.resolveLyrics(asset.id))['lyrics']['rawLrc'],
        contains('replacement lyric'),
      );
      expect(
        (await bridge.getLyric(target)).rawLrc,
        contains('replacement lyric'),
      );
      expect(
        (await library.resolveLyrics(asset.id))['lyrics']['parsedLines'],
        expectedLines,
        reason: 'Read the embedded original, preserving secondary/vocal roles',
      );
      final resolvedLyrics = await resolver.resolveLyrics(target);
      expect(
        resolvedLyrics.parsedLines!.map((line) => line.text),
        online.parsedLines!.map((line) => line.text),
      );
      expect(player.currentTrack.value!.id, other.id);
      expect(player.queueNotifier.value.tracks.map((track) => track.id), [
        other.id,
        target.id,
      ]);
      final prefs = await SharedPreferences.getInstance();
      expect(
        jsonDecode(prefs.getString('player.state.v1')!)['lyricSources'],
        isEmpty,
      );
      expect(await sibling.readAsString(), oldLyrics);

      await restoreQueue(1);
      await editor.applyCover(target, '$base/cover.png');
      expect(
        latin1.decode(await original.readAsBytes()),
        contains(latin1.decode(png)),
      );
      final artwork = await library.resolveArtwork(asset.id);
      expect(artwork, isNotNull);
      expect(await File.fromUri(Uri.parse(artwork!)).readAsBytes(), png);
      expect(player.currentTrack.value!.artwork, artwork);
      expect(player.currentTrack.value!.id, target.id);
      expect(await otherFile.readAsBytes(), otherBytes);
      expect(
        [audio.plays, audio.pauses, audio.seeks, audio.stops],
        [0, 0, 0, 0],
      );

      player.setLocalMediaResolver(null);
      await library.close();
      library = await LocalLibraryService.open(
        bridge: bridge,
        directory: nativeDirectory.path,
      );
      source = await library.source(source.id);
      await library.bindDirectoryImport(
        source: source.id,
        generation: source.generation,
        grantRef: 'fixture',
        directory: originals.path,
      );
      player.setLocalMediaResolver(LocalMediaResolver(library));
      final reopened = await library.resolveAsset(asset.id);
      expect(reopened.originalUri, before.originalUri);
      expect(reopened.metadata.title, before.metadata.title);
      expect(reopened.metadata.artists, before.metadata.artists);
      expect(reopened.metadata.album, before.metadata.album);
      expect(reopened.metadata.albumArtists, before.metadata.albumArtists);
      expect(reopened.metadata.durationMs, before.metadata.durationMs);
      expect(reopened.metadata.sampleRate, before.metadata.sampleRate);
      expect(reopened.metadata.bitDepth, before.metadata.bitDepth);
      expect(
        (await LocalMediaResolver(library).resolveLyrics(target)).rawLrc,
        contains('replacement lyric'),
      );
      expect(
        (await library.resolveLyrics(asset.id))['lyrics']['parsedLines'],
        expectedLines,
        reason: 'Reopened library must prefer semantic embedded tags over LRC',
      );
      expect(await sibling.readAsString(), oldLyrics);
      expect(
        await File.fromUri(Uri.parse((await library.resolveArtwork(asset.id))!))
            .readAsBytes(),
        png,
      );

      // Provider edits must release decoder reads and restore paused position.
      await restoreQueue(1, positionMs: 1700);
      await player.stop(resumePosition: const Duration(milliseconds: 1700));
      var mutated = false;
      await player.withLocalOriginalMutation(target, () async {
        expect(audio.stops, 2);
        expect(audio.loads, 0);
        mutated = true;
      });
      expect(mutated, isTrue);
      expect(audio.loads, 1);
      expect(audio.initial, const Duration(milliseconds: 1700));
      expect(audio.plays, 0);
      expect(player.currentTrack.value!.id, target.id);

      final writeFailure = StateError('fixture write failure');
      await expectLater(
        player.withLocalOriginalMutation(
          target,
          () async => throw writeFailure,
        ),
        throwsA(same(writeFailure)),
      );
      expect(audio.loads, 2);
      expect(player.currentTrack.value!.id, target.id);

      // A selection made during the write owns subsequent playback.
      await player.withLocalOriginalMutation(target, () => player.playAt(0));
      expect(player.currentTrack.value!.id, other.id);
      expect(audio.loads, 3);

      final writing = Completer<void>();
      final finishWrite = Completer<void>();
      final mutation = player.withLocalOriginalMutation(target, () async {
        writing.complete();
        await finishWrite.future;
      });
      await writing.future;
      final selection = player.playAt(1);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(audio.loads, 3, reason: 'Target resolution waits for its write');
      finishWrite.complete();
      await Future.wait([mutation, selection]);
      expect(audio.loads, 4);
      expect(player.currentTrack.value!.id, target.id);
      final playsBefore = audio.plays;
      await player.withLocalOriginalMutation(target, () async {});
      expect(audio.loads, 5);
      expect(audio.plays, playsBefore + 1);
      await player.withLocalOriginalMutation(target, player.handler.pause);
      expect(audio.loads, 6);
      expect(
        audio.plays,
        playsBefore + 1,
        reason: 'A pause during the write must survive restoration',
      );
      await player.handler.stop();
    },
  );
}
