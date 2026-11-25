import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/app_log.dart';
import 'workspace_service.dart';
import 'workspace_startup.dart';

/// Owns repeatable mode transitions after policy-first local initialization.
/// Producers still enforce native permits at dispatch and publication boundaries.
class WorkspaceRuntime extends ChangeNotifier {
  WorkspaceRuntime({
    required this.policy,
    required List<WorkspaceStartupStep> onlineSteps,
    AppLog? log,
  }) : _steps = List.unmodifiable(onlineSteps),
       _log = log ?? AppLog.instance {
    if (!policy.operational) throw StateError('workspace_runtime_not_ready');
    policy.addListener(_policyChanged);
  }

  final WorkspaceService policy;
  final List<WorkspaceStartupStep> _steps;
  final AppLog _log;
  final _active = <WorkspaceStartupStep>[];
  Future<void> _pending = Future.value();
  Future<void>? _closing;
  String? _activeEpoch;
  bool _closed = false;
  bool _disposed = false;
  bool _busy = false;
  bool _switching = false;
  bool _transitioning = false;
  String? _invalidationEpoch;
  Object? _error;
  WorkspaceMode _mode = WorkspaceMode.local;

  /// Visible mode changes only after the previous owner has stopped or all
  /// incoming producers have started. Policy may revoke transport earlier.
  WorkspaceMode get mode => _mode;
  bool get busy => _busy;

  /// Preference writes are serialized too, but do not switch visible content.
  bool get switching => _switching;
  Object? get error => _error;
  bool get operational => !_closed && policy.operational;
  bool get hasPendingCleanup => _active.isNotEmpty && !operational;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _requireOpen() {
    if (!operational) throw StateError('workspace_runtime_unavailable');
  }

  void _record(
    String message, {
    String? detail,
    Object? error,
    StackTrace? stack,
  }) {
    final snapshot = policy.snapshot;
    _log.record(
      message,
      tag: 'Workspace',
      level: error == null ? 'INFO' : 'ERROR',
      detail: [
        'visible=${_mode.name}; policy=${snapshot?.activeMode.name}; '
            'epoch=${snapshot?.epoch}; operational=$operational; '
            'networkAllowed=${snapshot?.networkAllowed}',
        ?detail,
        if (error is WorkspaceRuntimeFailure) ...[
          'cause=${error.cause}',
          'cleanupErrors=${error.cleanupErrors}',
          'nativeShutdownConfirmed=${error.nativeShutdownConfirmed}',
        ],
      ].join('\n'),
      error: error,
      stack: stack,
    );
  }

  Future<void> _runStep(
    WorkspaceStartupStep step,
    String action,
    Future<void> Function() run,
  ) async {
    final detail = 'step=${step.capability.name}; action=$action';
    final elapsed = Stopwatch()..start();
    _record('Workspace producer started', detail: detail);
    try {
      await run();
      _record(
        'Workspace producer completed',
        detail: '$detail; elapsedMs=${elapsed.elapsedMilliseconds}',
      );
    } catch (error, stack) {
      _record(
        'Workspace producer failed',
        detail: '$detail; elapsedMs=${elapsed.elapsedMilliseconds}',
        error: error,
        stack: stack,
      );
      rethrow;
    }
  }

