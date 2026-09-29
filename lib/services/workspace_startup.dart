import 'workspace_service.dart';

/// Policy-first initialization for the forthcoming local-first app entry.
/// Producers must still enforce permits at their own transport boundaries.
class WorkspaceStartup {
  WorkspaceStartup({
    required this.openPolicy,
    required this.openLocal,
    required this.onlineSteps,
  });
  final Future<WorkspaceService> Function() openPolicy;
  final Future<void> Function() openLocal;
  final List<WorkspaceStartupStep> onlineSteps;
  Future<WorkspaceService>? _opening;
  Future<void>? _closing;
  bool _closed = false;
  final _active = <WorkspaceStartupStep>[];

  /// Terminal shutdown of this owner; request cancellation is still enforced
  /// by each producer. A running start must settle before its stop is called.
  Future<void> close() {
    _closed = true;
    return _closing ??= _close();
  }

  Future<void> _close() async {
    try {
      await _opening;
    } catch (error) {
      // Failed startup already performed rollback. Do not hide failed cleanup.
      if (error is WorkspaceStartupFailure) rethrow;
    }
    final errors = <Object>[];
    for (final step in _active.reversed) {
      try {
        await step.stop();
      } catch (error) {
        errors.add(error);
      }
    }
    _active.clear();
    if (errors.isNotEmpty) {
      throw WorkspaceStartupFailure(
        StateError('workspace_startup_closed'),
        List.unmodifiable(errors),
      );
    }
  }

  void _checkOpen() {
    if (_closed) throw StateError('workspace_startup_closed');
  }

  /// Deduplicates startup; failed attempts remain failed to avoid replaying
  /// partially initialized services. Retry requires a new lifecycle owner.
  Future<WorkspaceService> open() {
    if (_closed) return Future.error(StateError('workspace_startup_closed'));
    return _opening ??= _open();
  }

  Future<WorkspaceService> _open() async {
    _checkOpen();
    final policy = await openPolicy();
    _checkOpen();
    if (!policy.operational) throw StateError('workspace_startup_not_ready');
    await openLocal();
    _checkOpen();
    if (!policy.operational) throw StateError('workspace_startup_not_ready');
    if (policy.snapshot!.activeMode != WorkspaceMode.online) return policy;
    final attempted = <WorkspaceStartupStep>[];
    try {
      for (final step in onlineSteps) {
        _checkOpen();
        final permit = await policy.acquire(step.capability);
        if (!await policy.isCurrent(permit, step.capability)) {
          throw StateError('workspace_startup_permit_expired');
        }
        _checkOpen();
        // Register before starting: a failed start may already own resources.
        attempted.add(step);
        await step.start(policy, permit);
        _checkOpen();
        if (!await policy.isCurrent(permit, step.capability)) {
          throw StateError('workspace_startup_permit_expired');
        }
      }
    } catch (error, stack) {
      final cleanupErrors = <Object>[];
      for (final step in attempted.reversed) {
        try {
          await step.stop();
        } catch (cleanupError) {
          cleanupErrors.add(cleanupError);
        }
      }
      if (cleanupErrors.isNotEmpty) {
        throw WorkspaceStartupFailure(error, List.unmodifiable(cleanupErrors));
      }
      Error.throwWithStackTrace(error, stack);
    }
    _active.addAll(attempted);
    return policy;
  }
}

class WorkspaceStartupStep {
  const WorkspaceStartupStep(this.capability, this.start, {required this.stop});

  /// Must tolerate partial initialization and release only this step's resources.
  final Future<void> Function() stop;
  final WorkspaceNetworkCapability capability;
  final Future<void> Function(WorkspaceService, WorkspacePermit) start;
}

/// Cleanup failure remains observable; callers must not claim isolation succeeded.
class WorkspaceStartupFailure implements Exception {
  WorkspaceStartupFailure(this.cause, this.cleanupErrors);
  final Object cause;
  final List<Object> cleanupErrors;
  @override
  String toString() => 'workspace_startup_cleanup_failed';
}
