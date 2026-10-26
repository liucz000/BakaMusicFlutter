import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../rust/bridge.dart';
import 'local_library_service.dart';
import 'local_music_session.dart';

/// OS grants stay native. Rust owns scanning, metadata and original-file reads.
class IosMusicDirectory implements LocalSourceRemovalAccess {
  IosMusicDirectory(this.library, {this.onSourceChanged});
  static const prefix = 'ios-music-directory-v1:';
  static const channel = MethodChannel('cc.baka.music/documents');
  final LocalLibraryService library;
  final Future<void> Function(String)? onSourceChanged;
  // Shared across the short-lived UI adapters and the application read owner.
  static int _picksInFlight = 0;
  static int _selectionEpoch = 0;
  static final _boundDirectories = Expando<Map<String, String>>(
    'ios directory bindings',
  );
  Map<String, String> get _bindings => _boundDirectories[library] ??= {};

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

  static String? _previous(Map<String, dynamic>? value) {
    final path = value?['previousDirectory'];
    if (path == null) return null;
    if (path is! String ||
        !p.posix.isAbsolute(path) ||
        path.contains('\u0000') ||
        p.posix.normalize(path) != path) {
      throw const FormatException('invalid_music_directory_response');
    }
    return path;
  }

  Future<(LocalSourceAvailability, String?, String?)> _probe(String id) async {
    try {
      final value = await channel.invokeMapMethod<String, dynamic>(
        'restoreMusicDirectory',
        {'id': id},
      );
      final (availability, directory) = _response(value, id);
      return (availability, directory, _previous(value));
    } on PlatformException {
      return (LocalSourceAvailability.offline, null, null);
    }
  }

  Future<String?> _restoreSource(
    LocalSource source, {
    required bool bind,
  }) async {
    final id = _id(source);
    if (id == null) return null;
    var (availability, directory, previousDirectory) = await _probe(id);
    var updated = await library.setSourceAvailability(
      source: source.id,
      generation: source.generation,
      availability: availability,
    );
    if (availability == LocalSourceAvailability.available &&
        (bind ||
            updated.generation != source.generation ||
            (previousDirectory != null &&
                previousDirectory != directory &&
                _bindings[id] != directory))) {
      try {
        await library.bindDirectoryImport(
          source: updated.id,
          generation: updated.generation,
          grantRef: updated.grantRef!,
          directory: directory!,
          previousDirectory: previousDirectory,
        );
        updated = await library.source(updated.id);
        _bindings[id] = directory;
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
    final selectionEpoch = _selectionEpoch;
    // Read every page before pruning. A failed/incomplete DB read must not
    // forget valid grants, and removed sources must never be re-registered.
    final saved = <LocalSource>[];
    String? after, selected;
    while (true) {
      final page = await library.sourcePage(afterId: after);
      if (page.isEmpty) break;
      saved.addAll(page.where((source) => _id(source) != null));
      after = page.last.id;
    }
    // Only the application runtime's initial open calls restore, before a
    // picker/scan can create an as-yet unregistered grant.
    if (_picksInFlight == 0 && selectionEpoch == _selectionEpoch) {
      await _cleanup('retainMusicDirectories', {
        'ids': saved.map(_id).whereType<String>().toSet().toList(),
      });
    }
    for (final source in saved) {
      final directory = await _restoreSource(source, bind: true);
      if (directory != null) selected = source.id;
      selected ??= source.id;
    }
    if (selected != null) await session.selectSource(selected);
  }

  Future<void> _cleanup(String method, Map<String, Object?> arguments) async {
    try {
      await channel.invokeMethod<Object?>(method, arguments);
    } on PlatformException {
      // Source removal has already committed. Startup retries the complete
      // reconciliation; never turn cleanup failure into a fake deletion failure.
    } on MissingPluginException {
      // An older native binary can still restore known grants.
    }
  }

  @override
  Future<void> sourceRemoved(LocalSource source) async {
    final id = _id(source);
    if (id == null || _picksInFlight != 0) return;
    // A completed selection may already have re-registered this reference with
    // a new source ID. Never forget that new grant on behalf of the old source.
    final selectionEpoch = _selectionEpoch;
    String? after;
    try {
      while (true) {
        final page = await library.sourcePage(afterId: after);
        if (page.isEmpty) break;
        if (page.any((current) => _id(current) == id)) return;
        after = page.last.id;
      }
    } on RustBridgeException {
      return; // Deletion committed; retry reconciliation on the next open.
    } on StateError catch (error) {
      if (error.message != 'local_library_service_closed') rethrow;
      return;
    }
    if (_picksInFlight == 0 && selectionEpoch == _selectionEpoch) {
      await _cleanup('forgetMusicDirectory', {'id': id});
      _bindings.remove(id);
    }
  }

  Future<bool> chooseAndScan(LocalMusicSession session) async {
    _picksInFlight++;
    _selectionEpoch++;
    try {
      return await _chooseAndScan(session);
    } finally {
      _picksInFlight--;
    }
  }

  Future<bool> _chooseAndScan(LocalMusicSession session) async {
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
      previousDirectory: _previous(result),
    );
    _bindings[id] = directory;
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
