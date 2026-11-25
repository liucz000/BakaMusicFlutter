import 'dart:async';
import 'dart:convert';

import 'package:baka_music/core/app_log.dart';
import 'package:baka_music/services/workspace_runtime.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/workspace_startup.dart';
import 'package:flutter_test/flutter_test.dart';

import 'workspace_service_test.dart' show NativeWorkspaceFixture;

class _Harness {
  final native = NativeWorkspaceFixture();
  final events = <String>[];
  final permits = <WorkspacePermit>[];
  final failStart = <String>{};
  final failStop = <String>{};
  bool failWrite = false;
  bool failFault = false;
  String? stored;
  Completer<void>? startBarrier;
  Completer<void>? stopBarrier;
  final startB = Completer<void>();
  final stopB = Completer<void>();
  late final WorkspaceService policy = WorkspaceService(
    invoke: (command) async {
      if (command['op'] == 'fault' && failFault) {
        throw StateError('fault_ack_lost');
      }
      return native.call(command);
    },
    read: () async => stored,
    write: (value) async {
      if (failWrite) throw StateError('disk_full');
      stored = value;
    },
  );
  late final WorkspaceRuntime runtime;

  Future<void> open({bool remembered = false, AppLog? log}) async {
    if (remembered) {
      stored = jsonEncode({
        'version': 1,
        'onlineUnlocked': true,
        'startupMode': 'rememberLast',
        'lastMode': 'online',
      });
    }
    await policy.restore();
    runtime = WorkspaceRuntime(
      policy: policy,
      log: log,
      onlineSteps: [
        for (final name in ['A', 'B'])
          WorkspaceStartupStep(
            WorkspaceNetworkCapability.download,
            (policy, permit) async {
              events.add('start $name');
              permits.add(permit);
              expect(
                await policy.isCurrent(
                  permit,
                  WorkspaceNetworkCapability.download,
                ),
                isTrue,
              );
              if (name == 'B') {
                if (!startB.isCompleted) startB.complete();
                await startBarrier?.future;
              }
              if (failStart.contains(name)) throw StateError('start $name');
            },
            stop: () async {
              events.add('stop $name');
              if (name == 'B') {
                if (!stopB.isCompleted) stopB.complete();
                await stopBarrier?.future;
              }
              if (failStop.contains(name)) throw StateError('stop $name');
            },
          ),
      ],
    );
    addTearDown(() async {
      failStop.clear();
      failFault = false;
      if (startBarrier?.isCompleted == false) startBarrier!.complete();
      if (stopBarrier?.isCompleted == false) stopBarrier!.complete();
      try {
        await runtime.close();
      } catch (_) {
        await runtime.retryCleanup();
      }
      runtime.dispose();
      policy.dispose();
      native.dispose();
    });
  }

  Future<void> online() async {
    await runtime.unlock(confirmed: true);
    await runtime.switchMode(WorkspaceMode.online);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'diagnostics retain start cause, cleanup errors and successful retry',
    () async {
      final entries = <Map<String, Object?>>[];
      final log = AppLog(
        command: (request) async {
          if (request['op'] == 'append') {
            entries.addAll(
              (request['entries'] as List).cast<Map<String, Object?>>(),
            );
          }
          return {};
        },
      );
      addTearDown(log.dispose);
      final h = _Harness();
      await h.open(log: log);
      await h.runtime.unlock(confirmed: true);
      h.failStart.add('B');
      h.failStop.add('B');
      await expectLater(
        h.runtime.switchMode(WorkspaceMode.online),
        throwsA(isA<WorkspaceRuntimeFailure>()),
      );
      await log.flush();
      final failed = entries.singleWhere(
        (entry) => entry['message'] == 'Workspace operation failed',
      );
      expect(failed['level'], 'ERROR');
      expect(failed['tag'], 'Workspace');
      expect(failed['detail'], contains('operation=switch:online'));
      expect(failed['detail'], contains('cause=Bad state: start B'));
      expect(failed['detail'], contains('cleanupErrors=[Bad state: stop B]'));
      expect(failed['detail'], contains('nativeShutdownConfirmed=true'));
      final producerFailures = entries
          .where((entry) => entry['message'] == 'Workspace producer failed')
          .toList();
      expect(producerFailures, hasLength(2));
      expect(producerFailures.first['detail'], contains('action=start'));
      expect(producerFailures.first['detail'], contains('start B'));
      expect(producerFailures.last['detail'], contains('action=stop'));
      expect(producerFailures.last['detail'], contains('stop B'));
      expect(
        producerFailures.first['detail'],
        contains('workspace_runtime_test.dart'),
      );
      h.failStop.clear();
      await h.runtime.retryCleanup();
      await log.flush();
      expect(entries.last['message'], 'Workspace operation completed');
      expect(entries.last['detail'], contains('operation=retryCleanup'));
    },
  );

