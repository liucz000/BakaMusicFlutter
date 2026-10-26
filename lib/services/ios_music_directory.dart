import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../rust/bridge.dart';
import 'local_library_service.dart';
import 'local_music_session.dart';

/// OS grants stay native. Rust owns scanning, metadata and original-file reads.
class IosMusicDirectory implements LocalAssetAccess {
  IosMusicDirectory(this.library, {this.onSourceChanged});
  static const prefix = 'ios-music-directory-v1:';
  static const channel = MethodChannel('cc.baka.music/documents');
  final LocalLibraryService library;
  final Future<void> Function(String)? onSourceChanged;

  static String? _id(LocalSource source) {
    final ref = source.grantRef;
    return source.kind == LocalSourceKind.directory &&
            ref != null &&
            ref.startsWith(prefix)
        ? ref.substring(prefix.length)
        : null;
  }

  static (LocalSourceAvailability, String?) _response(
    Map<String, dynamic>? value,
    String id,
  ) {
    if (value == null || value['id'] != id) {
      throw const FormatException('invalid_music_directory_response');
    }
    switch (value['availability']) {
      case 'available':
        final path = value['directory'];
        if (path is! String ||
            !p.posix.isAbsolute(path) ||
            path.contains('\u0000')) {
          throw const FormatException('invalid_music_directory_response');
        }
        return (LocalSourceAvailability.available, path);
      case 'permissionRequired':
        return (LocalSourceAvailability.permissionRequired, null);
      case 'offline':
        return (LocalSourceAvailability.offline, null);
      default:
        throw const FormatException('invalid_music_directory_response');
    }
  }

  Future<(LocalSourceAvailability, String?)> _probe(String id) async {
    try {
      return _response(
        await channel.invokeMapMethod<String, dynamic>(
          'restoreMusicDirectory',
          {'id': id},
        ),
        id,
      );
    } on PlatformException {
      return (LocalSourceAvailability.offline, null);
    }
  }

  Future<String?> _restoreSource(
    LocalSource source, {
    required bool bind,
  }) async {
    final id = _id(source);
    if (id == null) return null;
    var (availability, directory) = await _probe(id);
    var updated = await library.setSourceAvailability(
      source: source.id,
      generation: source.generation,
      availability: availability,
    );
    if (availability == LocalSourceAvailability.available &&
        (bind || updated.generation != source.generation)) {
      try {
        await library.bindDirectoryImport(
          source: updated.id,
          generation: updated.generation,
          grantRef: updated.grantRef!,
          directory: directory!,
        );
      } on RustBridgeException catch (error) {
        if (error.message != 'local_library_invalid_directory') rethrow;
        availability = LocalSourceAvailability.offline;
        directory = null;
        updated = await library.setSourceAvailability(
          source: updated.id,
          generation: updated.generation,
          availability: availability,
        );
      }
    }
    if (updated.generation != source.generation) {
      await onSourceChanged?.call(source.id);
    }
    return directory;
  }

  /// Restore persisted sources only: no prompts, scans, queue edits or autoplay.
  Future<void> restore(LocalMusicSession session) async {
    String? after, selected;
    while (true) {
      final page = await library.sourcePage(afterId: after);
      if (page.isEmpty) break;
      for (final source in page) {
        if (_id(source) == null) continue;
        final directory = await _restoreSource(source, bind: true);
        if (directory != null) selected = source.id;
        selected ??= source.id;
      }
      after = page.last.id;
    }
    if (selected != null) await session.selectSource(selected);
  }

  Future<bool> chooseAndScan(LocalMusicSession session) async {
    final result = await channel.invokeMapMethod<String, dynamic>(
      'pickMusicDirectory',
    );
    if (result == null) return false;
    final id = result['id'];
    if (id is! String ||
        !RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
        ).hasMatch(id)) {
      throw const FormatException('invalid_music_directory_response');
    }
    final (availability, directory) = _response(result, id);
    if (availability != LocalSourceAvailability.available) {
      throw StateError('local_directory_unavailable');
    }
    await session.importDirectory(
      label: p.posix.basename(directory!),
      grantRef: '$prefix$id',
      directory: directory,
    );
    return true;
  }

  Future<void> rescan(LocalMusicSession session) async {
    final source = session.selected;
    if (source == null || _id(source) == null) {
      throw StateError('local_directory_unsupported_source');
    }
    final directory = await _restoreSource(source, bind: false);
    if (directory == null) throw StateError('local_directory_unavailable');
    await session.importDirectory(
      label: source.label,
      grantRef: source.grantRef!,
      directory: directory,
    );
  }

  @override
  Future<T> read<T>(String assetId, Future<T> Function() operation) async {
    final asset = await library.asset(assetId);
    final source = await library.source(asset.sourceId);
    if (_id(source) != null &&
        await _restoreSource(source, bind: false) == null) {
      throw StateError('local_directory_unavailable');
    }
    return operation();
  }
}
