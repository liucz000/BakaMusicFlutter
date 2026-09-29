import '../rust/bridge.dart';
import 'workspace_service.dart';
import 'workspace_startup.dart';

/// Production LX polling adapter. Native transport policy remains mandatory;
/// stopping polling alone cannot cancel an already dispatched network request.
WorkspaceStartupStep workspaceLxUpdatesStep(RustBridge bridge) =>
    WorkspaceStartupStep(WorkspaceNetworkCapability.update, (
      policy,
      permit,
    ) async {
      if (!await policy.isCurrent(permit, WorkspaceNetworkCapability.update)) {
        throw StateError('workspace_startup_permit_expired');
      }
      bridge.startLxUpdates(
        admission: () =>
            policy.isCurrent(permit, WorkspaceNetworkCapability.update),
      );
    }, stop: () async => bridge.stopLxUpdates());
