import 'dart:convert';

import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/workspace_runtime.dart';
import 'package:baka_music/services/workspace_startup.dart';
import 'package:flutter_test/flutter_test.dart';

import 'workspace_service_test.dart' show NativeWorkspaceFixture;

void main() {
  for (final (startup, last, target) in [
    ('local', 'online', WorkspaceMode.local),
    ('rememberLast', 'online', WorkspaceMode.online),
    ('rememberLast', 'local', WorkspaceMode.local),
  ]) {
    test(
      'local bootstrap preserves $startup/$last until explicit runtime activation',
      () async {
        final native = NativeWorkspaceFixture();
        var stored = jsonEncode({
          'version': 1,
          'onlineUnlocked': true,
          'startupMode': startup,
          'lastMode': last,
        });
        final original = stored;
        final policy = WorkspaceService(
          localBootstrap: true,
          invoke: (command) async => native.call(command),
          read: () async => stored,
          write: (value) async {
            stored = value;
          },
        );
        await policy.restore();
        expect(jsonDecode(stored), jsonDecode(original));
        expect(policy.snapshot!.startupTarget, target);
        expect(policy.snapshot!.activeMode, WorkspaceMode.local);
        expect(policy.snapshot!.networkAllowed, false);
        await expectLater(
          policy.acquire(WorkspaceNetworkCapability.plugin),
          throwsStateError,
        );
        var starts = 0;
        final runtime = WorkspaceRuntime(
          policy: policy,
          onlineSteps: [
            WorkspaceStartupStep(WorkspaceNetworkCapability.plugin, (
              _,
              _,
            ) async {
              starts++;
            }, stop: () async {}),
          ],
        );
        try {
          expect(starts, 0);
          await runtime.activateRestoredMode();
          expect(runtime.mode, target);
          expect(starts, target == WorkspaceMode.online ? 1 : 0);
          expect(
            policy.snapshot!.networkAllowed,
            target == WorkspaceMode.online,
          );
        } finally {
          await runtime.close();
          runtime.dispose();
          policy.dispose();
          native.dispose();
        }
      },
    );
  }
  test('failed durable bootstrap write remains local and retry preserves online intent', () async {
    final native = NativeWorkspaceFixture();
    var stored = jsonEncode({
      'version': 1,
      'onlineUnlocked': true,
      'startupMode': 'rememberLast',
      'lastMode': 'online',
    });
    var fail = true;
    final policy = WorkspaceService(
      localBootstrap: true,
      invoke: (command) async => native.call(command),
      read: () async => stored,
      write: (value) async {
        if (fail) throw StateError('disk_full');
        stored = value;
      },
    );
    try {
      await expectLater(policy.restore(), throwsStateError);
      final pending = native.call({'op': 'snapshot'}) as Map;
      expect(pending['activeMode'], 'local');
      expect(pending['startupTarget'], 'online');
      expect(pending['activationPending'], true);
      expect(pending['networkAllowed'], false);
      fail = false;
      await policy.restore();
      expect(policy.operational, true);
      expect(policy.snapshot!.networkAllowed, false);
      expect(policy.snapshot!.startupTarget, WorkspaceMode.online);
      expect(jsonDecode(stored)['lastMode'], 'online');
    } finally {
      await policy.fault();
      policy.dispose();
      native.dispose();
    }
  });
}
