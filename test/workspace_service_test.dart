import 'dart:async';
import 'dart:convert';
import 'dart:ffi';

import 'package:baka_music/rust/native_library.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';

/// Actual C ABI, isolated engine per test. No fake Rust transition rules.
class NativeWorkspaceFixture {
  NativeWorkspaceFixture({Map<String, String> sources = const {}}) {
    final input = jsonEncode(sources).toNativeUtf8();
    try {
      engine = _new(input);
      if (engine == nullptr) throw StateError(_errorText());
    } finally {
      malloc.free(input);
    }
  }

  static final _new = bakaNativeLibrary
      .lookupFunction<
        Pointer<Void> Function(Pointer<Utf8>),
        Pointer<Void> Function(Pointer<Utf8>)
      >('baka_engine_new');
  static final _freeEngine = bakaNativeLibrary
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('baka_engine_free');
  static final _freeString = bakaNativeLibrary
      .lookupFunction<
        Void Function(Pointer<Utf8>),
        void Function(Pointer<Utf8>)
      >('baka_string_free');
  static final _error = bakaNativeLibrary
      .lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
        'baka_last_error',
      );
  static final _call = bakaNativeLibrary
      .lookupFunction<
        Pointer<Utf8> Function(
          Pointer<Void>,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Pointer<Utf8>,
        ),
        Pointer<Utf8> Function(
          Pointer<Void>,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Pointer<Utf8>,
        )
      >('baka_call');
  late final Pointer<Void> engine;

  static String _errorText() {
    final error = _error();
    if (error == nullptr) return 'native_error';
    try {
      return error.toDartString();
    } finally {
      _freeString(error);
    }
  }

  Object? call(Map<String, Object?> command, {String platform = ''}) =>
      envelope([
        {'version': 1, 'command': command},
      ], platform: platform);

  Object? envelope(List<Object?> args, {String platform = ''}) =>
      invokeAt(engine.address, platform, '__workspace', args);

  static Object? invokeAt(
    int address,
    String platform,
    String entry,
    Object args,
  ) {
    final p = platform.toNativeUtf8();
    final e = entry.toNativeUtf8();
    final a = jsonEncode(args).toNativeUtf8();
    Pointer<Utf8> result = nullptr;
    try {
      result = _call(Pointer<Void>.fromAddress(address), p, e, a);
      if (result == nullptr) throw StateError(_errorText());
      return jsonDecode(result.toDartString());
    } finally {
      malloc.free(p);
      malloc.free(e);
      malloc.free(a);
      if (result != nullptr) _freeString(result);
    }
  }

  void dispose() => _freeEngine(engine);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late NativeWorkspaceFixture native;
  late WorkspaceService service;
  String? stored;
  int writes = 0;
  bool failWrite = false;
  bool failCommit = false;
  bool loseCommitResponse = false;
  bool failSnapshot = false;
  bool failReconciliation = false;
  bool failFault = false;
  bool loseActivationResponse = false;
  bool loseFaultResponse = false;
  int faultCalls = 0;
  Completer<void>? writeBarrier;

  setUp(() {
    native = NativeWorkspaceFixture();
    stored = null;
    writes = 0;
    failWrite = false;
    failCommit = false;
    loseCommitResponse = false;
    failSnapshot = false;
    failReconciliation = false;
    failFault = false;
    loseActivationResponse = false;
    loseFaultResponse = false;
    faultCalls = 0;
    writeBarrier = null;
    service = WorkspaceService(
      invoke: (command) async {
        if (command['op'] == 'snapshot' && failSnapshot) {
          throw StateError('snapshot_lost');
        }
        if (command['op'] == 'fault') {
          faultCalls++;
          if (failFault) throw StateError('fault_channel_failed');
        }
        if (command['op'] == 'commit' && failCommit) {
          if (failReconciliation) failSnapshot = true;
          throw StateError('commit_failed');
        }
        final result = native.call(command);
        if (command['op'] == 'activateRestored' && loseActivationResponse) {
          throw StateError('activation_response_lost');
        }
        if (command['op'] == 'fault' && loseFaultResponse && faultCalls == 1) {
          throw StateError('fault_response_lost');
        }
        if (command['op'] == 'commit' && loseCommitResponse) {
          throw StateError('response_lost');
        }
        return result;
      },
      read: () async => stored,
      write: (value) async {
        await writeBarrier?.future;
        if (failWrite) throw StateError('disk_full');
        writes++;
        stored = value;
      },
    );
  });
  tearDown(() {
    service.dispose();
    native.dispose();
  });

  test('defaults are restored locally and restore is idempotent', () async {
    expect(service.operational, isFalse);
    await service.restore();
    expect(service.snapshot!.activeMode, WorkspaceMode.local);
    expect(service.snapshot!.onlineUnlocked, isFalse);
    expect(service.snapshot!.networkAllowed, isFalse);
    expect(jsonDecode(stored!)['version'], 1);
    await service.restore();
    expect(writes, 1);
  });

  test('mutations before restore are rejected', () async {
    await expectLater(service.unlock(confirmed: true), throwsStateError);
    expect(stored, isNull);
  });

  test(
    'unlock requires confirmation and never implicitly goes online',
    () async {
      await service.restore();
      await expectLater(
        service.switchMode(WorkspaceMode.online),
        throwsStateError,
      );
      await expectLater(service.unlock(confirmed: false), throwsStateError);
      expect(writes, 1);
      await service.unlock(confirmed: true);
      expect(service.snapshot!.onlineUnlocked, isTrue);
      expect(service.snapshot!.networkAllowed, isFalse);
      await service.switchMode(WorkspaceMode.online);
      expect(service.snapshot!.networkAllowed, isTrue);
    },
  );

  test(
    'explicit legacy local startup survives previous online session',
    () async {
      stored = jsonEncode({
        'version': 1,
        'onlineUnlocked': true,
        'startupMode': 'local',
        'lastMode': 'online',
      });
      await service.restore();
      expect(service.snapshot!.onlineUnlocked, isTrue);
      expect(service.snapshot!.activeMode, WorkspaceMode.local);
    },
  );

  test(
    'confirmed unlock defaults next startup online even after switching local',
    () async {
      await service.restore();
      await service.unlock(confirmed: true);
      expect(service.snapshot!.activeMode, WorkspaceMode.local);
      expect(service.snapshot!.networkAllowed, false);
      expect(service.snapshot!.startupMode, WorkspaceStartupMode.online);
      await service.switchMode(WorkspaceMode.online);
      await service.switchMode(WorkspaceMode.local);
      final nextNative = NativeWorkspaceFixture();
      final next = WorkspaceService(
        invoke: (command) async => nextNative.call(command),
        read: () async => stored,
        write: (value) async => stored = value,
        localBootstrap: true,
      );
      try {
        await next.restore();
        expect(next.snapshot!.activeMode, WorkspaceMode.local);
        expect(next.snapshot!.startupTarget, WorkspaceMode.online);
        expect(next.snapshot!.networkAllowed, false);
        await next.switchMode(WorkspaceMode.online);
        expect(next.snapshot!.networkAllowed, true);
      } finally {
        next.dispose();
        nextNative.dispose();
      }
    },
  );

  test('explicit remember-last restores online', () async {
    stored = jsonEncode({
      'version': 1,
      'onlineUnlocked': true,
      'startupMode': 'rememberLast',
      'lastMode': 'online',
    });
    await service.restore();
    expect(service.snapshot!.activeMode, WorkspaceMode.online);
  });

  for (final bad in [
    'broken JSON',
    'null',
    '{}',
    '{"version":99}',
    '{"version":1,"onlineUnlocked":false,"startupMode":"rememberLast","lastMode":"online"}',
  ]) {
    test('invalid preference $bad recovers to local defaults', () async {
      stored = bad;
      await service.restore();
      expect(service.snapshot!.recoveredInvalidPreferences, isTrue);
      expect(service.snapshot!.networkAllowed, isFalse);
      expect(jsonDecode(stored!)['onlineUnlocked'], false);
    });
  }

  test('same mode does not write preferences again', () async {
    await service.restore();
    await service.switchMode(WorkspaceMode.local);
    expect(writes, 1);
  });

  test(
    'disk failure leaves native state and UI unchanged; retry succeeds',
    () async {
      await service.restore();
      final before = service.snapshot;
      final oldStorage = stored;
      failWrite = true;
      await expectLater(service.unlock(confirmed: true), throwsStateError);
      expect(service.snapshot, same(before));
      expect(stored, oldStorage);
      expect(
        (native.call({'op': 'snapshot'})
            as Map)['preferences']['onlineUnlocked'],
        false,
      );
      failWrite = false;
      await service.unlock(confirmed: true);
      expect(service.snapshot!.onlineUnlocked, isTrue);
    },
  );

  test('failed restore write can retry without restoring Rust twice', () async {
    failWrite = true;
    await expectLater(service.restore(), throwsStateError);
    expect(service.operational, isFalse);
    failWrite = false;
    await service.restore();
    expect(service.operational, isTrue);
    expect(service.snapshot!.revision, '1');
  });

  test(
    'remember-online write failure leaves native dormant until retry',
    () async {
      stored = jsonEncode({
        'version': 1,
        'onlineUnlocked': true,
        'startupMode': 'rememberLast',
        'lastMode': 'online',
      });
      failWrite = true;
      await expectLater(service.restore(), throwsStateError);
      final dormant = native.call({'op': 'snapshot'}) as Map;
      expect(dormant['activeMode'], 'online');
      expect(dormant['activationPending'], true);
      expect(dormant['networkAllowed'], false);
      expect(
        () => native.call({'op': 'permit', 'capability': 'plugin'}),
        throwsStateError,
      );
      expect(service.operational, isFalse);
      failWrite = false;
      await service.restore();
      expect(service.operational, isTrue);
      expect(service.snapshot!.activationPending, isFalse);
      expect(service.snapshot!.networkAllowed, isTrue);
      expect(service.snapshot!.revision, '1');
    },
  );

  test(
    'lost activation response faults native instead of leaving online orphan',
    () async {
      stored = jsonEncode({
        'version': 1,
        'onlineUnlocked': true,
        'startupMode': 'rememberLast',
        'lastMode': 'online',
      });
      loseActivationResponse = true;
      await expectLater(service.restore(), throwsStateError);
      expect(service.operational, isFalse);
      expect(service.nativeFaultConfirmed, isTrue);
      expect((native.call({'op': 'snapshot'}) as Map)['networkAllowed'], false);
    },
  );

  test('owner disposed during startup write never activates', () async {
    final enteredWrite = Completer<void>();
    final releaseWrite = Completer<void>();
    final owner = WorkspaceService(
      invoke: (command) async => native.call(command),
      read: () async => jsonEncode({
        'version': 1,
        'onlineUnlocked': true,
        'startupMode': 'rememberLast',
        'lastMode': 'online',
      }),
      write: (_) async {
        enteredWrite.complete();
        await releaseWrite.future;
      },
    );
    final restoring = owner.restore();
    final rejected = expectLater(restoring, throwsStateError);
    await enteredWrite.future;
    expect((native.call({'op': 'snapshot'}) as Map)['networkAllowed'], false);
    owner.dispose();
    releaseWrite.complete();
    await rejected;
    expect((native.call({'op': 'snapshot'}) as Map)['faulted'], true);
  });

  test('owner disposed while activation returns closes native again', () async {
    late WorkspaceService owner;
    owner = WorkspaceService(
      invoke: (command) async {
        final result = native.call(command);
        if (command['op'] == 'activateRestored') owner.dispose();
        return result;
      },
      read: () async => jsonEncode({
        'version': 1,
        'onlineUnlocked': true,
        'startupMode': 'rememberLast',
        'lastMode': 'online',
      }),
      write: (_) async {},
    );
    await expectLater(owner.restore(), throwsStateError);
    expect(owner.nativeFaultConfirmed, isTrue);
    expect((native.call({'op': 'snapshot'}) as Map)['networkAllowed'], false);
  });

  test(
    'failed commit reconciles persisted preferences to native state',
    () async {
      await service.restore();
      failCommit = true;
      await expectLater(service.unlock(confirmed: true), throwsStateError);
      expect(jsonDecode(stored!)['onlineUnlocked'], false);
      expect(service.snapshot!.onlineUnlocked, isFalse);
      expect(service.operational, isTrue);
    },
  );

  test(
    'lost response reconciles to committed state instead of rolling it back',
    () async {
      await service.restore();
      loseCommitResponse = true;
      await expectLater(service.unlock(confirmed: true), throwsStateError);
      expect(service.snapshot!.onlineUnlocked, isTrue);
      expect(jsonDecode(stored!)['onlineUnlocked'], true);
    },
  );

  test(
    'unrecoverable reconciliation faults service and denies future work',
    () async {
      await service.restore();
      // Trigger snapshot failure only after the prepare/storage phases.
      service.dispose();
      service = WorkspaceService(
        read: () async => stored,
        write: (value) async {
          stored = value;
        },
        invoke: (command) async {
          if (command['op'] == 'commit') {
            failSnapshot = true;
            throw StateError('commit_failed');
          }
          if (command['op'] == 'snapshot' && failSnapshot) {
            throw StateError('lost');
          }
          return native.call(command);
        },
      );
      await service.restore();
      await expectLater(service.unlock(confirmed: true), throwsStateError);
      expect(service.operational, isFalse);
      await expectLater(
        service.acquire(WorkspaceNetworkCapability.plugin),
        throwsStateError,
      );
      await expectLater(service.restore(), throwsStateError);
    },
  );

  for (final lostResponse in [false, true]) {
    test(
      'online reconciliation fault closes native; lost ack=$lostResponse',
      () async {
        await service.restore();
        await service.unlock(confirmed: true);
        await service.switchMode(WorkspaceMode.online);
        final ticket = native.call({'op': 'permit', 'capability': 'plugin'});
        final before = native.call({'op': 'snapshot'}) as Map;
        failCommit = true;
        failReconciliation = true;
        loseFaultResponse = lostResponse;
        await expectLater(
          service.setStartupMode(WorkspaceStartupMode.rememberLast),
          throwsStateError,
        );
        expect(service.operational, isFalse);
        expect(service.nativeFaultConfirmed, isTrue);
        expect(faultCalls, lostResponse ? 2 : 1);
        final after = native.call({'op': 'snapshot'}) as Map;
        expect(after['faulted'], true);
        expect(after['preferences'], before['preferences']);
        expect(
          native.call({
            'op': 'check',
            'permit': ticket,
            'capability': 'plugin',
          }),
          false,
        );
        expect(
          () => native.call({'op': 'permit', 'capability': 'plugin'}),
          throwsStateError,
        );
        // Replacing the Dart owner does not resurrect the faulted engine.
        final replacement = WorkspaceService(
          invoke: (command) async => native.call(command),
          read: () async => stored,
          write: (_) async {},
        );
        addTearDown(replacement.dispose);
        await expectLater(replacement.restore(), throwsStateError);
        expect(replacement.operational, isFalse);
        expect(replacement.nativeFaultConfirmed, isTrue);
      },
    );
  }

  test('failed native fault channel is explicitly unconfirmed', () async {
    await service.restore();
    await service.unlock(confirmed: true);
    await service.switchMode(WorkspaceMode.online);
    failCommit = true;
    failReconciliation = true;
    failFault = true;
    await expectLater(
      service.setStartupMode(WorkspaceStartupMode.rememberLast),
      throwsStateError,
    );
    expect(service.operational, isFalse);
    expect(service.nativeFaultConfirmed, isFalse);
    expect(faultCalls, 2);
    expect((native.call({'op': 'snapshot'}) as Map)['networkAllowed'], true);
    await expectLater(
      service.acquire(WorkspaceNetworkCapability.plugin),
      throwsStateError,
    );
  });

  test(
    'rapid transitions serialize storage and publish only after commit',
    () async {
      await service.restore();
      writeBarrier = Completer<void>();
      final unlock = service.unlock(confirmed: true);
      final online = service.switchMode(WorkspaceMode.online);
      final local = service.switchMode(WorkspaceMode.local);
      await Future<void>.delayed(Duration.zero);
      expect(service.snapshot!.onlineUnlocked, isFalse);
      writeBarrier!.complete();
      await Future.wait([unlock, online, local]);
      expect(service.snapshot!.onlineUnlocked, isTrue);
      expect(service.snapshot!.activeMode, WorkspaceMode.local);
      expect(service.snapshot!.revision, '4');
      expect(jsonDecode(stored!)['lastMode'], 'local');
    },
  );

  test('permits expire on mode changes and cannot be reused for another capability', () async {
    await service.restore();
    await expectLater(
      service.acquire(WorkspaceNetworkCapability.artwork),
      throwsStateError,
    );
    await service.unlock(confirmed: true);
    await service.switchMode(WorkspaceMode.online);
    final permit = await service.acquire(WorkspaceNetworkCapability.stream);
    expect(
      await service.isCurrent(permit, WorkspaceNetworkCapability.stream),
      isTrue,
    );
    expect(
      await service.isCurrent(permit, WorkspaceNetworkCapability.update),
      isFalse,
    );
    await service.switchMode(WorkspaceMode.local);
    expect(
      await service.isCurrent(permit, WorkspaceNetworkCapability.stream),
      isFalse,
    );
    await service.switchMode(WorkspaceMode.online);
    expect(
      await service.isCurrent(permit, WorkspaceNetworkCapability.stream),
      isFalse,
    );
  });

  test('startup preference preserves permits and relock resets only workspace data', () async {
    await service.restore();
    await service.unlock(confirmed: true);
    await service.switchMode(WorkspaceMode.online);
    final permit = await service.acquire(WorkspaceNetworkCapability.download);
    await service.setStartupMode(WorkspaceStartupMode.rememberLast);
    expect(
      await service.isCurrent(permit, WorkspaceNetworkCapability.download),
      isTrue,
    );
    await service.restoreLocalOnly();
    expect(service.snapshot!.onlineUnlocked, isFalse);
    expect(service.snapshot!.startupMode, WorkspaceStartupMode.local);
    expect(service.snapshot!.activeMode, WorkspaceMode.local);
    expect(
      await service.isCurrent(permit, WorkspaceNetworkCapability.download),
      isFalse,
    );
  });

  test('ABI rejects malformed envelopes and plugin namespaces', () {
    expect(() => native.envelope([]), throwsStateError);
    expect(
      () => native.call({'op': 'snapshot'}, platform: 'plugin'),
      throwsStateError,
    );
    expect(
      () => native.envelope([
        {
          'version': 2,
          'command': {'op': 'snapshot'},
        },
      ]),
      throwsStateError,
    );
    expect(
      () => native.call({'op': 'snapshot', 'extra': 'secret'}),
      throwsStateError,
    );
    expect((native.call({'op': 'snapshot'}) as Map)['ready'], false);
  });

  test('permits from another engine are invalid', () async {
    await service.restore();
    await service.unlock(confirmed: true);
    await service.switchMode(WorkspaceMode.online);
    final second = NativeWorkspaceFixture();
    addTearDown(second.dispose);
    second.call({'op': 'restore', 'preferences': jsonDecode(stored!)});
    final state = second.call({'op': 'snapshot'}) as Map;
    second.call({
      'op': 'commit',
      'revision': state['revision'],
      'transition': {'type': 'switch', 'mode': 'online'},
    });
    final foreign = native.call({'op': 'permit', 'capability': 'plugin'});
    expect(
      second.call({'op': 'check', 'permit': foreign, 'capability': 'plugin'}),
      false,
    );
  });
}
