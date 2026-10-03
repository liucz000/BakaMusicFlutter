import '../player/artwork_network.dart';
import '../rust/bridge.dart';
import 'quality_resolver.dart';
import 'workspace_online_steps.dart';
import 'workspace_playback_binding.dart';
import 'workspace_plugin_binding.dart';
import 'workspace_library_binding.dart';
import 'workspace_runtime.dart';
import 'workspace_service.dart';
import 'workspace_startup.dart';

/// Application-lifetime bridge bindings and repeatable online producers.
/// Attach after native policy is restored to local, before player/UI startup.
class WorkspaceApplication {
  WorkspaceApplication._({
    required this.policy,
    required this.bridge,
    required this.resolver,
    required this.runtime,
    required this._artwork,
    required this._playback,
    required this._plugins,
    required this._library,
  });

  static WorkspaceApplication? _current;
  static WorkspaceApplication? get current => _current;

  factory WorkspaceApplication.attach({
    required WorkspaceService policy,
    required RustBridge bridge,
    WorkspaceStartupStep? downloads,
  }) {
    if (_current != null) {
      throw StateError('workspace_application_already_open');
    }
    if (!policy.operational ||
        policy.snapshot!.networkAllowed ||
        policy.snapshot!.activeMode != WorkspaceMode.local) {
      throw StateError('workspace_application_requires_local_policy');
    }
    ArtworkWorkspaceBinding? artwork;
    WorkspacePlaybackBinding? playback;
    WorkspacePluginBinding? plugins;
    WorkspaceLibraryBinding? library;
    try {
      artwork = ArtworkWorkspaceBinding(policy: policy, bridge: bridge);
      playback = WorkspacePlaybackBinding(policy: policy, bridge: bridge);
      plugins = WorkspacePluginBinding(policy: policy, bridge: bridge);
      library = WorkspaceLibraryBinding(policy: policy, bridge: bridge);
      final resolver = QualityResolver(bridge);
      final runtime = WorkspaceRuntime(
        policy: policy,
        onlineSteps: [
          plugins.runtimeStep(),
          workspaceLxUpdatesStep(bridge),
          downloads ?? workspaceDownloadsStep(resolver, bridge),
        ],
      );
      return _current = WorkspaceApplication._(
        policy: policy,
        bridge: bridge,
        resolver: resolver,
        runtime: runtime,
        artwork: artwork,
        playback: playback,
        plugins: plugins,
        library: library,
      );
    } catch (_) {
      library?.dispose();
      plugins?.dispose();
      playback?.dispose();
      artwork?.dispose();
      rethrow;
    }
  }

  /// A failed app bootstrap revokes the owner published by initialization.
  /// Keep a failed cleanup owner attached so it can still be retried.
  static Future<void> bootstrap(
    Future<void> Function(void Function(WorkspaceApplication) publish)
    initialize,
  ) async {
    WorkspaceApplication? owner;
    try {
      await initialize((value) => owner = value);
    } catch (cause, stack) {
      final application = owner;
      if (application != null) {
        try {
          await application.close();
          application.dispose();
        } catch (cleanup) {
          throw WorkspaceApplicationBootstrapFailure(cause, cleanup);
        }
      }
      Error.throwWithStackTrace(cause, stack);
    }
  }

  final WorkspaceService policy;
  final RustBridge bridge;
  final QualityResolver resolver;
  final WorkspaceRuntime runtime;
  final ArtworkWorkspaceBinding _artwork;
  final WorkspacePlaybackBinding _playback;
  final WorkspacePluginBinding _plugins;
  final WorkspaceLibraryBinding _library;
  Future<void>? _closing;
  bool _disposed = false;

  /// A remembered online start may fall back to the usable local workspace,
  /// but only after the runtime has fully revoked and stopped its producers.
  /// Failed/unconfirmed cleanup remains a bootstrap error.
  Future<void> activateStartup() async {
    try {
      await runtime.activateRestoredMode();
    } catch (_) {
      if (!runtime.operational ||
          runtime.hasPendingCleanup ||
          runtime.mode != WorkspaceMode.local ||
          policy.snapshot!.activeMode != WorkspaceMode.local ||
          policy.snapshot!.networkAllowed) {
        rethrow;
      }
      // runtime.error stays observable through the shared mode control.
    }
  }

  Future<void> close() => _closing ??= runtime.close();

  /// Called after root consumers are unmounted and close has succeeded.
  /// Ordinary mode changes retain these bindings and the application player.
  void dispose() {
    if (_disposed) return;
    if (runtime.operational ||
        runtime.hasPendingCleanup ||
        !policy.nativeFaultConfirmed) {
      throw StateError('workspace_application_close_before_dispose');
    }
    _library.dispose();
    _plugins.dispose();
    _playback.dispose();
    _artwork.dispose();
    runtime.dispose();
    _disposed = true;
    if (identical(_current, this)) _current = null;
  }
}

class WorkspaceApplicationBootstrapFailure implements Exception {
  const WorkspaceApplicationBootstrapFailure(this.cause, this.cleanup);
  final Object cause;
  final Object cleanup;
  @override
  String toString() =>
      'workspace_application_bootstrap_failed: $cause; cleanup: $cleanup';
}
