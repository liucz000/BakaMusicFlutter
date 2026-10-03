import 'package:flutter/material.dart';

import '../../l10n/app_locale.dart';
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
    required this.modeControl,
  });
  final WorkspaceRuntime runtime;
  final WidgetBuilder localBuilder, onlineBuilder;
  final Widget modeControl;

  @override
  State<WorkspaceShell> createState() => _WorkspaceShellState();
}

class _WorkspaceShellState extends State<WorkspaceShell> {
  final _navigators = [
    GlobalKey<NavigatorState>(),
    GlobalKey<NavigatorState>(),
  ];
  final _heading = FocusNode(debugLabel: 'Workspace heading');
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _heading.requestFocus();
    });
  }

  @override
  void dispose() {
    widget.runtime.removeListener(_changed);
    _heading.dispose();
    super.dispose();
  }

  Widget _workspace(WorkspaceMode mode) => NavigatorPopHandler<Object?>(
    enabled: mode == _mode,
    onPopWithResult: (result) {
      if (mode == _mode) {
        _navigators[mode.index].currentState!.pop(result);
      }
    },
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
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return ListenableBuilder(
      listenable: widget.runtime,
      builder: (context, _) {
        final unlocked = widget.runtime.policy.snapshot?.onlineUnlocked == true;
        return Material(
          color: Colors.transparent,
          child: Column(
            children: [
              if (unlocked)
                SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    child: Focus(
                      key: const ValueKey('workspace-heading'),
                      focusNode: _heading,
                      child: Semantics(
                        header: true,
                        liveRegion: true,
                        label: _mode == WorkspaceMode.local
                            ? tr('本地音乐')
                            : tr('在线音乐'),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 420),
                            child: widget.modeControl,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              Expanded(
                child: MediaQuery.removePadding(
                  context: context,
                  removeTop: unlocked,
                  child: RetainedTabView(
                    index: _mode.index,
                    duration: const Duration(milliseconds: 220),
                    children: [
                      for (final mode in WorkspaceMode.values) _workspace(mode),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
