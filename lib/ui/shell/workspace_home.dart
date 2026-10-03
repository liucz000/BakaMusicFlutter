import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../download/download_service.dart';
import '../../features/local_music/local_startup_home.dart';
import '../../services/player_service.dart';
import '../../services/workspace_runtime.dart';
import '../../services/workspace_service.dart';
import '../../widgets/workspace_mode_control.dart';
import '../../widgets/workspace_controls_scope.dart';
import '../wallpaper/theme_wallpaper.dart';
import 'app_shell.dart';
import 'workspace_shell.dart';

/// Policy-first application home. Both sides retain their original page shell;
/// the online side is first constructed after its producers have started.
class WorkspaceHome extends StatefulWidget {
  const WorkspaceHome({
    super.key,
    required this.runtime,
    required this.player,
    this.localBuilder,
    this.onlineBuilder,
    this.downloadTasks,
  });
  final WorkspaceRuntime runtime;
  final PlayerService player;
  final WidgetBuilder? localBuilder, onlineBuilder;

  /// Read only after online startup. Reading this never starts a service.
  final ValueListenable<List<DownloadTask>> Function()? downloadTasks;

  @override
  State<WorkspaceHome> createState() => _WorkspaceHomeState();
}

class _WorkspaceHomeState extends State<WorkspaceHome> {
  final _activeDownloads = ValueNotifier(0);
  ValueListenable<List<DownloadTask>>? _tasks;

  @override
  void initState() {
    super.initState();
    widget.runtime.addListener(_runtimeChanged);
    _runtimeChanged();
  }

  @override
  void didUpdateWidget(covariant WorkspaceHome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.runtime, widget.runtime) ||
        !identical(oldWidget.player, widget.player) ||
        !identical(oldWidget.downloadTasks, widget.downloadTasks)) {
      throw StateError('workspace_home_owner_changed');
    }
  }

  void _runtimeChanged() {
    final tasks =
        widget.runtime.operational &&
            widget.runtime.mode == WorkspaceMode.online
        ? (widget.downloadTasks?.call() ??
              DownloadService.instance.tasksNotifier)
        : null;
    if (!identical(tasks, _tasks)) {
      _tasks?.removeListener(_downloadsChanged);
      _tasks = tasks;
      _tasks?.addListener(_downloadsChanged);
    }
    _downloadsChanged();
  }

  void _downloadsChanged() {
    _activeDownloads.value =
        _tasks?.value
            .where(
              (task) =>
                  task.state == DownloadTaskState.queued ||
                  task.state == DownloadTaskState.downloading,
            )
            .length ??
        0;
  }

  @override
  void dispose() {
    widget.runtime.removeListener(_runtimeChanged);
    _tasks?.removeListener(_downloadsChanged);
    _activeDownloads.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ThemeWallpaper(
    child: WorkspaceControlsScope(
      runtime: widget.runtime,
      player: widget.player,
      activeDownloads: _activeDownloads,
      child: WorkspaceShell(
        runtime: widget.runtime,
        localBuilder: widget.localBuilder ?? (_) => const LocalStartupHome(),
        onlineBuilder: widget.onlineBuilder ?? (_) => const AppShell(),
        modeControl: WorkspaceModeControl(
          runtime: widget.runtime,
          player: widget.player,
          activeDownloads: _activeDownloads,
        ),
      ),
    ),
  );
}
