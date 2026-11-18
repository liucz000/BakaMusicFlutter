import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../rust/bridge.dart';
import 'android_local_music_runtime.dart';
import 'android_media_store.dart';
import 'android_local_directory.dart';
import 'ios_music_directory.dart';
import 'library_service.dart';
import 'local_music_session.dart';
import 'player_service.dart';

/// Shared UI entry. Each platform owns only its original-source authorization.
class LocalMusicRuntime {
  static Future<LocalMusicSession>? _iosOpening;

  static Future<LocalMusicSession> open() {
    if (Platform.isAndroid) return AndroidLocalMusicRuntime.open();
    if (!Platform.isIOS) throw UnsupportedError('local_music_mobile_only');
    return _iosOpening ??= _openIos().catchError((Object error) {
      _iosOpening = null;
      throw error;
    });
  }

  static Future<LocalMusicSession> _openIos() async {
    final support = await getApplicationSupportDirectory();
    final root = await Directory('${support.path}/local_library')
        .create(recursive: true);
    final session = await LocalMusicSession.open(
      bridge: RustBridge.instance,
      directory: root.path,
    );
    try {
      final access = IosMusicDirectory(
        session.library,
        onSourceChanged: session.refreshSource,
      );
      session.library.assetAccess = access;
      await access.restore(session);
      await LibraryService.instance.adoptLocalFavorites(session.library);
      PlayerService.instance.setLocalMediaResolver(session.resolver);
      return session;
    } catch (_) {
      await session.close();
      session.dispose();
      rethrow;
    }
  }

  static Future<bool> chooseDirectory(LocalMusicSession session) =>
      Platform.isIOS
      ? IosMusicDirectory(session.library).chooseAndScan(session)
      : AndroidLocalMusicRuntime.chooseDirectory(session);

  static bool get supportsCopyImport => Platform.isIOS;
  static bool get supportsDeviceScan => Platform.isAndroid;

  static Future<bool> scanDevice(LocalMusicSession session) =>
      Platform.isAndroid
      ? AndroidMediaStore().scan(session)
      : chooseDirectory(session);

  static Future<void> scanStorage(LocalMusicSession session) =>
      AndroidLocalDirectory().scanStorage(session);

  static Stream<void> get musicChanges => AndroidMediaStore.changes;

  static Future<void> synchronize(
    LocalMusicSession session, {
    bool prompt = true,
  }) async {
    if (Platform.isAndroid) {
      await AndroidMediaStore().synchronize(session, prompt: prompt);
    } else {
      await rescan(session);
      await session.importer.waitForSettled();
    }
  }

  static Future<void> importCopies(LocalMusicSession session) async {
    if (!Platform.isIOS) throw UnsupportedError('ios_music_copy_only');
    await IosMusicDirectory(session.library).chooseCopies(session);
  }

  static Future<void> rescan(LocalMusicSession session) => Platform.isIOS
      ? IosMusicDirectory(
          session.library,
          onSourceChanged: session.refreshSource,
        ).rescan(session)
      : AndroidLocalMusicRuntime.rescan(session);
}
