import 'dart:convert';

import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/workspace_startup.dart';
import 'package:flutter_test/flutter_test.dart';

import 'workspace_service_test.dart' show NativeWorkspaceFixture;

void main() {
  test(
    'mode change during producer startup stops subsequent producers and replay',
    () async {
      final native = NativeWorkspaceFixture();
      final service = WorkspaceService(
        invoke: (command) async => native.call(command),
        read: () async => jsonEncode({
          'version': 1,
          'onlineUnlocked': true,
          'startupMode': 'rememberLast',
          'lastMode': 'online',
        }),
        write: (_) async {},
      );
      addTearDown(() {
        service.dispose();
        native.dispose();
      });
      var starts = 0;
      final startup = WorkspaceStartup(
        openPolicy: () async {
          await service.restore();
          return service;
        },
        openLocal: () async {},
        onlineSteps: [
          WorkspaceStartupStep(WorkspaceNetworkCapability.plugin, (
            policy,
            permit,
          ) async {
            starts++;
            await policy.restoreLocalOnly();
          }),
          WorkspaceStartupStep(WorkspaceNetworkCapability.update, (_, _) async {
            fail('must not start updates after relock');
          }),
        ],
      );
      await expectLater(startup.open(), throwsStateError);
      await expectLater(startup.open(), throwsStateError);
      expect(starts, 1);
      expect(service.snapshot!.networkAllowed, isFalse);
    },
  );
  test('policy failure never starts local or online producers', () async {
    final startup = WorkspaceStartup(
      openPolicy: () async {
        throw StateError('restore failed');
      },
      openLocal: () async {
        fail('policy must come first');
      },
      onlineSteps: [
        WorkspaceStartupStep(WorkspaceNetworkCapability.plugin, (_, _) async {
          fail('unexpected online');
        }),
      ],
    );
    await expectLater(startup.open(), throwsStateError);
  });

  for (final online in [false, true]) {
    test('policy is restored before producers; online=$online', () async {
      final native = NativeWorkspaceFixture();
      final events = <String>[];
      final service = WorkspaceService(
        invoke: (command) async => native.call(command),
        read: () async => online
            ? jsonEncode({
                'version': 1,
                'onlineUnlocked': true,
                'startupMode': 'rememberLast',
                'lastMode': 'online',
              })
            : null,
        write: (_) async {
          events.add('persist');
        },
      );
      final startup = WorkspaceStartup(
        openPolicy: () async {
          await service.restore();
          return service;
        },
        openLocal: () async {
          events.add('local');
        },
        onlineSteps: [
          WorkspaceStartupStep(WorkspaceNetworkCapability.plugin, (
            policy,
            permit,
          ) async {
            expect(
              await policy.isCurrent(permit, WorkspaceNetworkCapability.plugin),
              isTrue,
            );
            events.add('plugins');
          }),
        ],
      );
      final first = startup.open();
      expect(identical(first, startup.open()), isTrue);
      await first;
      expect(
        events,
        online ? ['persist', 'local', 'plugins'] : ['persist', 'local'],
      );
      service.dispose();
      native.dispose();
    });
  }
}
