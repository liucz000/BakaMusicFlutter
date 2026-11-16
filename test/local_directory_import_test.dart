import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'copied audio stays unique through real worker rescans and source removal',
    () async {
      SharedPreferences.setMockInitialValues({});
      final storage = await Directory.systemTemp.createTemp('baka-copy-db-');
      final media = await Directory.systemTemp.createTemp('baka-copy-media-');
      final library = await LocalLibraryService.open(
        bridge: await RustBridge.ensureCore(),
        directory: storage.path,
      );
      addTearDown(() async {
        await library.close();
        await media.delete(recursive: true);
        await storage.delete(recursive: true);
      });
      final audio = await File(
        'rust/crates/baka-ffi/tests/tag_fixtures/tone.flac',
      ).readAsBytes();
      const grant = 'ios-music-copies-v1';
      var source = await library.registerSource(
        label: 'Copies',
        kind: LocalSourceKind.directory,
        grantRef: grant,
      );
      Future<void> scan() async {
        source = await library.setSourceAvailability(
          source: source.id,
          generation: source.generation,
          availability: LocalSourceAvailability.available,
        );
        final root = await library.bindDirectoryImport(
          source: source.id,
          generation: source.generation,
          grantRef: grant,
          directory: media.path,
        );
        final session = await library.startDirectoryImport(
          source: source.id,
          directory: root,
        );
        var sequence = '0';
        for (var i = 0; i < 100; i++) {
          final step = await library.stepDirectoryImport(
            session,
            sequence: sequence,
            budget: 1,
          );
          sequence = step.nextSequence;
          if (step.complete) {
            await library.releaseDirectoryImport(session);
            expect(await library.page(source.id), hasLength(1));
            source = await library.source(source.id);
            return;
          }
        }
        fail('copy scan did not finish');
      }

      String? assetId;
      for (var batch = 0; batch < 3; batch++) {
        final directory = await Directory('${media.path}/batch-$batch')
            .create();
        await File('${directory.path}/renamed-$batch.flac').writeAsBytes(audio);
        await scan();
        final asset = (await library.page(source.id)).single;
        assetId ??= asset.id;
        expect(asset.id, assetId);
        expect(
          (await library.resolveAsset(asset.id)).metadata.status,
          'parsed',
        );
      }
      await library.removeSource(source.id);
      source = await library.registerSource(
        label: 'Copies',
        kind: LocalSourceKind.directory,
        grantRef: grant,
      );
      await scan();
      expect(
        await File('${media.path}/batch-0/renamed-0.flac').readAsBytes(),
        audio,
      );
    },
  );
  test(
    'real directory imports through worker isolate with lifecycle barriers',
    () async {
      SharedPreferences.setMockInitialValues({});
      final storage = await Directory.systemTemp.createTemp('baka-dir-db-');
      final media = await Directory.systemTemp.createTemp('baka-dir-media-');
      final bridge = await RustBridge.ensureCore();
      var library = await LocalLibraryService.open(
        bridge: bridge,
        directory: storage.path,
      );
      addTearDown(() async {
        await library.close();
        await media.delete(recursive: true);
        await storage.delete(recursive: true);
      });
      final audio = await File(
        'rust/crates/baka-ffi/tests/tag_fixtures/tone.flac',
      ).readAsBytes();
      await File('${media.path}/短曲.FLAC').writeAsBytes(audio);
      await File('${media.path}/fake.mp3').writeAsString('not music');
      await File('${media.path}/empty.wav').writeAsBytes([]);
      await File('${media.path}/header.flac')
          .writeAsBytes([0x66, 0x4c, 0x61, 0x43]);
      await File('${media.path}/.hidden.flac').writeAsBytes(audio);
      await File('${media.path}/cover.png').writeAsBytes([0]);
      final source = await library.registerSource(
        label: 'Selected directory',
        kind: LocalSourceKind.directory,
        grantRef: 'fixture-reference',
      );
      await expectLater(
        library.startDirectoryImport(source: source.id, directory: media.path),
        throwsA(isA<RustBridgeException>()),
      );
      await library.setSourceAvailability(
        source: source.id,
        generation: source.generation,
        availability: LocalSourceAvailability.available,
      );
      var boundDirectory = await library.bindDirectoryImport(
        source: source.id,
        generation: (await library.source(source.id)).generation,
        grantRef: 'fixture-reference',
        directory: media.path,
      );
      final session = await library.startDirectoryImport(
        source: source.id,
        directory: boundDirectory,
      );
      await expectLater(
        library.startDirectoryImport(
          source: source.id,
          directory: boundDirectory,
        ),
        throwsA(isA<RustBridgeException>()),
      );
      await library.pauseDirectoryImport(session);
      await expectLater(
        library.stepDirectoryImport(session, sequence: '0'),
        throwsA(isA<RustBridgeException>()),
      );
      expect(await library.page(source.id), isEmpty);
      await library.resumeDirectoryImport(session);
      var examined = 0;
      var accepted = 0;
      var skipped = 0;
      var sequence = "0";
      for (var i = 0; i < 10; i++) {
        final step = await library.stepDirectoryImport(
          session,
          sequence: sequence,
          budget: 1,
        );
        final replay = await library.stepDirectoryImport(
          session,
          sequence: sequence,
          budget: 1,
        );
        expect(replay.nextSequence, step.nextSequence);
        expect(replay.imported, step.imported);
        expect(replay.complete, step.complete);
        sequence = step.nextSequence;
        examined += step.examined;
        accepted += step.imported;
        skipped += step.skipped;
        if (step.complete) break;
      }
      expect(examined, 6);
      expect(accepted, 1);
      expect(skipped, 5);
      expect(
        (await library.progress(source.id)).state,
        LocalScanState.complete,
      );
      final imported = (await library.page(source.id)).single;
      expect(imported.observation.size, audio.length);
      expect(imported.observation.locator, endsWith('短曲.FLAC'));
      final resolved = await library.resolveAsset(imported.id);
      expect(resolved.assetId, imported.id);
      expect(resolved.trackId, imported.trackId);
      expect(resolved.sourceId, source.id);
      expect(resolved.uri.scheme, 'file');
      expect(resolved.metadata.status, 'parsed');
      expect(resolved.metadataPersistence, 'stored');
      final unparsed = (await library.metadataPage(source.id)).single;
      expect(unparsed.metadata, isNotNull);
      expect(unparsed.stale, isFalse);
      expect(resolved.metadata.durationMs, greaterThan(0));
      expect(await File.fromUri(resolved.uri).readAsBytes(), audio);
      await expectLater(
        library.resolveAsset('unknown'),
        throwsA(isA<RustBridgeException>()),
      );
      await library.releaseDirectoryImport(session);
      final cancelled = await library.startDirectoryImport(
        source: source.id,
        directory: boundDirectory,
      );
      await expectLater(
        library.stepDirectoryImport(session, sequence: '0'),
        throwsA(isA<RustBridgeException>()),
      );
      await library.cancelDirectoryImport(cancelled);
      await expectLater(
        library.stepDirectoryImport(cancelled, sequence: '0'),
        throwsA(isA<RustBridgeException>()),
      );
      await library.releaseDirectoryImport(cancelled);
      expect((await library.page(source.id)).single.id, imported.id);
      expect((await library.page(source.id)).single.available, isTrue);
      final pending = await library.startDirectoryImport(
        source: source.id,
        directory: boundDirectory,
      );
      final step = library.stepDirectoryImport(
        pending,
        sequence: '0',
        budget: 1,
      );
      final close = library.close();
      await expectLater(
        library.stepDirectoryImport(pending, sequence: '0'),
        throwsStateError,
      );
      await step;
      await close;
      library = await LocalLibraryService.open(
        bridge: bridge,
        directory: storage.path,
      );
      await expectLater(
        library.stepDirectoryImport(pending, sequence: '0'),
        throwsStateError,
      );
      await expectLater(
        library.resolveAsset(imported.id),
        throwsA(isA<RustBridgeException>()),
      );
      boundDirectory = await library.bindDirectoryImport(
        source: source.id,
        generation: (await library.source(source.id)).generation,
        grantRef: 'fixture-reference',
        directory: media.path,
      );
      final restarted = await library.startDirectoryImport(
        source: source.id,
        directory: boundDirectory,
      );
      expect(restarted.generation, isNot(pending.generation));
      await library.cancelDirectoryImport(restarted);
      await library.releaseDirectoryImport(restarted);
      expect((await library.page(source.id)).single.trackId, imported.trackId);

      // Rescan is a directory synchronization: publish additions and remove
      // deleted originals from browsing and collection membership together.
      await library.setFavorite(
        trackId: imported.trackId,
        assetId: imported.id,
        favorite: true,
      );
      await File.fromUri(resolved.uri).delete();
      await File('${media.path}/added.flac').writeAsBytes(audio);
      final favoritesRevision = LocalLibraryService.favoritesRevision.value;
      final playlistsRevision = LocalLibraryService.playlistsRevision.value;
      final synchronized = await library.startDirectoryImport(
        source: source.id,
        directory: boundDirectory,
      );
      sequence = '0';
      while (true) {
        final step = await library.stepDirectoryImport(
          synchronized,
          sequence: sequence,
          budget: 1,
        );
        sequence = step.nextSequence;
        if (step.complete) break;
      }
      await library.releaseDirectoryImport(synchronized);
      final current = (await library.metadataPage(source.id)).single;
      expect(current.asset.observation.locator, endsWith('added.flac'));
      expect(current.metadata, isNotNull);
      expect(current.asset.available, isTrue);
      expect(await library.isFavorite(imported.trackId), isFalse);
      expect(
        LocalLibraryService.favoritesRevision.value,
        greaterThan(favoritesRevision),
      );
      expect(
        LocalLibraryService.playlistsRevision.value,
        greaterThan(playlistsRevision),
      );
      expect(await File('${media.path}/cover.png').readAsBytes(), [0]);
      await expectLater(
        library.asset(imported.id),
        throwsA(isA<RustBridgeException>()),
      );
    },
  );
}
