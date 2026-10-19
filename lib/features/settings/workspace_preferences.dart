import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../services/workspace_runtime.dart';
import '../../services/workspace_service.dart';
import '../../widgets/baka_card.dart';
import '../../widgets/workspace_controls_scope.dart';
import '../../widgets/workspace_mode_control.dart';

/// Both settings pages use the same card and application-lifetime runtime.
class WorkspacePreferences extends StatefulWidget {
  const WorkspacePreferences({super.key});
  @override
  State<WorkspacePreferences> createState() => _WorkspacePreferencesState();
}

class _WorkspacePreferencesState extends State<WorkspacePreferences> {
  bool _saving = false, _failed = false;
  Future<void> _save(WorkspaceRuntime runtime, bool remember) async {
    if (_saving || runtime.busy || !runtime.operational) return;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      await runtime.setStartupMode(
        remember
            ? WorkspaceStartupMode.rememberLast
            : WorkspaceStartupMode.online,
      );
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final scope = WorkspaceControlsScope.maybeOf(context);
    if (scope == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: scope.runtime,
      builder: (context, _) {
        final snapshot = scope.runtime.policy.snapshot;
        if (snapshot?.onlineUnlocked != true) return const SizedBox.shrink();
        final theme = MiuixTheme.of(context);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MiuixSmallTitle(tr('工作区')),
            AbsorbPointer(
              key: const ValueKey('workspace-settings-save-guard'),
              // Block duplicate input without flashing the disabled palette.
              absorbing: _saving || scope.runtime.busy,
              child: BakaCard(
                key: const ValueKey('workspace-settings-card'),
                insideMargin: EdgeInsets.zero,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: WorkspaceModeControl(
                        runtime: scope.runtime,
                        player: scope.player,
                        activeDownloads: scope.activeDownloads,
                      ),
                    ),
                    Divider(
                      height: 1,
                      indent: 16,
                      endIndent: 16,
                      color: theme.colors.dividerLine,
                    ),
                    MiuixSwitchPreference(
                      key: const ValueKey('workspace-startup-preference'),
                      title: tr('记住上次工作区'),
                      summary: tr('关闭时默认从在线音乐启动；开启后记住上次使用的工作区。'),
                      value:
                          snapshot!.startupMode ==
                          WorkspaceStartupMode.rememberLast,
                      enabled:
                          !scope.runtime.switching && scope.runtime.operational,
                      onChanged: (value) => _save(scope.runtime, value),
                    ),
                    if (_failed)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            tr('工作区设置保存失败'),
                            style: theme.textStyles.footnote1.copyWith(
                              color: theme.colors.error,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