  Future<void> _serialize(
    Future<void> Function() work, {
    required String operation,
    bool changesMode = true,
  }) {
    if (_disposed) {
      return Future.error(StateError('workspace_runtime_disposed'));
    }
    final next = _pending.then((_) async {
      _busy = true;
      _switching = changesMode;
      _error = null;
      _notify();
      final elapsed = Stopwatch()..start();
      _record('Workspace operation started', detail: 'operation=$operation');
      try {
        await work();
        _record(
          'Workspace operation completed',
          detail:
              'operation=$operation; elapsedMs=${elapsed.elapsedMilliseconds}',
        );
      } catch (error, stack) {
        _error = error;
        _record(
          'Workspace operation failed',
          detail:
              'operation=$operation; elapsedMs=${elapsed.elapsedMilliseconds}',
          error: error,
          stack: stack,
        );
        rethrow;
      } finally {
        _busy = false;
        _switching = false;
        _notify();
      }
    });
    _pending = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  /// Unlock persists intent only. It never starts producers or changes mode.
  Future<void> unlock({required bool confirmed}) => _serialize(
    () async {
      _requireOpen();
      await policy.unlock(confirmed: confirmed);
      _requireOpen();
    },
    operation: 'unlock',
    changesMode: false,
  );

  Future<void> setStartupMode(WorkspaceStartupMode mode) => _serialize(
    () async {
      _requireOpen();
      await policy.setStartupMode(mode);
      _requireOpen();
    },
    operation: 'startup:${mode.name}',
    changesMode: false,
  );

  /// Called explicitly by bootstrap for a remembered online preference. The
  /// constructor deliberately does not activate any producers.
  Future<void> activateRestoredMode() =>
      switchMode(policy.snapshot!.startupTarget);

  Future<void> switchMode(WorkspaceMode next) => _serialize(() async {
    _transitioning = true;
    try {
      _requireOpen();
      if (next == WorkspaceMode.local) {
        // Commit first: native transports revoke before awaiting producer stops.
        try {
          await policy.switchMode(next);
        } catch (_) {
          if (!policy.operational) await _stopAfterRevocation();
          rethrow;
        }
        await _stopAfterRevocation();
        _requireOpen();
        _mode = WorkspaceMode.local;
        return;
      }
      if (_mode == WorkspaceMode.online &&
          _activeEpoch == policy.snapshot!.epoch) {
        return;
      }
      await policy.switchMode(next);
      await _startOnline();
    } finally {
      _transitioning = false;
    }
  }, operation: 'switch:${next.name}');

  /// Retain only the native-confirmed installed song while stopping all online
  /// producers. The caller supplies identity, never a stream permit or URL.
  Future<void> continueCurrent(String playbackSession) => _serialize(() async {
    _transitioning = true;
    try {
      _requireOpen();
      try {
        await policy.continueCurrent(playbackSession);
      } catch (_) {
        if (!policy.operational) await _stopAfterRevocation();
        rethrow;
      }
      await _stopAfterRevocation();
      _requireOpen();
      _mode = WorkspaceMode.local;
    } finally {
      _transitioning = false;
    }
  }, operation: 'continueCurrent');

  void _requireOnlineEpoch() {
    _requireOpen();
    if (policy.snapshot!.activeMode != WorkspaceMode.online ||
        policy.snapshot!.epoch != _activeEpoch) {
      throw StateError('workspace_runtime_permit_expired');
    }
  }

  Future<void> _startOnline() async {
    _activeEpoch = policy.snapshot!.epoch;
    try {
      for (final step in _steps) {
        _requireOnlineEpoch();
        final permit = await policy.acquire(step.capability);
        if (!await policy.isCurrent(permit, step.capability)) {
          throw StateError('workspace_runtime_permit_expired');
        }
        _requireOnlineEpoch();
        // Partial initialization owns resources too and must be stopped.
        _active.add(step);
        await _runStep(step, 'start', () => step.start(policy, permit));
        _requireOnlineEpoch();
        if (!await policy.isCurrent(permit, step.capability)) {
          throw StateError('workspace_runtime_permit_expired');
        }
      }
      _requireOnlineEpoch();
      _mode = WorkspaceMode.online;
    } catch (cause) {
      final cleanupErrors = <Object>[];
      try {
        if (_closed || !policy.operational) {
          await policy.fault();
        } else {
          await policy.switchMode(WorkspaceMode.local);
        }
      } catch (error) {
        cleanupErrors.add(error);
        await _fault(cleanupErrors);
      }
      cleanupErrors.addAll(await _stopAll());
      if (policy.snapshot?.networkAllowed == true) {
        cleanupErrors.add(StateError('workspace_policy_changed_during_stop'));
      }
      if (cleanupErrors.isNotEmpty) await _fault(cleanupErrors);
      _mode = WorkspaceMode.local;
      throw WorkspaceRuntimeFailure(
        cause,
        cleanupErrors,
        nativeShutdownConfirmed:
            policy.nativeFaultConfirmed ||
            (policy.operational && !policy.snapshot!.networkAllowed),
      );
    }
  }

  Future<List<Object>> _stopAll() async {
    final errors = <Object>[];
    for (final step in _active.reversed.toList()) {
      try {
        await _runStep(step, 'stop', step.stop);
        _active.remove(step);
      } catch (error) {
        // Preserve failed owners so cleanup can be retried. Never start a
        // replacement while resources from a failed stop remain owned.
        errors.add(error);
      }
    }
    if (_active.isEmpty) _activeEpoch = null;
    return errors;
  }

  Future<void> _fault(List<Object> errors) async {
    try {
      await policy.fault();
    } catch (error) {
      errors.add(error);
    }
  }

  Future<void> _stopAfterRevocation() async {
    final errors = <Object>[];
    if (policy.operational && policy.snapshot!.networkAllowed) {
      // An external client may have re-entered online before this queued stop.
      try {
        await policy.switchMode(WorkspaceMode.local);
      } catch (error) {
        errors.add(error);
        await _fault(errors);
      }
    }
    if (!policy.operational && !policy.nativeFaultConfirmed) {
      await _fault(errors);
    }
    errors.addAll(await _stopAll());
    if (policy.snapshot?.networkAllowed == true) {
      errors.add(StateError('workspace_policy_changed_during_stop'));
    }
    _mode = WorkspaceMode.local;
    if (errors.isNotEmpty) {
      await _fault(errors);
      throw WorkspaceRuntimeFailure(
        StateError('workspace_runtime_stop_failed'),
        errors,
        nativeShutdownConfirmed: policy.nativeFaultConfirmed,
      );
    }
  }

  void _policyChanged() {
    _notify();
    final epoch = _activeEpoch;
    if (_closed || _transitioning || epoch == null) return;
    if (!policy.operational ||
        policy.snapshot!.activeMode != WorkspaceMode.online ||
        policy.snapshot!.epoch != epoch) {
      if (_invalidationEpoch == epoch) return;
      _invalidationEpoch = epoch;
      unawaited(
        _serialize(() async {
          // A queued invalidation cannot stop a subsequently activated epoch.
          if (_activeEpoch == epoch) await _stopAfterRevocation();
        }, operation: 'policyInvalidation').catchError((Object _) {}),
      );
    }
  }

  /// Terminal app-owner shutdown revokes without rewriting startup preferences.
  /// Revocation begins immediately, including while a producer start is pending.
  Future<void> close() {
    if (_closing != null) return _closing!;
    _closed = true;
    _notify();
    return _closing = _close();
  }

  Future<void> _close() async {
    final errors = <Object>[];
    await _fault(errors);
    await _pending;
    errors.addAll(await _stopAll());
    _mode = WorkspaceMode.local;
    if (errors.isNotEmpty) {
      _error = WorkspaceRuntimeFailure(
        StateError('workspace_runtime_closed'),
        errors,
        nativeShutdownConfirmed: policy.nativeFaultConfirmed,
      );
      _notify();
      throw _error!;
    }
    _notify();
  }

  /// Cleanup retry is permitted after a terminal fault/close; reopening is not.
  Future<void> retryCleanup() => _serialize(() async {
    if (operational) throw StateError('workspace_runtime_still_open');
    final errors = <Object>[];
    if (!policy.nativeFaultConfirmed) await _fault(errors);
    errors.addAll(await _stopAll());
    if (errors.isNotEmpty) {
      throw WorkspaceRuntimeFailure(
        StateError('workspace_runtime_cleanup_failed'),
        errors,
        nativeShutdownConfirmed: policy.nativeFaultConfirmed,
      );
    }
    _mode = WorkspaceMode.local;
  }, operation: 'retryCleanup');

  @override
  void dispose() {
    if (!_closed || _active.isNotEmpty || _busy) {
      throw StateError('workspace_runtime_close_before_dispose');
    }
    _disposed = true;
    _closed = true;
    policy.removeListener(_policyChanged);
    super.dispose();
  }
}

class WorkspaceRuntimeFailure implements Exception {
  WorkspaceRuntimeFailure(
    this.cause,
    List<Object> cleanupErrors, {
    required this.nativeShutdownConfirmed,
  }) : cleanupErrors = List.unmodifiable(cleanupErrors);
  final Object cause;
  final List<Object> cleanupErrors;
  final bool nativeShutdownConfirmed;
  @override
  String toString() => 'workspace_runtime_failed';
}
