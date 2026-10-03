import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../services/player_service.dart';
import '../services/workspace_runtime.dart';

/// Shared UI dependencies for the header and both retained settings pages.
/// This scope never initializes a service or grants a network capability.
class WorkspaceControlsScope extends InheritedWidget {
  const WorkspaceControlsScope({
    super.key,
    required this.runtime,
    required this.player,
    required this.activeDownloads,
    required super.child,
  });
  final WorkspaceRuntime runtime;
  final PlayerService player;
  final ValueListenable<int> activeDownloads;
  static WorkspaceControlsScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WorkspaceControlsScope>();
  @override
  bool updateShouldNotify(WorkspaceControlsScope oldWidget) =>
      !identical(runtime, oldWidget.runtime) ||
      !identical(player, oldWidget.player) ||
      !identical(activeDownloads, oldWidget.activeDownloads);
}
