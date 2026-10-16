import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../services/workspace_service.dart';
import '../../widgets/baka_card.dart';

/// Viewing another draft only changes the panel; adopting it is explicit.
class WorkspaceQueueSelector extends StatelessWidget {
  const WorkspaceQueueSelector({
    super.key,
    required this.view,
    required this.owner,
    required this.showOnline,
    required this.empty,
    required this.busy,
    required this.canPlay,
    required this.failed,
    required this.onSelect,
    required this.onAdopt,
    this.compact = false,
  });
  final WorkspaceMode view;
  final WorkspaceMode? owner;
  final bool showOnline, empty, busy, canPlay, failed;
  final ValueChanged<WorkspaceMode> onSelect;
  final VoidCallback onAdopt;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final active = view == owner;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!compact) ...[
          Text(tr(active ? '当前播放队列' : '已保留的队列'), style: theme.textStyles.body1),
          const SizedBox(height: 10),
        ],
        if (showOnline)
          SegmentedButton<WorkspaceMode>(
            key: const ValueKey('workspace-queue-tabs'),
            segments: [
              ButtonSegment(
                value: WorkspaceMode.local,
                label: Text(tr('本地队列')),
                icon: const Icon(Icons.library_music_rounded, size: 18),
              ),
              ButtonSegment(
                value: WorkspaceMode.online,
                label: Text(tr('在线队列')),
                icon: const Icon(Icons.queue_music_rounded, size: 18),
              ),
            ],
            selected: {view},
            showSelectedIcon: false,
            style: ButtonStyle(
              minimumSize: const WidgetStatePropertyAll(Size(0, 48)),
              textStyle: WidgetStatePropertyAll(theme.textStyles.body2),
              foregroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.selected)
                    ? theme.colors.primary
                    : theme.colors.onSurface,
              ),
              backgroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.selected)
                    ? theme.colors.primary.withValues(alpha: .12)
                    : Colors.transparent,
              ),
              side: WidgetStatePropertyAll(
                BorderSide(color: theme.colors.dividerLine),
              ),
            ),
            onSelectionChanged: (values) => onSelect(values.single),
          )
        else
          Text(
            tr('本地队列'),
            style: theme.textStyles.body2.copyWith(
              color: theme.colors.onSurfaceVariantSummary,
            ),
          ),
        if (!active) ...[
          const SizedBox(height: 10),
          Text(
            tr('查看和整理不会改变当前播放。'),
            style: theme.textStyles.body2.copyWith(
              color: theme.colors.onSurfaceVariantSummary,
            ),
          ),
          const SizedBox(height: 10),
          MiuixButton(
            key: const ValueKey('adopt-workspace-queue'),
            onPressed: empty || busy || !canPlay ? null : onAdopt,
            child: Text(tr('播放这份队列')),
          ),
          if (!empty && !canPlay) ...[
            const SizedBox(height: 8),
            Text(
              tr('切换至在线工作区后可播放此队列。'),
              style: theme.textStyles.body2.copyWith(
                color: theme.colors.onSurfaceVariantSummary,
              ),
            ),
          ],
        ],
        if (failed) ...[
          const SizedBox(height: 8),
          Text(
            tr('队列操作失败，请重试'),
            style: theme.textStyles.body2.copyWith(color: theme.colors.error),
          ),
        ],
      ],
    );
    return compact
        ? Padding(
            key: const ValueKey('workspace-queue-selector'),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: content,
          )
        : BakaCard(
            key: const ValueKey('workspace-queue-selector'),
            insideMargin: const EdgeInsets.all(14),
            child: content,
          );
  }
}
