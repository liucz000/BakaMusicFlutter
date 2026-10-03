import '../download/download_service.dart';
import '../download/workspace_download_session.dart';
import 'quality_resolver.dart';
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
        workspacePermit: permit.toNativeToken(),
        admission: () =>
            policy.isCurrent(permit, WorkspaceNetworkCapability.update),
      );
    }, stop: () async => bridge.stopLxUpdates());

/// The managed owner keeps the persisted queue but stops producers on shutdown.
/// main must opt into this step as part of the complete policy-first startup.
WorkspaceStartupStep workspaceDownloadsStep(
  QualityResolver resolver,
  RustBridge bridge,
) {
  DownloadService? owner;
  WorkspaceDownloadSession? session;
  return WorkspaceStartupStep(
    WorkspaceNetworkCapability.download,
    (policy, permit) async {
      session = await WorkspaceDownloadSession.open(policy, permit);
      owner = await DownloadService.open(
        resolver,
        bridge,
        workspace: session,
        onOwned: (value) => owner = value,
      );
    },
    stop: () async {
      session?.close();
      await owner?.suspendWorkspace();
    },
  );
}