  test(
    'diagnostics cover policy write failure before any producer starts',
    () async {
      final entries = <Map<String, Object?>>[];
      final log = AppLog(
        command: (request) async {
          if (request['op'] == 'append') {
            entries.addAll(
              (request['entries'] as List).cast<Map<String, Object?>>(),
            );
          }
          return {};
        },
      );
      addTearDown(log.dispose);
      final h = _Harness();
      await h.open(log: log);
      await h.online();
      h.failWrite = true;
      await expectLater(
        h.runtime.switchMode(WorkspaceMode.local),
        throwsStateError,
      );
      await log.flush();
      final failed = entries.singleWhere(
        (entry) => entry['message'] == 'Workspace operation failed',
      );
      expect(failed['detail'], contains('operation=switch:local'));
      expect(failed['detail'], contains('disk_full'));
      expect(failed['detail'], contains('visible=online; policy=online'));
      expect(failed['detail'], contains('workspace_runtime_test.dart'));
      expect(h.runtime.mode, WorkspaceMode.online);
      expect(h.events, ['start A', 'start B']);
      h.failWrite = false;
      await h.runtime.switchMode(WorkspaceMode.local);
      await log.flush();
      expect(entries.last['message'], 'Workspace operation completed');
      expect(entries.last['detail'], contains('operation=switch:local'));
      expect(entries.last['detail'], contains('visible=local; policy=local'));
    },
  );

  test(
    'unlock only persists intent; repeated switches own fresh permits',
    () async {
      final h = _Harness();
      await h.open();
      await expectLater(h.runtime.unlock(confirmed: false), throwsStateError);
      expect(h.policy.snapshot!.onlineUnlocked, isFalse);
      await h.runtime.unlock(confirmed: true);
      await h.runtime.setStartupMode(WorkspaceStartupMode.rememberLast);
      expect(h.events, isEmpty);
      expect(h.policy.snapshot!.networkAllowed, isFalse);
      await h.runtime.switchMode(WorkspaceMode.online);
      expect(h.runtime.mode, WorkspaceMode.online);
      final old = h.permits.first;
      await h.runtime.switchMode(WorkspaceMode.online);
      expect(h.events, ['start A', 'start B']);
      await h.runtime.switchMode(WorkspaceMode.local);
      expect(h.events, ['start A', 'start B', 'stop B', 'stop A']);
      expect(
        await h.policy.isCurrent(old, WorkspaceNetworkCapability.download),
        isFalse,
      );
      await h.runtime.switchMode(WorkspaceMode.online);
      expect(h.events.length, 6);
      expect(
        await h.policy.isCurrent(
          h.permits.last,
          WorkspaceNetworkCapability.download,
        ),
        isTrue,
      );
    },
  );

  test(
    'remembered policy starts no producer until explicit activation',
    () async {
      final h = _Harness();
      await h.open(remembered: true);
      expect(h.events, isEmpty);
      expect(h.runtime.mode, WorkspaceMode.local);
      await h.runtime.activateRestoredMode();
      expect(h.events, ['start A', 'start B']);
      final saved = h.stored;
      await h.runtime.close();
      expect(h.stored, saved);
      expect(h.policy.nativeFaultConfirmed, isTrue);
    },
  );

