import 'workspace_queue_startup_test.dart' show runWorkspaceQueueStartupTest;

void main() {
  runWorkspaceQueueStartupTest(
    localOwner: true,
    online: false,
    unavailable: true,
  );
}
