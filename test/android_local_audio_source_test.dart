import 'dart:io';
import 'dart:typed_data';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/android_local_directory.dart';
import 'package:baka_music/services/local_media_resolver.dart';
import 'package:baka_music/services/local_music_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_music_session_test.dart' show complete;

// Valid one-second PCM file; this checks indexing/resolution, not a device decoder.
Uint8List wave() {
  final bytes = Uint8List(44 + 16000);
  final data = ByteData.sublistView(bytes);
  void text(int offset, String value) =>
      bytes.setRange(offset, offset + value.length, value.codeUnits);
  text(0, 'RIFF');
  data.setUint32(4, bytes.length - 8, Endian.little);
  text(8, 'WAVE');
  text(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little);
  data.setUint32(24, 8000, Endian.little);
  data.setUint32(28, 16000, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  text(36, 'data');
  data.setUint32(40, 16000, Endian.little);
  return bytes;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'directory indexing and restart resolve the original audio without copies',
    () async {
      SharedPreferences.setMockInitialValues({});
      final temp = await Directory.systemTemp.createTemp(
        'baka-original-audio-',
      );
      final source = await Directory('${temp.path}/source').create();
      final support = await Directory('${temp.path}/app').create();
      final original = File('${source.path}/original.wav');
      final bytes = wave();
      await original.writeAsBytes(bytes);
      final bridge = await RustBridge.ensureCore();
      var session = await LocalMusicSession.open(
        bridge: bridge,
        directory: support.path,
      );
      addTearDown(() async {
        await session.close();
        session.dispose();
        await temp.delete(recursive: true);
      });
      final grant = '${AndroidLocalDirectory.prefix}${source.path}';
      Future<void> scan() async {
        await session.importDirectory(
          label: 'Source',
          grantRef: grant,
          directory: source.path,
        );
        await complete(session);
      }

      await scan();
      final id = session.selected!.id;
      final folder = (await session.library.foldersPage(id)).single;
      final entry = (await session.library.folderTracks(
        id,
        folder.directoryId,
      )).single;
      final track = LocalMediaResolver.track(entry.asset, title: 'Original');
      await session.library.setFavorite(
        trackId: entry.asset.trackId,
        assetId: entry.asset.id,
        favorite: true,
      );
      Future<void> verifyOriginal() async {
        final resolved = await session.resolver.resolveDetailed(track);
        expect(
          await FileSystemEntity.identical(
            File.fromUri(Uri.parse(resolved.source.url)).path,
            original.path,
          ),
          isTrue,
        );
        expect(await original.readAsBytes(), bytes);
        final stored = await support.list(recursive: true).toList();
        expect(
          stored.whereType<File>().where((file) => file.path.endsWith('.wav')),
          isEmpty,
        );
        expect(
          await Directory('${support.path}/local_music_imports').exists(),
          isFalse,
        );
      }

      await verifyOriginal();
      await scan();
      expect(session.selected!.id, id);
      final rescanned = (await session.library.folderTracks(
        id,
        folder.directoryId,
      )).single;
      expect(rescanned.asset.id, entry.asset.id);
      expect(rescanned.favorite, isTrue);
      await session.close();
      session.dispose();
      session = await LocalMusicSession.open(
        bridge: bridge,
        directory: support.path,
      );
      // Startup binds the persisted source after platform permission verification.
      await session.library.bindDirectoryImport(
        source: id,
        generation: (await session.library.sourcePage()).single.generation,
        grantRef: grant,
        directory: source.path,
      );
      await verifyOriginal();
      await original.delete();
      await expectLater(
        session.resolver.resolveDetailed(track),
        throwsA(isA<RustBridgeException>()),
      );
      expect(
        await Directory('${support.path}/local_music_imports').exists(),
        isFalse,
      );
    },
  );
}
