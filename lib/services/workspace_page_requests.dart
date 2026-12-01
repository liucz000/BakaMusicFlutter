import '../rust/bridge.dart';
import 'workspace_runtime.dart';
import 'workspace_service.dart';

/// Lifecycle only: Rust remains responsible for permit admission and revocation.
/// Capture before preferences, debounce or other waits; never reacquire for an
/// old callback after returning to the online workspace.
class WorkspacePageRequests {
  WorkspacePageRequests({
    required this.bridge,
    this.runtime,
    required this.onChanged,
  }) {
    _active = active;
    _epoch = runtime?.policy.snapshot?.epoch;
    _contextRevision = bridge.pluginContextRevision;
    bridge.catalogRevision.addListener(_changed);
    runtime?.addListener(_changed);
    runtime?.policy.addListener(_changed);
  }
  final RustBridge bridge;
  final WorkspaceRuntime? runtime;
  final void Function(bool active) onChanged;
  int _generation = 0;
  bool _disposed = false;
  late bool _active;
  String? _epoch;
  late int _contextRevision;

  bool get active =>
      !_disposed &&
      !bridge.pluginMutationInProgress &&
      (runtime == null ||
          (runtime!.operational &&
              runtime!.mode == WorkspaceMode.online &&
              runtime!.policy.snapshot?.networkAllowed == true));

  void _changed() {
    final next = active, epoch = runtime?.policy.snapshot?.epoch;
    final contextRevision = bridge.pluginContextRevision;
    if (next == _active &&
        epoch == _epoch &&
        contextRevision == _contextRevision) {
      return;
    }
    _contextRevision = contextRevision;
    _active = next;
    _epoch = epoch;
    _generation++;
    onChanged(next);
  }

  /// Local database reads/presentation use needsPlugin:false to retain only
  /// the lifecycle/context boundary without native network admission; plugin
  /// calls must also retain the native permit.
  WorkspacePageRequest? capture({bool needsPlugin = true}) {
    if (!active) return null;
    return WorkspacePageRequest._(
      this,
      _generation,
      needsPlugin ? bridge.capturePluginPermit() : Future.value(null),
    );
  }

  void dispose() {
    _disposed = true;
    _generation++;
    bridge.catalogRevision.removeListener(_changed);
    runtime?.removeListener(_changed);
    runtime?.policy.removeListener(_changed);
  }
}

class WorkspacePageRequest {
  WorkspacePageRequest._(
    this._owner,
    this._generation,
    Future<Map<String, dynamic>?> permit,
  ) : _result = permit.then(
        (token) => (token: token, error: null, stack: null),
        onError: (Object error, StackTrace stack) =>
            (token: null, error: error, stack: stack),
      );
  final WorkspacePageRequests _owner;
  final int _generation;
  // Observe errors immediately, even while the caller is waiting on preferences.
  final Future<
    ({Map<String, dynamic>? token, Object? error, StackTrace? stack})
  >
  _result;
  bool get current =>
      _owner.active &&
      _generation == _owner._generation &&
      _owner._contextRevision == _owner.bridge.pluginContextRevision;

  Future<Map<String, dynamic>?> permit() async {
    final result = await _result;
    if (!current) throw StateError('workspace_page_request_expired');
    if (result.error != null) {
      Error.throwWithStackTrace(result.error!, result.stack!);
    }
    return result.token;
  }
}