  test(
    'local revokes before draining; queued online waits for reverse stop',
    () async {
      final h = _Harness();
      await h.open();
      await h.online();
      h.stopBarrier = Completer<void>();
      final local = h.runtime.switchMode(WorkspaceMode.local);
      await h.stopB.future;
      expect(h.runtime.busy, isTrue);
      expect(h.runtime.mode, WorkspaceMode.online);
      expect(
        await h.policy.isCurrent(
          h.permits.last,
          WorkspaceNetworkCapability.download,
        ),
        isFalse,
      );
      final online = h.runtime.switchMode(WorkspaceMode.online);
      expect(h.events, ['start A', 'start B', 'stop B']);
      h.stopBarrier!.complete();
      await local;
      await online;
      expect(h.events, [
        'start A',
        'start B',
        'stop B',
        'stop A',
        'start A',
        'start B',
      ]);
    },
  );

  test('external reentry during stop cannot leave online transport behind local UI', () async {
    final h = _Harness();
    await h.open();
    await h.online();
    h.stopBarrier = Completer<void>();
    final local = h.runtime.switchMode(WorkspaceMode.local);
    final rejected = expectLater(
      local,
      throwsA(isA<WorkspaceRuntimeFailure>()),
    );
    await h.stopB.future;
    await h.policy.switchMode(WorkspaceMode.online);
    h.stopBarrier!.complete();
    await rejected;
    expect(h.events, ['start A', 'start B', 'stop B', 'stop A']);
    expect(h.runtime.mode, WorkspaceMode.local);
    expect(h.policy.nativeFaultConfirmed, isTrue);
    expect(h.policy.snapshot!.networkAllowed, isFalse);
  });

  test(
    'partial start revokes and rolls back every attempted owner then can retry',
    () async {
      final h = _Harness();
      await h.open();
      h.failStart.add('B');
      await h.runtime.unlock(confirmed: true);
      await expectLater(
        h.runtime.switchMode(WorkspaceMode.online),
        throwsA(
          isA<WorkspaceRuntimeFailure>().having(
            (e) => e.cleanupErrors,
            'cleanup',
            isEmpty,
          ),
        ),
      );
      expect(h.events, ['start A', 'start B', 'stop B', 'stop A']);
      expect(h.runtime.mode, WorkspaceMode.local);
      expect(h.policy.snapshot!.networkAllowed, isFalse);
      expect(h.policy.operational, isTrue);
      h.failStart.clear();
      await h.runtime.switchMode(WorkspaceMode.online);
      expect(h.events.length, 6);
    },
  );

  test('failed stop faults native and retains only failed owner for explicit retry', () async {
    final h = _Harness();
    await h.open();
    await h.online();
    h.failStop.add('B');
    await expectLater(
      h.runtime.switchMode(WorkspaceMode.local),
      throwsA(
        isA<WorkspaceRuntimeFailure>().having(
          (e) => e.nativeShutdownConfirmed,
          'native',
          isTrue,
        ),
      ),
    );
    expect(h.events, ['start A', 'start B', 'stop B', 'stop A']);
    expect(h.runtime.hasPendingCleanup, isTrue);
    expect(h.runtime.operational, isFalse);
    await expectLater(
      h.runtime.switchMode(WorkspaceMode.online),
      throwsStateError,
    );
    h.failStop.clear();
    await h.runtime.retryCleanup();
    expect(h.events.last, 'stop B');
    expect(h.events.length, 5);
    expect(h.runtime.hasPendingCleanup, isFalse);
  });

  test(
    'external policy revocation drains owner without duplicate stop',
    () async {
      final h = _Harness();
      await h.open();
      await h.online();
      await h.policy.switchMode(WorkspaceMode.local);
      await h.runtime.switchMode(WorkspaceMode.local);
      expect(h.events, ['start A', 'start B', 'stop B', 'stop A']);
      expect(h.runtime.mode, WorkspaceMode.local);
    },
  );

