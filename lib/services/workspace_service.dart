import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../rust/bridge.dart';

enum WorkspaceMode { local, online }

enum WorkspaceStartupMode { local, rememberLast, online }

enum WorkspaceNetworkCapability {
  plugin,
  artwork,
  lyrics,
  stream,
  download,
  update,
  cloudLibrary,
}

@immutable
class WorkspaceCurrentStream {
  WorkspaceCurrentStream.fromJson(Map<String, dynamic> json)
    : playbackSession = json['playbackSession'] as String,
      providerId = (json['track'] as Map)['providerId'] as String,
      trackId = (json['track'] as Map)['id'];
  final String playbackSession;
  final String providerId;
  final Object? trackId;
}

/// Immutable presentation of Rust-owned policy. No duplicated transition logic.
@immutable
class WorkspaceSnapshot {
  WorkspaceSnapshot.fromJson(Map<String, dynamic> json)
    : ready = json['ready'] as bool,
      faulted = json['faulted'] as bool,
      activationPending = json['activationPending'] as bool,
      activeMode = WorkspaceMode.values.byName(json['activeMode'] as String),
      startupTarget = WorkspaceMode.values.byName(
        json['startupTarget'] as String,
      ),
      revision = json['revision'] as String,
      epoch = json['epoch'] as String,
      networkAllowed = json['networkAllowed'] as bool,
      currentStream = json['currentStream'] == null
          ? null
          : WorkspaceCurrentStream.fromJson(
              Map<String, dynamic>.from(json['currentStream'] as Map),
            ),
      recoveredInvalidPreferences = json['recoveredInvalidPreferences'] as bool,
      preferences = Map<String, dynamic>.unmodifiable(
        json['preferences'] as Map<String, dynamic>,
      );

  final bool ready;
  final bool faulted;
  final bool activationPending;
  final WorkspaceMode activeMode, startupTarget;
  final String revision;
  final String epoch;
  final bool networkAllowed;
  final WorkspaceCurrentStream? currentStream;
  final bool recoveredInvalidPreferences;
  final Map<String, dynamic> preferences;

  bool get onlineUnlocked => preferences['onlineUnlocked'] as bool;
  WorkspaceStartupMode get startupMode =>
      WorkspaceStartupMode.values.byName(preferences['startupMode'] as String);
}

/// A volatile, capability-scoped permit, never persisted or included in backups.
@immutable
class WorkspacePermit {
  WorkspacePermit._(Map<String, dynamic> json)
    : _json = Map<String, dynamic>.unmodifiable(json);
  final Map<String, dynamic> _json;

  /// Opaque volatile transport token. Never persist it or include it in backup.
  Map<String, dynamic> toNativeToken() => Map.of(_json);
}

/// Device preferences + serialized Rust commands. The Android opt-in entry
/// owns this policy; default-entry migration and remaining producer lifecycles
/// still require verification before local-first release.
class WorkspaceService extends ChangeNotifier {
  WorkspaceService({
    required this.invoke,
    required this.read,
    required this.write,
    this.localBootstrap = false,
  });

  static const preferenceKey = 'workspace.device.v1';

  static WorkspaceService? _owner;
  static Future<WorkspaceService>? _opening;

  static bool? _openingLocalBootstrap;

  /// One preference owner, including concurrent opens. localBootstrap parks
  /// policy in local mode while retaining Rust's startup target and device intent.
  /// This method never initializes plugin, playback or download producers.
  static Future<WorkspaceService> open({bool localBootstrap = false}) {
    if ((_owner != null && _owner!.localBootstrap != localBootstrap) ||
        (_opening != null && _openingLocalBootstrap != localBootstrap)) {
      return Future.error(StateError('workspace_bootstrap_strategy_changed'));
    }
    _openingLocalBootstrap = localBootstrap;
    return _opening ??= _open(localBootstrap).whenComplete(() {
      _opening = null;
      _openingLocalBootstrap = null;
    });
  }

  static Future<WorkspaceService> _open(bool localBootstrap) async {
    final bridge = await RustBridge.ensureCore();
    final owner = _owner ??= WorkspaceService.native(
      bridge,
      localBootstrap: localBootstrap,
    );
    await owner.restore();
    return owner;
  }

