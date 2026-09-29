import 'dart:async';
import 'dart:convert';

import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/workspace_startup.dart';
import 'package:flutter_test/flutter_test.dart';

import 'workspace_service_test.dart' show NativeWorkspaceFixture;

void main() {
  for (final (duringStart, failStop) in [
    (false, false),
    (true, false),
    (false, true),
  ]) {
    test(
      'terminal close reverses producers and blocks reopening; duringStart=$duringStart failStop=$failStop',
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
        final started = Completer<void>();
        final release = Completer<void>();
        final events = <String>[];
        final startup = WorkspaceStartup(
          openPolicy: () async {
            await service.restore();
            return service;
          },
          openLocal: () async {},
          onlineSteps: [
            WorkspaceStartupStep(WorkspaceNetworkCapability.plugin, (
              _,
              _,
            ) async {
              events.add('start A');
              started.complete();
              if (duringStart) await release.future;
            }, stop: () async => events.add('stop A')),
            WorkspaceStartupStep(
              WorkspaceNetworkCapability.update,
              (_, _) async {
                events.add('start B');
              },
              stop: () async {
                events.add('stop B');
                if (failStop) throw StateError('stop B failed');
              },
            ),
          ],
        );
        final opening = startup.open();
        final checked = duringStart
            ? expectLater(opening, throwsStateError)
            : opening;
        await started.future;
        if (!duringStart) await opening;
        final closing = startup.close();
        expect(identical(closing, startup.close()), isTrue);
        release.complete();
        await checked;
        if (failStop) {
          await expectLater(
            closing,
            throwsA(
              isA<WorkspaceStartupFailure>().having(
                (e) => e.cleanupErrors.length,
                'cleanup errors',
                1,
              ),
            ),
          );
        } else {
          await closing;
        }
        expect(
          events,
          duringStart
              ? ['start A', 'stop A']
              : ['start A', 'start B', 'stop B', 'stop A'],
        );
        await expectLater(startup.open(), throwsStateError);
      },
    );
  }

  for (final cleanupFails in [false, true]) {
    test(
      'partial startup rolls back all attempted steps; cleanup failure=$cleanupFails',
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
        final events = <String>[];
        final failure = StateError('start failed');
        final cleanupFailure = StateError('stop failed');
        final startup = WorkspaceStartup(
          openPolicy: () async {
            await service.restore();
            return service;
          },
          openLocal: () async {},
          onlineSteps: [
            WorkspaceStartupStep(
              WorkspaceNetworkCapability.plugin,
              (_, _) async {
                events.add('start A');
              },
              stop: () async {
                events.add('stop A');
              },
            ),
            WorkspaceStartupStep(
              WorkspaceNetworkCapability.update,
              (_, _) async {
                events.add('start B');
                throw failure;
              },
              stop: () async {
                events.add('stop B');
                if (cleanupFails) throw cleanupFailure;
              },
            ),
            WorkspaceStartupStep(
              WorkspaceNetworkCapability.download,
              (_, _) async {
                fail('must not start C');
              },
              stop: () async {
                fail('must not stop unstarted C');
              },
            ),
          ],
        );
        final matcher = cleanupFails
            ? isA<WorkspaceStartupFailure>()
                  .having((e) => e.cause, 'cause', same(failure))
                  .having((e) => e.cleanupErrors, 'cleanup errors', [
                    cleanupFailure,
                  ])
            : same(failure);
        await expectLater(startup.open(), throwsA(matcher));
        await expectLater(startup.open(), throwsA(matcher));
        expect(events, ['start A', 'start B', 'stop B', 'stop A']);
      },
    );
  }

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
          }, stop: () async {}),
          WorkspaceStartupStep(WorkspaceNetworkCapability.update, (_, _) async {
            fail('must not start updates after relock');
          }, stop: () async {}),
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
        }, stop: () async {}),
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
          }, stop: () async {}),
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
