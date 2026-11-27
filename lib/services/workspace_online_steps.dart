import '../download/download_service.dart';
import '../download/workspace_download_session.dart';
import 'quality_resolver.dart';
import '../rust/bridge.dart';
import 'workspace_service.dart';
import 'workspace_startup.dart';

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