  factory WorkspaceService.native(
    RustBridge bridge, {
    bool localBootstrap = false,
  }) => WorkspaceService(
    localBootstrap: localBootstrap,
    invoke: (command) => bridge.callEntry('', '__workspace', [
      {'version': 1, 'command': command},
    ]),
    read: () async {
      final value = (await SharedPreferences.getInstance()).get(preferenceKey);
      return value == null ? null : (value is String ? value : 'invalid');
    },
    write: (value) async {
      if (!await (await SharedPreferences.getInstance()).setString(
        preferenceKey,
        value,
      )) {
        throw StateError('workspace_preferences_not_saved');
      }
    },
  );

  final bool localBootstrap;
  final Future<Object?> Function(Map<String, Object?>) invoke;
  final Future<String?> Function() read;
  final Future<void> Function(String) write;
  Future<void> _pending = Future.value();
  WorkspaceSnapshot? _snapshot;
  bool _faulted = false;
  bool _nativeFaultConfirmed = false;
  bool _disposed = false;

  WorkspaceSnapshot? get snapshot => _snapshot;
  bool get operational =>
      !_disposed &&
      !_faulted &&
      _snapshot?.ready == true &&
      _snapshot?.activationPending == false &&
      _snapshot?.faulted == false;

  /// False when native shutdown failed or its acknowledgement was lost.
  /// Callers must not treat a Dart-only fault as confirmed transport shutdown.
  bool get nativeFaultConfirmed => _nativeFaultConfirmed;

