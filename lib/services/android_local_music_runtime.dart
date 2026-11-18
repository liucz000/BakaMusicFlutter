import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../rust/bridge.dart';
import 'android_local_directory.dart';
import 'android_document_tree.dart';
import 'android_media_store.dart';
import 'android_original_music.dart';
import 'local_library_service.dart';
import 'library_service.dart';
import 'local_music_session.dart';
import 'player_service.dart';

/// One application-lifetime owner, opened by the local entry or explicit local playback.
/// Page disposal does not close the resolver used by the installed queue.
class AndroidLocalMusicRuntime {
  static Future<LocalMusicSession>? _opening;
  static Future<LocalMusicSession> open() =>
      _opening ??= _open().catchError((Object error) {
        _opening = null;
        throw error;
      });
  static Future<LocalMusicSession> _open() async {
    if (!Platform.isAndroid) throw UnsupportedError('android_local_music_only');
    final support = await getApplicationSupportDirectory();
    final session = await openLibrary(support);
    try {
      final documents = AndroidOriginalMusicAccess(
        session.library,
        onSourceChanged: session.refreshSource,
      );
      session.library.assetAccess = documents;
      final documentSource = await documents.restore();
      final treeSource = await AndroidDocumentTree().restore(session);
      final mediaSource = await AndroidMediaStore().restore(session);
      await AndroidLocalDirectory().restore(session);
      final selectedDocument = mediaSource ?? documentSource ?? treeSource;
      if (session.selected == null && selectedDocument != null) {
        await session.selectSource(selectedDocument);
      }
      await LibraryService.instance.adoptLocalFavorites(session.library);
      PlayerService.instance.setLocalMediaResolver(session.resolver);
      return session;
    } catch (_) {
      await session.close();
      session.dispose();
      rethrow;
    }
  }

  /// Attach to the production engine; this entry must never change startup mode.
  static Future<LocalMusicSession> openLibrary(Directory support) async {
    final bridge = RustBridge.instance;
    final database = await Directory('${support.path}/local_library')
        .create(recursive: true);
    final session = await LocalMusicSession.open(
      bridge: bridge,
      directory: database.path,
    );
    try {
      await restoreManagedCopies(session, support);
      return session;
    } catch (_) {
      await session.close();
      session.dispose();
      rethrow;
    }
  }

  /// Compatibility for historical copies only; new Android imports reference
  /// original directories. Never create copies, scan or alter the queue here.
  /// [support] must be the application support directory supplied by the OS.
  static Future<void> restoreManagedCopies(
    LocalMusicSession session,
    Directory support,
  ) async {
    if (await session.library.wasSourceRemoved(
      kind: LocalSourceKind.directory,
      grantRef: 'android-managed-audio-v1',
    )) {
      return;
    }
    final copies = Directory('${support.path}/local_music_imports');
    if (await copies.exists()) {
      var source = await session.library.registerSource(
        label: '导入的音频',
        kind: LocalSourceKind.directory,
        grantRef: 'android-managed-audio-v1',
      );
      source = await session.library.setSourceAvailability(
        source: source.id,
        generation: source.generation,
        availability: LocalSourceAvailability.available,
      );
      try {
        await session.library.bindDirectoryImport(
          source: source.id,
          generation: source.generation,
          grantRef: 'android-managed-audio-v1',
          directory: copies.path,
        );
      } on RustBridgeException catch (error) {
        // The app-owned root may disappear after exists(). Preserve its
        // references and let the remaining original directories restore.
        if (error.message != 'local_library_invalid_directory') rethrow;
        await session.library.setSourceAvailability(
          source: source.id,
          generation: source.generation,
          availability: LocalSourceAvailability.offline,
        );
      }
      await session.selectSource(source.id);
    } else {
      // Preserve the existing source and its references when its root is gone.
      // Do not register a phantom source on a fresh installation.
      String? after;
      while (true) {
        final page = await session.library.sourcePage(afterId: after);
        if (page.isEmpty) break;
        for (final source in page) {
          if (source.grantRef != 'android-managed-audio-v1') continue;
          await session.library.setSourceAvailability(
            source: source.id,
            generation: source.generation,
            availability: LocalSourceAvailability.offline,
          );
          await session.selectSource(source.id);
        }
        after = page.last.id;
      }
    }
  }

  /// Explicit rescan also recovers historical copies from interrupted imports.
  static Future<bool> chooseDirectory(LocalMusicSession session) =>
      AndroidDocumentTree().chooseAndScan(session);

  static Future<void> rescan(LocalMusicSession session) async {
    if (session.selected == null ||
        session.selected?.grantRef == LocalLibraryService.mediaStoreGrant) {
      await AndroidMediaStore().scan(session);
      return;
    }
    if (await AndroidDocumentTree().rescan(session)) return;
    if (await AndroidOriginalMusicAccess(session.library).recover(session)) {
      return;
    }
    if (await AndroidLocalDirectory().rescan(session)) return;
    if (session.selected?.grantRef != 'android-managed-audio-v1') {
      throw StateError('local_directory_unsupported_source');
    }
    final support = await getApplicationSupportDirectory();
    await rescanManagedCopies(session, support);
  }

  /// Rescan only the selected managed source; a missing root is not an empty scan.
  static Future<void> rescanManagedCopies(
    LocalMusicSession session,
    Directory support,
  ) async {
    final source = session.selected;
    if (source == null || source.grantRef != 'android-managed-audio-v1') {
      throw StateError('local_directory_unsupported_source');
    }
    final copies = Directory('${support.path}/local_music_imports');
    if (!await copies.exists()) {
      await session.library.setSourceAvailability(
        source: source.id,
        generation: source.generation,
        availability: LocalSourceAvailability.offline,
      );
      await session.selectSource(source.id);
      throw StateError('local_directory_unavailable');
    }
    await session.importDirectory(
      label: source.label,
      grantRef: 'android-managed-audio-v1',
      directory: copies.path,
    );
  }
}
