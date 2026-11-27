import '../rust/bridge.dart';
import 'workspace_service.dart';
import 'workspace_startup.dart';

/// Captures the application policy before plugin registry worker dispatch.
/// Native policy transitions own cancellation and stop the actual contexts.
class WorkspacePluginBinding {
  WorkspacePluginBinding({required this.policy, required this.bridge}) {
    if (bridge.pluginPermitProvider != null) {
      throw StateError('workspace_plugin_already_bound');
    }
    _provider = _acquire;
    bridge.pluginPermitProvider = _provider;
  }

  final WorkspaceService policy;
  final RustBridge bridge;
  late final Future<Map<String, dynamic>> Function() _provider;
  bool _disposed = false;

  Future<Map<String, dynamic>> _acquire() async {
    final epoch = policy.snapshot?.epoch;
    final permit = await policy.acquire(WorkspaceNetworkCapability.plugin);
    await _check(permit);
    if (epoch != policy.snapshot?.epoch) {
      throw StateError('workspace_plugin_permit_expired');
    }
    return permit.toNativeToken();
  }

  Future<void> _check(WorkspacePermit permit) async {
    if (_disposed ||
        !identical(bridge.pluginPermitProvider, _provider) ||
        !await policy.isCurrent(permit, WorkspaceNetworkCapability.plugin)) {
      throw StateError('workspace_plugin_permit_expired');
    }
  }

  /// Startup/runtime steps pass their original permit without reacquiring it.
  Future<void> restore(WorkspacePermit permit) async {
    await _check(permit);
    await bridge.restorePluginNetwork(workspacePermit: permit.toNativeToken());
    await _check(permit);
    await bridge.restorePlugins(workspacePermit: permit.toNativeToken());
    await _check(permit);
  }

  /// WorkspaceRuntime commits revocation before invoking this stop hook.
  WorkspaceStartupStep runtimeStep() => WorkspaceStartupStep(
    WorkspaceNetworkCapability.plugin,
    (_, permit) => restore(permit),
    stop: () async {
      if (!policy.nativeFaultConfirmed &&
          (!policy.operational || policy.snapshot!.networkAllowed)) {
        throw StateError('workspace_plugin_stop_before_revocation');
      }
      final profile = await bridge.callEntry('', '__startupProfile', []) as Map;
      final states = profile['runtimeStates'] as Map;
      if (states.values.any((value) => (value as Map)['state'] != 'stopped')) {
        throw StateError('workspace_plugin_shutdown_unconfirmed');
      }
    },
  );

  void dispose() {
    if (_disposed) return;
    if (!policy.nativeFaultConfirmed &&
        (!policy.operational || policy.snapshot!.networkAllowed)) {
      throw StateError('workspace_plugin_revoke_before_dispose');
    }
    _disposed = true;
    if (identical(bridge.pluginPermitProvider, _provider)) {
      bridge.pluginPermitProvider = null;
    }
  }
}