  Future<void> _faultNative() async {
    _faulted = true;
    // Invalidate platform callbacks immediately, but never delay native network
    // shutdown behind a platform pause that might hang or fail.
    final playback = _settlePlayback().catchError((Object _) {});
    if (!_disposed) notifyListeners();
    // Idempotent native command: retry once if the first acknowledgement is lost.
    WorkspaceSnapshot? confirmed;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final state = await _call({'op': 'fault'});
        if (!state.faulted || state.networkAllowed) continue;
        confirmed = state;
        break;
      } catch (_) {
        // Keep the original transition failure; expose shutdown uncertainty.
      }
    }
    if (confirmed != null) {
      _nativeFaultConfirmed = true;
      // A confirmed native shutdown does not prove platform audio was paused.
      // Surface a boundary failure rather than reporting a successful shutdown.
      await _publish(confirmed);
      await playback;
    }
  }

  Future<T> _serialize<T>(Future<T> Function() operation) {
    final next = _pending.then((_) {
      if (_disposed) throw StateError('workspace_service_disposed');
      return operation();
    });
    _pending = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<WorkspaceSnapshot> _call(Map<String, Object?> command) async =>
      WorkspaceSnapshot.fromJson(
        Map<String, dynamic>.from(await invoke(command) as Map),
      );

  final _playbackBoundaries = <Future<void> Function()>[];

  /// Platform owners invalidate pending source installs synchronously, then
  /// return the pause/cancel Future that must settle before a switch completes.
  VoidCallback addPlaybackBoundary(Future<void> Function() boundary) {
    if (_disposed) throw StateError('workspace_service_disposed');
    _playbackBoundaries.add(boundary);
    return () => _playbackBoundaries.remove(boundary);
  }

  Future<void> _settlePlayback() async {
    final pending = [
      for (final boundary in List.of(_playbackBoundaries)) boundary(),
    ];
    await Future.wait(pending);
  }

  Future<void> _publish(WorkspaceSnapshot value) async {
    _snapshot = value;
    if (value.faulted) {
      _faulted = true;
      _nativeFaultConfirmed = true;
    }
    final playback = _settlePlayback();
    if (!_disposed) notifyListeners();
    await playback;
  }

  void _requireReady() {
    if (!operational) throw StateError('workspace_service_not_ready');
  }

  /// One device store, no backup payload parameter. Repeated calls are harmless.
  Future<void> restore() => _serialize(() async {
    if (operational) return;
    if (_faulted) throw StateError('workspace_service_faulted');
    final raw = await read();
    Object? preferences;
    try {
      preferences = raw == null ? null : jsonDecode(raw);
      // A stored JSON null is corrupt, unlike absence of the preference key.
      if (raw != null && preferences == null) preferences = 'invalid';
    } on FormatException {
      preferences = 'invalid';
    }
    final current = await _call({'op': 'snapshot'});
    if (current.faulted) {
      _faulted = true;
      _nativeFaultConfirmed = true;
      await _publish(current);
      throw StateError('workspace_native_faulted');
    }
    // A previous store write may have failed after native restoration. Reuse
    // authoritative state rather than replaying restore into an active engine.
    final restored = current.ready
        ? current
        : await _call({
            'op': localBootstrap ? 'restoreLocalDeferred' : 'restoreDeferred',
            'preferences': preferences,
          });
    await write(jsonEncode(restored.preferences));
    if (_disposed) {
      await _faultNative();
      throw StateError('workspace_service_disposed');
    }
    if (!restored.activationPending) {
      await _publish(restored);
      return;
    }
    try {
      final activated = await _call({
        'op': 'activateRestored',
        'revision': restored.revision,
      });
      if (_disposed) throw StateError('workspace_service_disposed');
      await _publish(activated);
    } catch (_) {
      // Activation may have committed despite losing its response. Close it,
      // rather than leaving an online engine behind a non-operational owner.
      await _faultNative();
      rethrow;
    }
  });

  /// Terminal shutdown for the current engine session. Device preferences are
  /// retained; an unconfirmed native response must remain visible to the owner.
  Future<void> fault() => _serialize(() async {
    await _faultNative();
    if (!_nativeFaultConfirmed) {
      throw StateError('workspace_shutdown_unconfirmed');
    }
  });

  Future<void> unlock({required bool confirmed}) =>
      _transition({'type': 'unlock', 'confirmed': confirmed});
  Future<void> switchMode(WorkspaceMode mode) =>
      _transition({'type': 'switch', 'mode': mode.name});
  Future<void> continueCurrent(String playbackSession) => _transition({
    'type': 'continueCurrent',
    'playbackSession': playbackSession,
  });

  /// Reconcile native terminal events without persisting volatile stream state.
  Future<void> refresh() => _serialize(() async {
    try {
      await _publish(await _call({'op': 'snapshot'}));
    } catch (_) {
      await _faultNative();
      rethrow;
    }
  });

  Future<void> setStartupMode(WorkspaceStartupMode mode) =>
      _transition({'type': 'startup', 'mode': mode.name});
  Future<void> restoreLocalOnly() => _transition({'type': 'relock'});

  Future<void> _transition(Map<String, Object?> transition) => _serialize(
    () async {
      _requireReady();
      // Refresh revision in case another in-process client touched the policy.
      final previous = await _call({'op': 'snapshot'});
      final prepared = await _call({'op': 'prepare', 'transition': transition});
      if (prepared.revision == previous.revision) {
        await _publish(previous);
        return;
      }
      // Persistence failure leaves native state and the visible UI untouched.
      await write(jsonEncode(prepared.preferences));
      try {
        final committed = await _call({
          'op': 'commit',
          'revision': previous.revision,
          'transition': transition,
        });
        await _publish(committed);
      } catch (_) {
        // A response could be lost after commit. Query instead of assuming
        // rollback; reconcile the store with the authoritative native state.
        try {
          final actual = await _call({'op': 'snapshot'});
          await write(jsonEncode(actual.preferences));
          await _publish(actual);
        } catch (_) {
          await _faultNative();
        }
        rethrow;
      }
    },
  );

  Future<WorkspacePermit> acquire(WorkspaceNetworkCapability capability) =>
      _serialize(() async {
        _requireReady();
        return WorkspacePermit._(
          Map<String, dynamic>.from(
            await invoke({'op': 'permit', 'capability': capability.name})
                as Map,
          ),
        );
      });

  /// Check at each transport boundary, not just when constructing a widget.
  Future<bool> isCurrent(
    WorkspacePermit permit,
    WorkspaceNetworkCapability capability,
  ) => _serialize(() async {
    if (!operational) return false;
    return await invoke({
          'op': 'check',
          'permit': permit._json,
          'capability': capability.name,
        }) ==
        true;
  });

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
