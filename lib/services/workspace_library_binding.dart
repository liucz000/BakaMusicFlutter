import '../rust/bridge.dart';
import 'workspace_service.dart';

/// Application-lifetime admission for explicit imported-playlist refreshes.
/// The original cloud capability is captured before database/queue waits.
class WorkspaceLibraryBinding {
  WorkspaceLibraryBinding({required this.policy, required this.bridge}) {
    if (bridge.libraryPermitProvider != null ||
        bridge.libraryEpochProvider != null) {
      throw StateError('workspace_library_already_bound');
    }
    _provider = _acquire;
    _epoch = () => policy.snapshot?.epoch;
    bridge.libraryPermitProvider = _provider;
    bridge.libraryEpochProvider = _epoch;
  }
  final WorkspaceService policy;
  final RustBridge bridge;
  late final Future<Map<String, dynamic>> Function() _provider;
  late final String? Function() _epoch;
  bool _disposed = false;

  Future<Map<String, dynamic>> _acquire() async {
    final epoch = policy.snapshot?.epoch;
    final permit = await policy.acquire(
      WorkspaceNetworkCapability.cloudLibrary,
    );
    if (_disposed ||
        !identical(bridge.libraryPermitProvider, _provider) ||
        !identical(bridge.libraryEpochProvider, _epoch) ||
        epoch != policy.snapshot?.epoch ||
        !await policy.isCurrent(
          permit,
          WorkspaceNetworkCapability.cloudLibrary,
        )) {
      throw StateError('workspace_library_permit_expired');
    }
    return permit.toNativeToken();
  }

  void dispose() {
    if (_disposed) return;
    if (!policy.nativeFaultConfirmed &&
        (!policy.operational || policy.snapshot!.networkAllowed)) {
      throw StateError('workspace_library_revoke_before_dispose');
    }
    if (identical(bridge.libraryPermitProvider, _provider)) {
      bridge.libraryPermitProvider = null;
    }
    if (identical(bridge.libraryEpochProvider, _epoch)) {
      bridge.libraryEpochProvider = null;
    }
    _disposed = true;
  }
}
