import '../rust/bridge.dart';
import 'workspace_service.dart';

/// Binds source resolution and native prefetch to the application policy.
/// Platform audio streaming still needs its own transport/lifecycle boundary.
class WorkspacePlaybackBinding {
  WorkspacePlaybackBinding({required this.policy, required this.bridge}) {
    if (bridge.playbackPermitProvider != null) {
      throw StateError('playback_workspace_already_bound');
    }
    _provider = _acquire;
    bridge.playbackPermitProvider = _provider;
  }

  final WorkspaceService policy;
  final RustBridge bridge;
  late final Future<Map<String, dynamic>> Function() _provider;
  bool _disposed = false;

  Future<Map<String, dynamic>> _acquire() async {
    final epoch = policy.snapshot?.epoch;
    final permit = await policy.acquire(WorkspaceNetworkCapability.stream);
    if (_disposed ||
        !identical(bridge.playbackPermitProvider, _provider) ||
        epoch != policy.snapshot?.epoch ||
        !await policy.isCurrent(permit, WorkspaceNetworkCapability.stream)) {
      throw StateError('playback_workspace_permit_expired');
    }
    return permit.toNativeToken();
  }

  void dispose() {
    if (_disposed) return;
    if (!policy.nativeFaultConfirmed &&
        (!policy.operational || policy.snapshot!.networkAllowed)) {
      throw StateError('playback_workspace_revoke_before_dispose');
    }
    _disposed = true;
    if (identical(bridge.playbackPermitProvider, _provider)) {
      bridge.playbackPermitProvider = null;
    }
  }
}
