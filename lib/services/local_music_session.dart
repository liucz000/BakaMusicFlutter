import 'dart:async';

import 'package:flutter/foundation.dart';

import '../rust/bridge.dart';
import '../core/app_log.dart';
import 'local_import_controller.dart';
import 'local_library_service.dart';
import 'local_media_resolver.dart';

/// Application owner for an explicitly opened local library. No automatic
/// plugin activation, directory selection, permission grant or queue mutation.
class LocalMusicSession extends ChangeNotifier {
  LocalMusicSession._(this.library) {
    importer = LocalImportController(library);
    resolver = LocalMediaResolver(library);
    importer.addListener(_onImport);
    LocalLibraryService.assetsRevision.addListener(_onAssetsChanged);
  }
  final LocalLibraryService library;
  late final LocalImportController importer;
  late final LocalMediaResolver resolver;
  LocalSource? _selected;
  LocalSource? get selected => _selected;
  String? _importSource;
  bool get showImportProgress =>
      _selected != null && _selected!.id == _importSource;
  int _revision = 0;
  int get revision => _revision;
  bool _busy = false;
  bool get busy => _busy;
  Object? _error;
  Object? get error => _error;
  bool _closing = false, _closed = false, _disposed = false;
  Future<void> _tail = Future.value();
  Future<void>? _close;
  LocalImportPhase _lastPhase = LocalImportPhase.idle;
  bool _lastEnriching = false;

  static Future<LocalMusicSession> open({
    required RustBridge bridge,
    required String directory,
  }) async => LocalMusicSession._(
    await LocalLibraryService.open(bridge: bridge, directory: directory),
  );

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _onAssetsChanged() {
    if (_closing || _disposed) return;
    _revision++;
    _notify();
  }

  void _onImport() {
    final phase = importer.phase;
    if (phase != _lastPhase) {
      AppLog.instance.record(
        '音乐扫描：${phase.name}',
        level: phase == LocalImportPhase.error ? 'ERROR' : 'INFO',
        category: 'library',
        tag: 'LocalScan',
        error: importer.error,
        detail:
            'examined=${importer.examined}, imported=${importer.imported}, skipped=${importer.skipped}',
      );
    }
    if ((importer.enriching && !_lastEnriching) ||
        (phase != _lastPhase &&
            (phase == LocalImportPhase.complete ||
                phase == LocalImportPhase.cancelled ||
                phase == LocalImportPhase.error))) {
      _revision++;
    }
    _lastEnriching = importer.enriching;
    _lastPhase = phase;
    _notify();
  }

