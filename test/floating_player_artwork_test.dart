import 'dart:async';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/widgets/floating_player.dart';
import 'package:baka_music/widgets/track_artwork.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class SelectionResolver extends QualityResolver {
  SelectionResolver(super.bridge);
  final pending = <String, Completer<ResolvedMedia>>{};
  @override
  Future<ResolvedMedia> resolveDetailed(
    Track track, {
    String? preferred,
    int? token,
    bool fresh = false,
    bool fallback = true,
    bool softwareFlac = false,
  }) => pending
      .putIfAbsent(track.id.toString(), Completer<ResolvedMedia>.new)
      .future;
}

class PlaybackSink extends AudioPlayer {
  bool audible = false;
  @override
  bool get playing => audible;
  @override
  ProcessingState get processingState => ProcessingState.ready;
  @override
  Future<void> pause() async => audible = false;
  @override
  Future<void> stop() async => audible = false;
  @override
  Future<void> play() async => audible = true;
  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async => const Duration(seconds: 60);
}

Track localTrack(String id, {String? artwork}) => Track(
  providerId: Track.localProviderId,
  id: id,
  title: id,
  artwork: artwork,
  raw: {'assetId': id},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SelectionResolver resolver;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp(
      'baka-floating-artwork-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final db = await LibraryDb.open();
    addTearDown(() async {
      await db.database.close();
      await directory.delete(recursive: true);
    });
    final bridge = await RustBridge.ensure({});
    resolver = SelectionResolver(bridge);
    final handler = BakaAudioHandler(audioPlayer: PlaybackSink());
    PlayerService.init(handler, bridge, resolver: resolver);
    addTearDown(handler.player.dispose);
  });

  for (final outcome in [
    'same',
    'different',
    'none',
    'failure',
    'superseded',
  ]) {
    testWidgets(
      'local floating artwork survives pending selection then handles $outcome',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final player = PlayerService.instance;
        final file = File('rust/crates/baka-ffi/tests/tag_fixtures/cover.png')
            .absolute;
        final cover = file.uri.toString();
        final changedFile = File('assets/branding/logo.png').absolute;
        final changedCover = changedFile.uri.toString();
        player.currentTrack.value = localTrack('old-$outcome', artwork: cover);
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: const MaterialApp(
              home: Scaffold(body: SizedBox(key: ValueKey('artwork-host'))),
            ),
          ),
        );
        await tester.runAsync(
          () => precacheImage(
            ResizeImage.resizeIfNeeded(
              52,
              null,
              LocalArtworkFileImage(File.fromUri(file.uri)),
            ),
            tester.element(find.byKey(const ValueKey('artwork-host'))),
          ),
        );
        await tester.runAsync(
          () => precacheImage(
            ResizeImage.resizeIfNeeded(
              52,
              null,
              LocalArtworkFileImage(File.fromUri(changedFile.uri)),
            ),
            tester.element(find.byKey(const ValueKey('artwork-host'))),
          ),
        );
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(home: Scaffold(body: const FloatingPlayer())),
          ),
        );
        await tester.pumpAndSettle();
        final imageElement = tester.element(find.byType(Image));
        final decoded = tester.widget<RawImage>(find.byType(RawImage)).image;
        expect(decoded, isNotNull);
        final anchor = tester.state(find.byType(DraggablePlayerAnchor));
        var next = localTrack('next-$outcome');
        late Future<void> playback;
        await tester.runAsync(() async {
          playback = player.playQueue([next]);
          await Future<void>.delayed(const Duration(milliseconds: 10));
        });
        for (
          var attempt = 0;
          attempt < 100 && !resolver.pending.containsKey(next.id);
          attempt++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
        }
        expect(
          resolver.pending.containsKey(next.id),
          isTrue,
          reason: player.playbackError.value,
        );
        var result = resolver.pending[next.id]!;
        await tester.pump();
        if (outcome == 'superseded') {
          final oldResult = result;
          final oldPlayback = playback;
          final oldTrack = next;
          next = localTrack('latest-$outcome');
          await tester.runAsync(() async {
            playback = player.playQueue([next]);
            await Future<void>.delayed(const Duration(milliseconds: 10));
          });
          for (
            var attempt = 0;
            attempt < 100 && !resolver.pending.containsKey(next.id);
            attempt++
          ) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await tester.pump();
          }
          oldResult.complete(
            ResolvedMedia(
              requestedTrack: oldTrack,
              resolvedTrack: oldTrack,
              source: MediaSource(url: 'file:///old.flac'),
              quality: 'local',
            ),
          );
          await tester.runAsync(() => oldPlayback);
          await tester.pump();
          expect(player.localArtworkPending.value, isTrue);
          result = resolver.pending[next.id]!;
        }
        try {
          expect(player.currentTrack.value!.id, next.id);
          expect(player.localArtworkPending.value, isTrue);
          expect(
            tester.widget<TrackArtwork>(find.byType(TrackArtwork)).url,
            cover,
          );
          expect(tester.element(find.byType(Image)), same(imageElement));
          expect(
            tester.widget<RawImage>(find.byType(RawImage)).image,
            same(decoded),
          );
          expect(
            tester.state(find.byType(DraggablePlayerAnchor)),
            same(anchor),
          );
          await tester.pump(const Duration(milliseconds: 100));
          expect(
            tester.widget<RawImage>(find.byType(RawImage)).image,
            same(decoded),
          );
        } finally {
          if (outcome == 'failure') {
            result.completeError(StateError('local_source_unavailable'));
          } else {
            result.complete(
              ResolvedMedia(
                requestedTrack: next,
                resolvedTrack: localTrack(
                  next.id.toString(),
                  artwork: outcome == 'same' || outcome == 'superseded'
                      ? cover
                      : outcome == 'different'
                      ? changedCover
                      : null,
                ),
                source: MediaSource(url: 'file:///fixture.flac'),
                quality: 'local',
              ),
            );
          }
          await tester.runAsync(() => playback);
        }
        await tester.pumpAndSettle();
        expect(player.localArtworkPending.value, isFalse);
        if (outcome == 'same' || outcome == 'superseded') {
          expect(tester.element(find.byType(Image)), same(imageElement));
          expect(
            tester.widget<RawImage>(find.byType(RawImage)).image,
            same(decoded),
          );
        } else if (outcome == 'different') {
          expect(
            tester.widget<TrackArtwork>(find.byType(TrackArtwork)).url,
            changedCover,
          );
          expect(
            tester.widget<RawImage>(find.byType(RawImage)).image,
            isNot(same(decoded)),
          );
        } else {
          expect(
            tester.widget<TrackArtwork>(find.byType(TrackArtwork)).url,
            isNull,
          );
          expect(find.byType(Image), findsNothing);
        }
        expect(tester.state(find.byType(DraggablePlayerAnchor)), same(anchor));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        player.currentTrack.value = null;
      },
    );
  }

  testWidgets(
    'online artwork follows selection without retaining local artwork',
    (tester) async {
      final player = PlayerService.instance;
      final cover = File('rust/crates/baka-ffi/tests/tag_fixtures/cover.png')
          .absolute
          .uri
          .toString();
      player.currentTrack.value = localTrack(
        'local-before-online',
        artwork: cover,
      );
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(home: Scaffold(body: const FloatingPlayer())),
        ),
      );
      await tester.runAsync(() async {
        player.localArtworkPending.value = true;
        player.currentTrack.value = Track(
          providerId: 'online',
          id: 'online',
          title: 'Online without cover',
        );
      });
      await tester.pump();
      expect(
        tester.widget<TrackArtwork>(find.byType(TrackArtwork)).url,
        isNull,
      );
      await tester.runAsync(() async {
        player.currentTrack.value = Track(
          providerId: 'online',
          id: 'online',
          title: 'Online with cover',
          artwork: cover,
        );
      });
      await tester.pump();
      expect(tester.widget<TrackArtwork>(find.byType(TrackArtwork)).url, cover);
      await tester.pumpWidget(const SizedBox.shrink());
      player.localArtworkPending.value = false;
      player.currentTrack.value = null;
    },
  );
}
