import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/workspace_online_steps.dart';
import 'package:flutter_test/flutter_test.dart';

import 'workspace_service_test.dart' show NativeWorkspaceFixture;

class Poller extends Fake implements RustBridge {
  Future<bool> Function()? admission;
  int starts = 0, stops = 0;
  Map<String, dynamic>? permit;
  @override
  void startLxUpdates({
    Future<bool> Function()? admission,
    Map<String, dynamic>? workspacePermit,
  }) {
    permit = workspacePermit;
    starts++;
    this.admission = admission;
  }

  @override
  void stopLxUpdates() {
    stops++;
  }
}

void main() {
  test('LX production adapter binds one epoch and stops explicitly', () async {
    final native = NativeWorkspaceFixture();
    final policy = WorkspaceService(
      invoke: (command) async => native.call(command),
      read: () async => null,
      write: (_) async {},
    );
    addTearDown(() {
      policy.dispose();
      native.dispose();
    });
    await policy.restore();
    await policy.unlock(confirmed: true);
    await policy.switchMode(WorkspaceMode.online);
    final permit = await policy.acquire(WorkspaceNetworkCapability.update);
    final poller = Poller();
    final step = workspaceLxUpdatesStep(poller);
    await step.start(policy, permit);
    expect(poller.starts, 1);
    expect(poller.permit, permit.toNativeToken());
    expect(await poller.admission!(), isTrue);
    await policy.switchMode(WorkspaceMode.local);
    expect(await poller.admission!(), isFalse);
    await policy.switchMode(WorkspaceMode.online);
    expect(await poller.admission!(), isFalse);
    await expectLater(step.start(policy, permit), throwsStateError);
    expect(poller.starts, 1);
    await step.stop();
    expect(poller.stops, 1);
  });
}
