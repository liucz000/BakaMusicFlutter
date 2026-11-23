import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../l10n/app_locale.dart';
import '../services/player_service.dart';
import '../services/workspace_runtime.dart';
import '../services/workspace_service.dart';
import '../ui/adaptive/adaptive_sheet.dart';
import 'baka_card.dart';

/// Shared shell control. Native policy remains responsible for every decision.
class WorkspaceModeControl extends StatefulWidget {
  const WorkspaceModeControl({
    super.key,
    required this.runtime,
    required this.player,
    this.activeDownloads,
  });

  final WorkspaceRuntime runtime;
  final PlayerService player;

  /// Presentation only. The runtime stops the managed download owner on switch.
  final ValueListenable<int>? activeDownloads;

  @override
  State<WorkspaceModeControl> createState() => _WorkspaceModeControlState();
}

class _WorkspaceModeControlState extends State<WorkspaceModeControl> {
  bool _requesting = false;
  bool _failed = false;

  Future<void> _switch(WorkspaceMode target) async {
    if (target == widget.runtime.mode ||
        _requesting ||
        widget.runtime.busy ||
        !widget.runtime.operational) {
      return;
    }
    setState(() {
      _requesting = true;
      _failed = false;
    });
    try {
      final runtime = widget.runtime;
      if (target == WorkspaceMode.online) {
        await runtime.switchMode(WorkspaceMode.online);
      } else {
        final session = widget.player.continuablePlaybackSession;
        final title = session == null
            ? null
            : widget.player.currentTrack.value?.title;
        final downloads = widget.activeDownloads?.value ?? 0;
        var choice = _LocalChoice.pause;
        if (session != null || downloads > 0) {
          final selected = await showAppAdaptiveSheet<_LocalChoice>(
            context,
            builder: (_) => _LocalSwitchSheet(
              title: title,
              canContinue: session != null,
              activeDownloads: widget.activeDownloads,
            ),
          );
          if (!mounted || selected == null) return;
          choice = selected;
        }
        if (choice == _LocalChoice.current) {
          // Keep the identity captured before showing the sheet. A changed song
          // must be rejected by Rust instead of approving its replacement.
          await runtime.continueCurrent(session!);
        } else {
          await runtime.switchMode(WorkspaceMode.local);
        }
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _requesting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return ListenableBuilder(
      listenable: widget.runtime,
      builder: (context, _) {
        if (widget.runtime.policy.snapshot?.onlineUnlocked != true) {
          return const SizedBox.shrink();
        }
        final switching = _requesting || widget.runtime.switching;
        final theme = MiuixTheme.of(context);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              key: const ValueKey('workspace-mode-control'),
              builder: (context, constraints) {
                final stacked =
                    constraints.maxWidth <
                    280 * MediaQuery.textScalerOf(context).scale(1);
                final choices = [
                  for (final mode in WorkspaceMode.values)
                    _WorkspaceOption(
                      key: ValueKey('workspace-option-${mode.name}'),
                      mode: mode,
                      selected: widget.runtime.mode == mode,
                      onPressed: switching || !widget.runtime.operational
                          ? null
                          : () => _switch(mode),
                    ),
                ];
                return stacked
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          choices[0],
                          const SizedBox(height: 8),
                          choices[1],
                        ],
                      )
                    : Row(
                        children: [
                          Expanded(child: choices[0]),
                          const SizedBox(width: 10),
                          Expanded(child: choices[1]),
                        ],
                      );
              },
            ),
            if (switching)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    tr('正在切换工作区…'),
                    textAlign: TextAlign.center,
                    style: theme.textStyles.footnote1,
                  ),
                ),
              ),
            if (_failed || widget.runtime.error is WorkspaceRuntimeFailure)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    tr('工作区切换失败，请重试。'),
                    style: theme.textStyles.footnote1.copyWith(
                      color: theme.colors.error,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// A quiet selection surface inside the shared settings card.
class _WorkspaceOption extends StatelessWidget {
  const _WorkspaceOption({
    super.key,
    required this.mode,
    required this.selected,
    required this.onPressed,
  });

  final WorkspaceMode mode;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final colors = theme.colors;
    final foreground = selected ? colors.primary : colors.onSurface;
    return MergeSemantics(
      child: Semantics(
        selected: selected,
        inMutuallyExclusiveGroup: true,
        child: TextButton(
          onPressed: onPressed,
          style: TextButton.styleFrom(
            foregroundColor: foreground,
            disabledForegroundColor: foreground.withValues(alpha: 0.5),
            backgroundColor: selected
                ? colors.primary.withValues(alpha: 0.10)
                : colors.onSurface.withValues(alpha: 0.04),
            padding: const EdgeInsets.all(14),
            minimumSize: const Size(0, 72),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            textStyle: theme.textStyles.body1.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(
                    mode == WorkspaceMode.local
                        ? Icons.library_music_rounded
                        : Icons.public_rounded,
                    size: 24,
                  ),
                  const Spacer(),
                  Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.circle_outlined,
                    size: 20,
                    color: selected
                        ? null
                        : colors.onSurface.withValues(alpha: 0.25),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(tr(mode == WorkspaceMode.local ? '本地音乐' : '在线音乐')),
            ],
          ),
        ),
      ),
    );
  }
}

enum _LocalChoice { pause, current }

class _LocalSwitchSheet extends StatelessWidget {
  const _LocalSwitchSheet({
    required this.title,
    required this.canContinue,
    this.activeDownloads,
  });
  final String? title;
  final bool canContinue;
  final ValueListenable<int>? activeDownloads;

  Widget _downloads(BuildContext context, int count) => count <= 0
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 12),
          child: BakaCard(
            insideMargin: const EdgeInsets.all(16),
            child: Text(tr('切换后暂停 {0} 个下载任务，保留下载进度。', [count])),
          ),
        );

  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);
    return AdaptiveSheetBody(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('切换到本地'), style: theme.textStyles.title3),
            const SizedBox(height: 12),
            Text(tr('默认暂停联网活动，保存当前播放位置。'), style: theme.textStyles.body1),
            if (canContinue)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: BakaCard(
                  insideMargin: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (title?.isNotEmpty == true)
                        Text(title!, style: theme.textStyles.subtitle),
                      const SizedBox(height: 8),
                      Text(
                        tr('只保留当前歌曲所需的联网，结束后停止，不预加载下一首。'),
                        style: theme.textStyles.body1,
                      ),
                    ],
                  ),
                ),
              ),
            if (activeDownloads != null)
              ValueListenableBuilder<int>(
                valueListenable: activeDownloads!,
                builder: (context, count, _) => _downloads(context, count),
              ),
            const SizedBox(height: 20),
            MiuixTextButton(
              tr('暂停联网并切换'),
              minHeight: 48,
              onPressed: () => Navigator.of(context).pop(_LocalChoice.pause),
            ),
            if (canContinue) ...[
              const SizedBox(height: 8),
              MiuixTextButton(
                tr('只听完当前曲'),
                minHeight: 48,
                onPressed: () =>
                    Navigator.of(context).pop(_LocalChoice.current),
              ),
            ],
            const SizedBox(height: 8),
            MiuixTextButton(
              tr('取消'),
              minHeight: 48,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }
}
