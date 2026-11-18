import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/app_log.dart';
import 'local_library_service.dart';

enum LocalImportPhase {
  idle,
  starting,
  running,
  paused,
  complete,
  cancelled,
  error,
}

/// A platform document adapter feeds the same native scan lifecycle. The
/// default path adapter remains in LocalLibraryService.
abstract interface class LocalImportDriver {
  Future<LocalDirectorySession> start({
    required String source,
    required String directory,
  });
  Future<LocalDirectoryStep> step(
    LocalDirectorySession session, {
    required String sequence,
    required int budget,
  });
  Future<void> release(LocalDirectorySession session);
}

/// UI orchestration only. Platform document cursors feed Rust media rules,
/// transactions and scan state; native path scans retain Rust enumeration.
/// The caller owns the library and must await shutdown before closing it.
class LocalImportController extends ChangeNotifier {
  LocalImportController(this.library, {this.budget = 128}) {
    if (budget < 1 || budget > 256) throw ArgumentError.value(budget, 'budget');
  }
  final LocalLibraryService library;
  final int budget;
  LocalImportPhase _phase = LocalImportPhase.idle;
  int _examined = 0;
  int _skipped = 0;
  int _imported = 0;
  Object? _error;
  LocalImportPhase get phase => _phase;
  int get examined => _examined;
  int get skipped => _skipped;
  int get imported => _imported;
  Object? get error => _error;
  bool get enriching => _enriching;
  DateTime? _completedAt;
  DateTime? get completedAt => _completedAt;
  bool _enriching = false;
  bool get hasSession => _session != null;
  LocalDirectorySession? _session;
  LocalImportDriver? _driver;
  String _sequence = '0';
  Future<void> _tail = Future.value();
  bool _running = false;
  bool _scheduled = false;
  bool _complete = false;
  bool _disposed = false;
  bool _closing = false;
  Future<void>? _shutdown;

  Future<void> _enqueue(Future<void> Function() operation) {
    final result = _tail.then((_) => operation());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  void _publish(LocalImportPhase next, [Object? failure]) {
    if (next == LocalImportPhase.complete && _phase != next) {
      _completedAt = DateTime.now();
    }
    if (next != _phase || next == LocalImportPhase.error) {
      AppLog.instance.record(
        'scan_${next.name}',
        level: failure == null ? 'INFO' : 'ERROR',
        category: 'local',
        tag: 'LocalImport',
        detail: 'examined=$_examined imported=$_imported skipped=$_skipped',
      );
    }
    _phase = next;
    _error = failure;
    if (!_disposed) notifyListeners();
  }

  void _checkOpen() {
    if (_closing || _disposed) throw StateError('import_closed');
  }

  /// Directory must be the canonical result of the explicit platform binding.
  Future<void> start({
    required String source,
    required String directory,
    LocalImportDriver? driver,
  }) {
    if (_closing || _disposed) return Future.error(StateError('import_closed'));
    return _enqueue(() async {
      _checkOpen();
      if (_session != null) throw StateError('import_session_active');
      _driver = driver;
      _examined = _skipped = _imported = 0;
      _sequence = '0';
      _complete = false;
      _enriching = false;
      _publish(LocalImportPhase.starting);
      try {
        _session =
            await (driver?.start(source: source, directory: directory) ??
                library.startDirectoryImport(
                  source: source,
                  directory: directory,
                ));
        _running = !_closing && !_disposed;
        _publish(LocalImportPhase.running);
        if (_running) _schedule();
      } catch (failure) {
        _publish(LocalImportPhase.error, failure);
        rethrow;
      }
    });
  }

  Future<void> _release(LocalDirectorySession session) =>
      _driver?.release(session) ?? library.releaseDirectoryImport(session);

  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    // Yield between batches; at most one batch is pending on this controller.
    unawaited(
      Future<void>.delayed(Duration.zero, () async {
        await _enqueue(() async {
          _scheduled = false;
          if (!_running || _closing || _disposed || _session == null) return;
          try {
            final step =
                await (_driver?.step(
                      _session!,
                      sequence: _sequence,
                      budget: budget,
                    ) ??
                    library.stepDirectoryImport(
                      _session!,
                      sequence: _sequence,
                      budget: budget,
                    ));
            _sequence = step.nextSequence;
            _examined += step.examined;
            _skipped += step.skipped;
            _imported += step.imported;
            _complete = step.complete;
            _enriching = step.enriching;
            if (_complete) {
              _running = false;
              await _release(_session!);
              _session = null;
              _publish(LocalImportPhase.complete);
            } else {
              _publish(LocalImportPhase.running);
              if (_running) _schedule();
            }
          } catch (failure) {
            _running = false;
            _publish(LocalImportPhase.error, failure);
          }
        });
      }),
    );
  }

