import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../download/download_directory.dart';
import '../rust/bridge.dart';
import 'local_library_service.dart';
import 'local_music_session.dart';

/// Local-volume paths only, with separately verified filesystem permission.
/// This is not a general SAF URI-to-path adapter and never copies media.
class AndroidLocalDirectory {
  AndroidLocalDirectory({Future<void> Function()? requestAccess})
    : _requestAccess = requestAccess ?? DownloadDirectory.requestAccess;
  static const _channel = MethodChannel('cc.baka.music/documents');
  static const prefix = 'android-local-directory-v1:';
  final Future<void> Function() _requestAccess;

  Future<(LocalSourceAvailability, String?)> _verify(String directory) async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'verifyLocalMusicDirectory',
      {'directory': directory},
    );
    switch (result?['availability']) {
      case 'available':
        final path = result?['directory'];
        if (path is! String || !p.posix.isAbsolute(path)) {
          throw const FormatException('invalid_local_directory_response');
        }
        return (LocalSourceAvailability.available, path);
      case 'permissionRequired':
        return (LocalSourceAvailability.permissionRequired, null);
      case 'offline':
        return (LocalSourceAvailability.offline, null);
      default:
        throw const FormatException('invalid_local_directory_response');
    }
  }

  /// Existing roots stay visible but unavailable after an OS probe failure.
  /// Protocol errors still propagate; selecting a new root uses strict verification.
  Future<(LocalSourceAvailability, String?)> _verifySaved(String path) async {
    try {
      return await _verify(path);
    } on PlatformException {
      return (LocalSourceAvailability.offline, null);
    }
  }

  Future<bool> chooseAndScan(LocalMusicSession session) async {
    final path = await _channel.invokeMethod<String>('pickLocalMusicDirectory');
    if (path == null) return false;
    if (!p.posix.isAbsolute(path)) {
      throw const FormatException('invalid_local_directory_response');
    }
    await _requestAccess();
    final (availability, canonical) = await _verify(path);
    if (availability != LocalSourceAvailability.available) {
      throw StateError('local_directory_${availability.name}');
    }
    await session.importDirectory(
      label: p.posix.basename(canonical!),
      grantRef: '$prefix$canonical',
      directory: canonical,
    );
    return true;
  }

  /// Explicit fallback for originals absent from the OS index. This actually
  /// uses Rust File API enumeration after all-files access, without SAF.
  Future<void> scanStorage(LocalMusicSession session) async {
    await _requestAccess();
    final info = await _channel.invokeMapMethod<String, dynamic>(
      'downloadStorageInfo',
    );
    final music = info?['music'];
    if (music is! String || !p.posix.isAbsolute(music)) {
      throw const FormatException('invalid_local_directory_response');
    }
    final (availability, canonical) = await _verify(p.posix.dirname(music));
    if (availability != LocalSourceAvailability.available ||
        canonical == null) {
      throw StateError('local_directory_unavailable');
    }
    await session.importDirectory(
      label: '内部存储',
      grantRef: '$prefix$canonical',
      directory: canonical,
    );
  }

  /// Check all persisted roots without prompting, scanning, or touching media.
  Future<void> restore(LocalMusicSession session) async {
    String? after;
    String? selected;
    do {
      final page = await session.library.sourcePage(afterId: after);
      if (page.isEmpty) break;
      for (final source in page) {
        if (!(source.grantRef?.startsWith(prefix) ?? false)) continue;
        final path = source.grantRef!.substring(prefix.length);
        final (availability, canonical) = await _verifySaved(path);
        var effective = availability;
        // A replaced mount/symlink must not silently retarget a saved source.
        if (canonical != null && canonical != path) {
          effective = LocalSourceAvailability.offline;
        }
        final updated = await session.library.setSourceAvailability(
          source: source.id,
          generation: source.generation,
          availability: effective,
        );
        if (effective == LocalSourceAvailability.available) {
          try {
            await session.library.bindDirectoryImport(
              source: updated.id,
              generation: updated.generation,
              grantRef: updated.grantRef!,
              directory: canonical!,
            );
            selected = updated.id;
          } on RustBridgeException catch (error) {
            // The volume can disappear after the platform probe. Only this
            // native filesystem validation failure is recoverable here.
            if (error.message != 'local_library_invalid_directory') rethrow;
            await session.library.setSourceAvailability(
              source: updated.id,
              generation: updated.generation,
              availability: LocalSourceAvailability.offline,
            );
          }
        }
        selected ??= updated.id;
      }
      after = page.last.id;
    } while (true);
    if (selected != null) await session.selectSource(selected);
  }

  Future<bool> rescan(LocalMusicSession session) async {
    final source = session.selected;
    if (source == null || !(source.grantRef?.startsWith(prefix) ?? false)) {
      return false;
    }
    try {
      await _requestAccess();
    } catch (_) {
      // Still refresh source availability after a declined permission request.
    }
    final path = source.grantRef!.substring(prefix.length);
    final (availability, canonical) = await _verifySaved(path);
    if (availability != LocalSourceAvailability.available ||
        canonical != path) {
      await session.library.setSourceAvailability(
        source: source.id,
        generation: source.generation,
        availability: canonical != null
            ? LocalSourceAvailability.offline
            : availability,
      );
      await session.selectSource(source.id);
      throw StateError('local_directory_unavailable');
    }
    await session.importDirectory(
      label: source.label,
      grantRef: source.grantRef!,
      directory: path,
    );
    return true;
  }
}
