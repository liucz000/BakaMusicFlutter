import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../download/download_directory.dart';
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
        LocalSourceAvailability availability;
        String? canonical;
        try {
          (availability, canonical) = await _verify(path);
        } on PlatformException {
          // A failed volume probe must not prevent other roots from restoring.
          // Persist unavailable status through Rust so stale bindings fail closed.
          availability = LocalSourceAvailability.offline;
        }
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
          await session.library.bindDirectoryImport(
            source: updated.id,
            generation: updated.generation,
            grantRef: updated.grantRef!,
            directory: canonical!,
          );
          selected = updated.id;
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
    final (availability, canonical) = await _verify(path);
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
