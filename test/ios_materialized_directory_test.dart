import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/ios_music_directory.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'iOS placeholder rescan preserves real native collections and recovers',
    () async {
      final storage = await Directory.systemTemp.createTemp(
        'baka-ios-scan-db-',
      );
      final media = await Directory.systemTemp.createTemp(
        'baka-ios-scan-media-',
      );
      final library = await LocalLibraryService.open(
        bridge: await RustBridge.ensureCore(),
        directory: storage.path,
      );
      addTearDown(() async {
        await library.close();
        await media.delete(recursive: true);
        await storage.delete(recursive: true);
      });
      final fixture = await File(
        'rust/crates/baka-ffi/tests/tag_fixtures/tone.flac',
      ).readAsBytes();
      final original = File('${media.path}/song.flac');
      await original.writeAsBytes(fixture);
      final source = await library.registerSource(
        label: 'Files',
        kind: LocalSourceKind.directory,
        grantRef:
            '${IosMusicDirectory.prefix}00000000-0000-0000-0000-000000000001',
      );
      final available = await library.setSourceAvailability(
        source: source.id,
        generation: source.generation,
        availability: LocalSourceAvailability.available,
      );
      final root = await library.bindDirectoryImport(
        source: source.id,
        generation: available.generation,
        grantRef: source.grantRef!,
        directory: media.path,
      );
      Future<void> completeScan() async {
        final scan = await library.startDirectoryImport(
          source: source.id,
          directory: root,
        );
        try {
          var sequence = '0';
          var complete = false;
          for (var i = 0; i < 20; i++) {
            final step = await library.stepDirectoryImport(
              scan,
              sequence: sequence,
              budget: 1,
            );
            sequence = step.nextSequence;
            if (step.complete) {
              complete = true;
              break;
            }
          }
          expect(complete, isTrue);
        } finally {
          await library.releaseDirectoryImport(scan);
        }
      }

      await completeScan();
      final asset = (await library.page(source.id)).single;
      await library.setFavorite(
        trackId: asset.trackId,
        assetId: asset.id,
        favorite: true,
      );
      final playlist = await library.createPlaylistWithTrack(
        'Keep',
        trackId: asset.trackId,
        assetId: asset.id,
      );
      final placeholder = await original.rename(
        '${media.path}/.song.flac.icloud',
      );
      final failed = await library.startDirectoryImport(
        source: source.id,
        directory: root,
      );
      await expectLater(
        library.stepDirectoryImport(failed, sequence: '0', budget: 1),
        throwsA(
          isA<RustBridgeException>().having(
            (error) => error.message,
            'message',
            contains('local_library_directory_io'),
          ),
        ),
      );
      await library.releaseDirectoryImport(failed);
      final kept = (await library.page(source.id)).single;
      expect(kept.id, asset.id);
      expect(kept.available, isTrue);
      expect((await library.progress(source.id)).state, LocalScanState.failed);
      expect(await library.favoriteCount(), 1);
      expect((await library.playlist(playlist.id)).trackCount, 1);
      expect(await placeholder.readAsBytes(), fixture);
      await placeholder.rename(original.path);
      await completeScan();
      expect((await library.page(source.id)).single.id, asset.id);
      expect(await library.favoriteCount(), 1);
      expect(await original.readAsBytes(), fixture);
    },
  );
}