  test('close during pending start revokes immediately and preserves device preference', () async {
    final h = _Harness();
    await h.open(remembered: true);
    h.startBarrier = Completer<void>();
    final opening = h.runtime.activateRestoredMode();
    final rejected = expectLater(
      opening,
      throwsA(isA<WorkspaceRuntimeFailure>()),
    );
    await h.startB.future;
    final closing = h.runtime.close();
    // This native query is serialized after the fault command from close.
    expect(
      await h.policy.isCurrent(
        h.permits.last,
        WorkspaceNetworkCapability.download,
      ),
      isFalse,
    );
    h.startBarrier!.complete();
    await rejected;
    await closing;
    expect(h.events, ['start A', 'start B', 'stop B', 'stop A']);
    expect(jsonDecode(h.stored!)['lastMode'], 'online');
    await expectLater(
      h.runtime.switchMode(WorkspaceMode.online),
      throwsStateError,
    );
  });

  test(
    'external local-online reentry cannot complete an old pending activation',
    () async {
      final h = _Harness();
      await h.open();
      await h.runtime.unlock(confirmed: true);
      h.startBarrier = Completer<void>();
      final opening = h.runtime.switchMode(WorkspaceMode.online);
      final rejected = expectLater(
        opening,
        throwsA(isA<WorkspaceRuntimeFailure>()),
      );
      await h.startB.future;
      await h.policy.switchMode(WorkspaceMode.local);
      await h.policy.switchMode(WorkspaceMode.online);
      h.startBarrier!.complete();
      await rejected;
      expect(h.events, ['start A', 'start B', 'stop B', 'stop A']);
      expect(h.runtime.mode, WorkspaceMode.local);
      expect(h.policy.snapshot!.activeMode, WorkspaceMode.local);
      expect(
        await h.policy.isCurrent(
          h.permits.last,
          WorkspaceNetworkCapability.download,
        ),
        isFalse,
      );
    },
  );

  test('failed durable local switch keeps visible online and does not stop its owner', () async {
    final h = _Harness();
    await h.open();
    await h.online();
    h.failWrite = true;
    await expectLater(
      h.runtime.switchMode(WorkspaceMode.local),
      throwsStateError,
    );
    expect(h.runtime.mode, WorkspaceMode.online);
    expect(h.events, ['start A', 'start B']);
    expect(
      await h.policy.isCurrent(
        h.permits.last,
        WorkspaceNetworkCapability.download,
      ),
      isTrue,
    );
    h.failWrite = false;
    await h.runtime.switchMode(WorkspaceMode.local);
    expect(h.events.length, 4);
  });

  test(
    'rollback persistence failure still faults native before draining',
    () async {
      final h = _Harness();
      await h.open();
      await h.runtime.unlock(confirmed: true);
      h.startBarrier = Completer<void>();
      h.failStart.add('B');
      final opening = h.runtime.switchMode(WorkspaceMode.online);
      final rejected = expectLater(
        opening,
        throwsA(isA<WorkspaceRuntimeFailure>()),
      );
      await h.startB.future;
      h.failWrite = true;
      h.startBarrier!.complete();
      await rejected;
      expect(h.policy.nativeFaultConfirmed, isTrue);
      expect(h.events, ['start A', 'start B', 'stop B', 'stop A']);
      expect(h.policy.snapshot!.networkAllowed, isFalse);
    },
  );

  test('failed native fault stays unconfirmed; cleanup retry reattempts revocation', () async {
    final h = _Harness();
    await h.open();
    await h.online();
    h.failStop.add('B');
    h.failFault = true;
    await expectLater(
      h.runtime.switchMode(WorkspaceMode.local),
      throwsA(
        isA<WorkspaceRuntimeFailure>().having(
          (e) => e.nativeShutdownConfirmed,
          'native',
          isFalse,
        ),
      ),
    );
    expect(h.policy.nativeFaultConfirmed, isFalse);
    expect(h.runtime.operational, isFalse);
    h.failFault = false;
    h.failStop.clear();
    await h.runtime.retryCleanup();
    expect(h.policy.nativeFaultConfirmed, isTrue);
    expect(h.runtime.hasPendingCleanup, isFalse);
  });
}