  Future<void> _enqueue(Future<void> Function() task) {
    final result = _tail.then((_) => task());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  void _checkOpen() {
    if (_closing || _disposed) throw StateError('local_music_session_closed');
  }

  /// Call only after the platform has verified this grant reference and local
  /// directory. content:// and security-scoped resources need their own adapter.
  /// Reselecting cancels/releases the previous scan before binding a new root.
  Future<void> importDirectory({
    required String label,
    required String grantRef,
    required String directory,
    String? previousDirectory,
  }) {
    if (_closing || _disposed) {
      return Future.error(StateError('local_music_session_closed'));
    }
    return _enqueue(() async {
      _checkOpen();
      _busy = true;
      _error = null;
      _notify();
      try {
        await importer.cancel();
        _checkOpen();
        var source = await library.registerSource(
          label: label,
          kind: LocalSourceKind.directory,
          grantRef: grantRef,
        );
        _checkOpen();
        source = await library.setSourceAvailability(
          source: source.id,
          generation: source.generation,
          availability: LocalSourceAvailability.available,
        );
        _checkOpen();
        final root = await library.bindDirectoryImport(
          source: source.id,
          generation: source.generation,
          grantRef: grantRef,
          directory: directory,
          previousDirectory: previousDirectory,
        );
        _checkOpen();
        // Publish only a successfully bound selection, not an invalid path.
        _selected = source;
        _importSource = source.id;
        _revision++;
        await importer.start(source: source.id, directory: root);
        _selected = await library.source(source.id);
      } catch (failure) {
        _error = failure;
        rethrow;
      } finally {
        _busy = false;
        _notify();
      }
    });
  }

  /// The platform has verified the original tree grant. Native code owns its
  /// durable source/generation, batches and metadata; no path or copy is made.
  Future<void> importDocumentTree({
    required String uri,
    required String label,
    required LocalImportDriver driver,
  }) => importPlatformSource(
    directory: uri,
    label: label,
    driver: driver,
    kind: LocalSourceKind.documentTree,
    grantRef: '${LocalLibraryService.documentTreePrefix}$uri',
  );

  Future<void> importPlatformSource({
    required String directory,
    required String label,
    required LocalImportDriver driver,
    required LocalSourceKind kind,
    required String grantRef,
    bool select = true,
    bool showProgress = true,
  }) {
    if (_closing || _disposed) {
      return Future.error(StateError('local_music_session_closed'));
    }
    return _enqueue(() async {
      _checkOpen();
      _busy = true;
      _error = null;
      _notify();
      try {
        await importer.cancel();
        _checkOpen();
        final source = await library.registerSource(
          label: label,
          kind: kind,
          grantRef: grantRef,
        );
        _checkOpen();
        _importSource = showProgress ? source.id : null;
        await importer.start(
          source: source.id,
          directory: directory,
          driver: driver,
        );
        _checkOpen();
        if (select || _selected?.id == source.id) {
          _selected = await library.source(source.id);
        }
        _revision++;
      } catch (failure) {
        _error = failure;
        rethrow;
      } finally {
        _busy = false;
        _notify();
      }
    });
  }

  /// The UI may browse persisted sources without regranting/restarting scans.
  Future<void> selectSource(String id) {
    if (_closing || _disposed) {
      return Future.error(StateError('local_music_session_closed'));
    }
    return _enqueue(() async {
      _checkOpen();
      final source = await library.source(id);
      _checkOpen();
      // Do not display progress from a different source under the new selection.
      await importer.cancel();
      _checkOpen();
      _selected = source;
      _revision++;
      _error = null;
      _notify();
    });
  }

  Future<int> manageSource(String id, {required bool remove}) async {
    var removed = 0;
    await _enqueue(() async {
      _checkOpen();
      _busy = true;
      _error = null;
      _notify();
      try {
        await importer.cancel();
        _checkOpen();
        removed = remove
            ? await library.removeSource(id)
            : await library.removeMissing(id);
        _revision++;
        if (remove && _importSource == id) _importSource = null;
        if (remove && _selected?.id == id) {
          _selected = null;
          final sources = await library.sourcePage(limit: 1);
          _selected = sources.firstOrNull;
        } else if (!remove && _selected?.id == id) {
          _selected = await library.source(id);
        }
      } catch (failure) {
        _error = failure;
        rethrow;
      } finally {
        _busy = false;
        _notify();
      }
    });
    return removed;
  }

  /// Reflect a native availability change without selecting another source,
  /// cancelling its scan, or changing playback. All-source views also refresh.
  Future<void> refreshSource(String id) {
    if (_closing || _disposed) return Future.value();
    return _enqueue(() async {
      if (_closing || _disposed) return;
      final source = await library.source(id);
      if (_closing || _disposed) return;
      if (_selected?.id == id) _selected = source;
      _revision++;
      _notify();
    });
  }

  /// Stop using resolver before closing. Caller owns the player binding; closing
  /// never stops an already installed audio source or changes the playback queue.
  Future<void> close() {
    _closing = true;
    return _close ??=
        _enqueue(() async {
          if (_closed) return;
          await importer.shutdown();
          await library.close();
          _closed = true;
          LocalLibraryService.assetsRevision.removeListener(_onAssetsChanged);
          importer.removeListener(_onImport);
          importer.dispose();
        }).catchError((Object failure) {
          _close = null;
          throw failure;
        });
  }

  @override
  void dispose() {
    // Lifecycle owner must await close first. Keep native cleanup explicit.
    if (!_closed) {
      throw StateError('await_local_music_session_close_before_dispose');
    }
    _disposed = true;
    super.dispose();
  }
}