  Future<void> pause() {
    _running = false;
    return _enqueue(() async {
      _running = false;
      if (_session == null || _complete) return;
      try {
        if (!_enriching) await library.pauseDirectoryImport(_session!);
        _publish(LocalImportPhase.paused);
      } catch (failure) {
        _publish(LocalImportPhase.error, failure);
        rethrow;
      }
    });
  }

  /// Retry errors explicitly. Failed steps reuse the same sequence and budget.
  Future<void> resume() {
    if (_closing || _disposed) return Future.error(StateError('import_closed'));
    return _enqueue(() async {
      _checkOpen();
      if (_session == null || _running) return;
      try {
        if (_complete) {
          await _release(_session!);
          _session = null;
          _publish(LocalImportPhase.complete);
          return;
        }
        final progress = await library.progress(_session!.source);
        _checkOpen();
        if (progress.generation != _session!.generation ||
            (progress.state != LocalScanState.running &&
                progress.state != LocalScanState.paused &&
                !(_enriching && progress.state == LocalScanState.complete))) {
          throw StateError('import_session_stale');
        }
        if (progress.state == LocalScanState.paused) {
          await library.resumeDirectoryImport(_session!);
        }
        _checkOpen();
        _running = true;
        _publish(LocalImportPhase.running);
        _schedule();
      } catch (failure) {
        _publish(LocalImportPhase.error, failure);
        rethrow;
      }
    });
  }

  Future<void> cancel() {
    _running = false;
    return _enqueue(() async {
      _running = false;
      if (_session == null) return;
      try {
        if (!_complete) {
          final progress = await library.progress(_session!.source);
          if (progress.generation == _session!.generation &&
              (progress.state == LocalScanState.running ||
                  progress.state == LocalScanState.paused)) {
            await library.cancelDirectoryImport(_session!);
          }
        }
        await _release(_session!);
        _session = null;
        _publish(
          _complete ? LocalImportPhase.complete : LocalImportPhase.cancelled,
        );
      } catch (failure) {
        _publish(LocalImportPhase.error, failure);
        rethrow;
      }
    });
  }

  /// Wait for an active operation without polling or holding a UI frame open
  /// after the user pauses it. Errors stay actionable in the import panel.
  Future<void> waitForSettled() async {
    bool settled() =>
        _phase != LocalImportPhase.starting &&
        _phase != LocalImportPhase.running;
    if (settled()) {
      if (_phase == LocalImportPhase.error) throw _error!;
      return;
    }
    final done = Completer<void>();
    void changed() {
      if (settled() && !done.isCompleted) done.complete();
    }

    addListener(changed);
    try {
      await done.future;
      if (_phase == LocalImportPhase.error) throw _error!;
    } finally {
      removeListener(changed);
    }
  }

  /// Failure is retryable; never close the library before this succeeds.
  Future<void> shutdown() {
    _closing = true;
    return _shutdown ??= cancel().catchError((Object failure) {
      _shutdown = null;
      throw failure;
    });
  }

  @override
  void dispose() {
    // Synchronous disposal only stops scheduling/notifications, not native I/O.
    // Owners must await shutdown to release the native session.
    _running = false;
    _disposed = true;
    super.dispose();
  }
}
