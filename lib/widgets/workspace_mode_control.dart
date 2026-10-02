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

  Future<void> _switch() async {
    if (_requesting || widget.runtime.busy || !widget.runtime.operational) {
      return;
    }
    setState(() {
      _requesting = true;
      _failed = false;
    });
    try {
      final runtime = widget.runtime;
      if (runtime.mode == WorkspaceMode.local) {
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
        final local = widget.runtime.mode == WorkspaceMode.local;
        final busy = _requesting || widget.runtime.busy;
        final theme = MiuixTheme.of(context);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              button: true,
              label: local ? tr('切换到在线') : tr('切换到本地'),
              child: MiuixButton(
                key: const ValueKey('workspace-mode-control'),
                minHeight: 48,
                onPressed: busy || !widget.runtime.operational ? null : _switch,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      local
                          ? Icons.library_music_rounded
                          : Icons.public_rounded,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        busy
                            ? tr('正在切换工作区…')
                            : local
                            ? tr('本地音乐')
                            : tr('在线音乐'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Icon(Icons.swap_horiz_rounded, size: 20),
                  ],
                ),
              ),
            ),
            if (_failed)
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
