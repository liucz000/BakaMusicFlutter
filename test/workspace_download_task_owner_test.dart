import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('native download leases reject duplicate, old and missing ownership across reentry', () async {
    SharedPreferences.setMockInitialValues({});
    final bridge = await RustBridge.ensureCore();
    final policy = WorkspaceService.native(bridge);
    await policy.restore();
    addTearDown(() async {
      await policy.restoreLocalOnly();
      policy.dispose();
    });
    Future<dynamic> task(Map<String, Object?> command) =>
        bridge.callEntry('', '__workspaceDownloadTask', [
          {'version': 1, 'command': command},
        ]);
    expect(await task({'op': 'check', 'lease': 'unknown'}), false);
    await expectLater(
      task({'op': 'start', 'taskId': 'first', 'generation': '0'}),
      throwsA(isA<RustBridgeException>()),
    );
    await policy.unlock(confirmed: true);
    await policy.switchMode(WorkspaceMode.online);
    final original = await policy.acquire(WorkspaceNetworkCapability.download);
    final start = {
      'op': 'start',
      'taskId': 'first',
      'generation': '0',
      'permit': original.toNativeToken(),
    };
    final owned = await task(start) as Map;
    final lease = owned['lease'] as String;
    expect(owned['taskId'], 'first');
    expect(owned['generation'], '0');
    expect(await task({'op': 'check', 'lease': lease}), true);
    await expectLater(
      task({...start, 'generation': '1'}),
      throwsA(
        isA<RustBridgeException>().having(
          (e) => e.message,
          'duplicate owner',
          'workspace_download_task_active',
        ),
      ),
    );
    await policy.switchMode(WorkspaceMode.local);
    expect(await task({'op': 'check', 'lease': lease}), false);
    await policy.switchMode(WorkspaceMode.online);
    await expectLater(
      task(start),
      throwsA(
        isA<RustBridgeException>().having(
          (e) => e.message,
          'expired original task',
          'workspace_request_expired',
        ),
      ),
    );
    final fresh = await policy.acquire(WorkspaceNetworkCapability.download);
    final replacement = await task({
      ...start,
      'generation': '1',
      'permit': fresh.toNativeToken(),
    }) as Map;
    final replacementLease = replacement['lease'] as String;
    expect(replacementLease, isNot(lease));
    expect(await task({'op': 'release', 'lease': lease}), false);
    expect(await task({'op': 'check', 'lease': replacementLease}), true);
    expect(await task({'op': 'release', 'lease': replacementLease}), true);
    expect(await task({'op': 'release', 'lease': replacementLease}), false);
    expect(await task({'op': 'check', 'lease': replacementLease}), false);
  });
}
