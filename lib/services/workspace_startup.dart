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
    for (final step in onlineSteps) {
      final permit = await policy.acquire(step.capability);
      if (!await policy.isCurrent(permit, step.capability)) {
        throw StateError('workspace_startup_permit_expired');
      }
      await step.start(policy, permit);
      // Do not start subsequent services after a mode change during startup.
      if (!await policy.isCurrent(permit, step.capability)) {
        throw StateError('workspace_startup_permit_expired');
      }
    }
    return policy;
  }
}

class WorkspaceStartupStep {
  const WorkspaceStartupStep(this.capability, this.start);
  final WorkspaceNetworkCapability capability;
  final Future<void> Function(WorkspaceService, WorkspacePermit) start;
}
