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

  /// Deduplicates startup; failed attempts remain failed to avoid replaying
  /// partially initialized services. Retry requires a new lifecycle owner.
  Future<WorkspaceService> open() => _opening ??= _open();

  Future<WorkspaceService> _open() async {
    final policy = await openPolicy();
    if (!policy.operational) throw StateError('workspace_startup_not_ready');
    await openLocal();
    if (!policy.operational) throw StateError('workspace_startup_not_ready');
    if (policy.snapshot!.activeMode != WorkspaceMode.online) return policy;
    final attempted = <WorkspaceStartupStep>[];
    try {
      for (final step in onlineSteps) {
        final permit = await policy.acquire(step.capability);
        if (!await policy.isCurrent(permit, step.capability)) {
          throw StateError('workspace_startup_permit_expired');
        }
        // Register before starting: a failed start may already own resources.
        attempted.add(step);
        await step.start(policy, permit);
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
