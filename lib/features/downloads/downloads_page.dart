import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/widgets/baka_card.dart';

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:path/path.dart' as p;

import '../../download/download_service.dart';

class DownloadsPage extends StatelessWidget {
  const DownloadsPage({super.key});

  String _formatBytes(int value) {
    if (value < 1024) return '$value B';
    if (value < 1024 * 1024) return '${(value / 1024).toStringAsFixed(1)} KB';
    if (value < 1024 * 1024 * 1024) {
      return '${(value / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(value / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  String _status(DownloadTask task) {
    switch (task.state) {
      case DownloadTaskState.queued:
        return tr("等待中");
      case DownloadTaskState.downloading:
        final received = _formatBytes(task.receivedBytes);
        return task.totalBytes > 0
            ? '$received / ${_formatBytes(task.totalBytes)}'
            : tr("{0} / 正在获取大小", [received]);
      case DownloadTaskState.completed:
        if (task.warnings.isNotEmpty) {
          return tr("已完成 · {0}", [task.warnings.join('；')]);
        }
        return tr("已完成 · {0}", [p.basename(task.filePath)]);
      case DownloadTaskState.failed:
        return task.error ?? tr("下载失败");
      case DownloadTaskState.cancelled:
        return tr("已取消 · 保留断点数据");
    }
  }

  IconData _statusIcon(DownloadTaskState state) {
    return switch (state) {
      DownloadTaskState.queued => Icons.schedule_rounded,
      DownloadTaskState.downloading => Icons.downloading_rounded,
      DownloadTaskState.completed => Icons.download_done_rounded,
      DownloadTaskState.failed => Icons.error_outline_rounded,
      DownloadTaskState.cancelled => Icons.pause_circle_outline_rounded,
    };
  }

  Widget _taskCard(BuildContext context, DownloadTask task) {
    final theme = MiuixTheme.of(context);
    final service = DownloadService.instance;
    final active =
        task.state == DownloadTaskState.queued ||
        task.state == DownloadTaskState.downloading;
    final retryable =
        task.state == DownloadTaskState.failed ||
        task.state == DownloadTaskState.cancelled;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: BakaCard(
        insideMargin: const EdgeInsets.fromLTRB(16, 14, 10, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: theme.colors.secondaryContainer,
                    borderRadius: BorderRadius.circular(13),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    _statusIcon(task.state),
                    color: task.state == DownloadTaskState.failed
                        ? theme.colors.error
                        : theme.colors.primary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        task.track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textStyles.subtitle,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          task.track.artists.join(' / '),
                          if (task.quality.isNotEmpty) task.quality,
                        ].where((value) => value.isNotEmpty).join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textStyles.body2.copyWith(
                          color: theme.colors.onSurfaceVariantSummary,
                        ),
                      ),
                    ],
                  ),
                ),
                MiuixOverlayIconDropdownMenu.entries(
                  entries: [
                    MiuixDropdownEntry(
                      items: [
                        if (active)
                          MiuixDropdownItem(
                            text: tr("取消"),
                            icon: const Icon(Icons.close_rounded),
                            onClick: () => unawaited(service.cancel(task.id)),
                          ),
                        if (retryable)
                          MiuixDropdownItem(
                            text: tr("继续下载"),
                            icon: const Icon(Icons.refresh_rounded),
                            onClick: () => service.retry(task.id),
                          ),
                        MiuixDropdownItem(
                          text: tr("移除记录"),
                          icon: const Icon(Icons.delete_outline_rounded),
                          onClick: () => unawaited(service.remove(task.id)),
                        ),
                        if (task.state == DownloadTaskState.completed &&
                            File(task.filePath).existsSync())
                          MiuixDropdownItem(
                            text: tr("删除文件"),
                            icon: const Icon(Icons.delete_forever_outlined),
                            onClick: () => unawaited(
                              service.remove(task.id, deleteFiles: true),
                            ),
                          ),
                      ],
                    ),
                  ],
                  child: const Icon(Icons.more_vert),
                ),
              ],
            ),
            if (task.state == DownloadTaskState.downloading) ...[
              const SizedBox(height: 12),
              MiuixLinearProgressIndicator(
                progress: task.totalBytes > 0 ? task.progress : null,
              ),
            ],
            const SizedBox(height: 8),
            Text(
              _status(task),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textStyles.footnote1.copyWith(
                color: task.state == DownloadTaskState.failed
                    ? theme.colors.error
                    : theme.colors.onSurfaceVariantSummary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);

    final service = DownloadService.instance;
    return MiuixScaffold(
      topBar: MiuixSmallTopAppBar(
        title: tr("下载管理"),
        subtitle: tr("最多 {0} 个任务同时下载", [DownloadService.maxConcurrent]),
        navigationIcon: MiuixIconButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Icon(Icons.arrow_back_rounded),
        ),
        actions: [
          MiuixIconButton(
            onPressed: () => unawaited(service.clearFinished()),
            child: const Icon(Icons.cleaning_services_outlined),
          ),
        ],
      ),
      content: (padding) => Material(
        type: MaterialType.transparency,
        child: ValueListenableBuilder<List<DownloadTask>>(
          valueListenable: service.tasksNotifier,
          builder: (context, tasks, _) {
            if (tasks.isEmpty) {
              final theme = MiuixTheme.of(context);
              return Padding(
                padding: padding,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.download_for_offline_outlined,
                        size: 48,
                        color: theme.colors.onSurfaceVariantSummary,
                      ),
                      const SizedBox(height: 12),
                      Text(tr("下载列表为空"), style: theme.textStyles.title3),
                      const SizedBox(height: 6),
                      Text(
                        tr("在搜索结果的更多菜单中选择“下载”"),
                        style: theme.textStyles.body2.copyWith(
                          color: theme.colors.onSurfaceVariantSummary,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }
            return ListView(
              padding: padding.copyWith(left: 16, right: 16, bottom: 24),
              children: [
                const SizedBox(height: 12),
                for (final task in tasks) _taskCard(context, task),
              ],
            );
          },
        ),
      ),
    );
  }
}
