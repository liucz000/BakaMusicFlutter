import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_music_session_test.dart' show complete;

import 'package:baka_music/services/android_local_audio_import.dart';
import 'package:baka_music/services/local_music_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Session extends Fake implements LocalMusicSession {
  final calls = <(String, String, String)>[];
  bool closed = false;
  @override
  Future<void> importDirectory({
    required String label,
    required String grantRef,
    required String directory,
  }) async {
    if (closed) throw StateError('closed');
    calls.add((label, grantRef, directory));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('cc.baka.music/local_music');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));
  test(
    'managed Android copy indexes its own root and reimport preserves identity',
    () async {
      SharedPreferences.setMockInitialValues({});
      final temp = await Directory.systemTemp.createTemp(
        'baka-managed-folders-',
      );
      final managed = await Directory('${temp.path}/local_music_imports')
          .create();
      final media = File('${managed.path}/uri-hash.flac');
      await media.writeAsBytes([0]);
      final bridge = await RustBridge.ensureCore();
      var session = await LocalMusicSession.open(
        bridge: bridge,
        directory: temp.path,
      );
      addTearDown(() async {
        await session.close();
        session.dispose();
        await temp.delete(recursive: true);
      });
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {
          'directory': managed.path,
          'grantRef': 'android-managed-audio-v1',
        },
      );
      expect(await AndroidLocalAudioImport.chooseAndImport(session), isTrue);
      await complete(session);
      final source = session.selected!;
      expect(source.label, '导入的音频');
      final folders = await session.library.foldersPage(source.id);
      expect(folders, hasLength(1));
      expect(folders.single.relativeDirectory, '');
      expect(folders.single.trackCount, 1);
      expect(
        await FileSystemEntity.identical(folders.single.directoryId, managed.path),
        isTrue,
      );
      final track = (await session.library.folderTracks(
        source.id,
        folders.single.directoryId,
      )).single;
      await session.library.setFavorite(
        trackId: track.asset.trackId,
        assetId: track.asset.id,
        favorite: true,
      );
      // Platform replaces the managed file for the same provider URI.
      await media.writeAsBytes([0, 1, 2]);
      expect(await AndroidLocalAudioImport.chooseAndImport(session), isTrue);
      await complete(session);
      expect(session.selected!.id, source.id);
      final updated = (await session.library.folderTracks(
        source.id,
        folders.single.directoryId,
      )).single;
      expect(updated.asset.id, track.asset.id);
      expect(updated.asset.trackId, track.asset.trackId);
      expect(updated.favorite, isTrue);
      await session.close();
      session.dispose();
      session = await LocalMusicSession.open(
        bridge: bridge,
        directory: temp.path,
      );
      expect(
        (await session.library.foldersPage(source.id)).single.relativeDirectory,
        '',
      );
      expect(
        (await session.library.folderTracks(
          source.id,
          folders.single.directoryId,
        )).single.favorite,
        isTrue,
      );
    },
  );

  test(
    'picker cancel leaves session untouched; managed path starts import',
    () async {
      final session = _Session();
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'pickAudioCopy');
        return null;
      });
      expect(await AndroidLocalAudioImport.chooseAndImport(session), isFalse);
      expect(session.calls, isEmpty);
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {
          'directory': '/app/files/local_music_imports',
          'grantRef': 'android-managed-audio-v1',
        },
      );
      expect(await AndroidLocalAudioImport.chooseAndImport(session), isTrue);
      expect(session.calls.single, (
        '导入的音频',
        'android-managed-audio-v1',
        '/app/files/local_music_imports',
      ));
    },
  );
  test(
    'invalid response and platform errors never fabricate a source',
    () async {
      final session = _Session();
      for (final response in [
        <String, dynamic>{},
        {'directory': '/tmp', 'grantRef': 'wrong'},
        {'directory': '', 'grantRef': 'android-managed-audio-v1'},
      ]) {
        messenger.setMockMethodCallHandler(channel, (_) async => response);
        await expectLater(
          AndroidLocalAudioImport.chooseAndImport(session),
          throwsFormatException,
        );
      }
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'local_import_copy'),
      );
      await expectLater(
        AndroidLocalAudioImport.chooseAndImport(session),
        throwsA(isA<PlatformException>()),
      );
      expect(session.calls, isEmpty);
    },
  );
  test('closed owner rejects late successful picker response', () async {
    final session = _Session()..closed = true;
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => {
        'directory': '/app/files/local_music_imports',
        'grantRef': 'android-managed-audio-v1',
      },
    );
    await expectLater(
      AndroidLocalAudioImport.chooseAndImport(session),
      throwsStateError,
    );
    expect(session.calls, isEmpty);
  });
}
