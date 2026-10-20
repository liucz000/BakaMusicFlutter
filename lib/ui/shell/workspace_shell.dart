import 'package:flutter/material.dart';

import '../../services/workspace_runtime.dart';
import '../../services/workspace_service.dart';
import '../adaptive/adaptive_page_route.dart';
import 'retained_tab_view.dart';

/// Two persistent route trees. Construct online content only after the runtime
/// has completed producer startup; switching modes does not add a route.
class WorkspaceShell extends StatefulWidget {
  const WorkspaceShell({
    super.key,
    required this.runtime,
    required this.localBuilder,
    required this.onlineBuilder,
  });
  final WorkspaceRuntime runtime;
  final WidgetBuilder localBuilder, onlineBuilder;

  @override
  State<WorkspaceShell> createState() => _WorkspaceShellState();
}

class _WorkspaceShellState extends State<WorkspaceShell> {
  final _navigators = [
    GlobalKey<NavigatorState>(),
    GlobalKey<NavigatorState>(),
  ];
  late WorkspaceMode _mode;

  @override
  void initState() {
    super.initState();
    _mode = widget.runtime.mode;
    widget.runtime.addListener(_changed);
  }

  @override
  void didUpdateWidget(covariant WorkspaceShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.runtime, widget.runtime)) {
      throw StateError('workspace_shell_owner_changed');
    }
  }

  void _changed() {
    if (_mode == widget.runtime.mode) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _mode = widget.runtime.mode);
  }

  @override
  void dispose() {
    widget.runtime.removeListener(_changed);
    super.dispose();
  }

  Widget _workspace(WorkspaceMode mode) => ListenableBuilder(
    // RetainedTabView freezes the outgoing child's configuration. Subscribe
    // inside that retained subtree so its back handler is disabled immediately,
    // even while its Navigator and route history remain mounted offstage.
    listenable: widget.runtime,
    builder: (context, child) => NavigatorPopHandler<Object?>(
      enabled: mode == widget.runtime.mode,
      onPopWithResult: (result) {
        if (mode == widget.runtime.mode) {
          // Respect dialogs, PopScope vetoes and local tab history. A forced
          // pop can remove the workspace base route and leave an empty Navigator.
          _navigators[mode.index].currentState!.maybePop(result);
        }
      },
      child: child!,
    ),
    child: Navigator(
      key: _navigators[mode.index],
      onGenerateRoute: (settings) {
        if (settings.name != Navigator.defaultRouteName) return null;
        return AdaptivePageRoute<void>(
          settings: RouteSettings(name: '/workspace/${mode.name}'),
          builder: mode == WorkspaceMode.local
              ? widget.localBuilder
              : widget.onlineBuilder,
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: RetainedTabView(
      index: _mode.index,
      duration: const Duration(milliseconds: 220),
      children: [for (final mode in WorkspaceMode.values) _workspace(mode)],
    ),
  );
}
