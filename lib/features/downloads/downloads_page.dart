import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/widgets/baka_card.dart';

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:path/path.dart' as p;

import '../../download/download_service.dart';
import '../mv/mv_labels.dart';
import '../../services/backup_file_service.dart';
import '../../ui/adaptive/adaptive_layout.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../ui/adaptive/adaptive_sheet.dart';
import '../../widgets/baka_menu.dart';

class DownloadsPage extends StatelessWidget {
  const DownloadsPage({super.key, this.service});

  final DownloadService? service;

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
        return task.isVideo ? tr('已取消 · 重试将重新下载') : tr("已取消 · 保留断点数据");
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

  Widget _taskCard(
    BuildContext context,
    DownloadTask task,
    DownloadService service,
  ) {
    final theme = MiuixTheme.of(context);
    final active =
        task.state == DownloadTaskState.queued ||
        task.state == DownloadTaskState.downloading;
    final retryable = task.canRetry;

    return Padding(
      key: ValueKey(task.id),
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
                          if (task.isVideo) 'MV',
                          if (task.quality.isNotEmpty)
                            task.isVideo
                                ? formatMvQualityLabel(
                                    task.qualityLabel ?? task.quality,
                                    key: task.quality,
                                  )
                                : task.quality,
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
                BakaMenu<String>(
                  tooltip: tr('更多操作'),
                  onSelected: (action) {
                    switch (action) {
                      case 'details':
                        _showDetails(context, task);
                      case 'cancel':
                        unawaited(service.cancel(task.id));
                      case 'retry':
                        service.retry(task.id);
                      case 'remove':
                        unawaited(service.remove(task.id));
                      case 'delete':
                        unawaited(service.remove(task.id, deleteFiles: true));
                      case 'export':
                        unawaited(_exportTask(context, task));
                    }
                  },
                  items: [
                    BakaMenuItem(
                      'details',
                      tr('详情'),
                      icon: Icons.info_outline_rounded,
                    ),
                    if (active)
                      BakaMenuItem(
                        'cancel',
                        tr('取消'),
                        icon: Icons.close_rounded,
                      ),
                    if (retryable)
                      BakaMenuItem(
                        'retry',
                        tr('继续下载'),
                        icon: Icons.refresh_rounded,
                      ),
                    BakaMenuItem(
                      'remove',
                      tr('移除记录'),
                      icon: Icons.delete_outline_rounded,
                    ),
                    if (task.state == DownloadTaskState.completed &&
                        task.filePath.isNotEmpty &&
                        File(task.filePath).existsSync())
                      BakaMenuItem(
                        'delete',
                        tr('删除文件'),
                        icon: Icons.delete_forever_outlined,
                        destructive: true,
                      ),
                    if ((Platform.isIOS || task.isVideo) &&
                        task.state == DownloadTaskState.completed &&
                        task.filePath.isNotEmpty &&
                        File(task.filePath).existsSync())
                      BakaMenuItem(
                        'export',
                        tr('导出到文件'),
                        icon: Icons.ios_share_rounded,
                      ),
                  ],
                  child: const SizedBox.square(
                    dimension: 48,
                    child: Icon(Icons.more_vert),
                  ),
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

  Future<void> _exportTask(BuildContext context, DownloadTask task) async {
    try {
      final location = await BackupFileService.saveFile(
        task.filePath,
        fileName: p.basename(task.filePath),
      );
      if (location != null && context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tr('文件已导出：{0}', [location]))));
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tr('导出失败：{0}', [error]))));
      }
    }
  }

  void _showDetails(BuildContext context, DownloadTask task) => unawaited(
    showAdaptiveSheet<void>(
      context,
      builder: (context) => AdaptiveSheetBody(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                task.track.title,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 16),
              SelectableText(_status(task)),
              if (task.filePath.isNotEmpty) ...[
                const SizedBox(height: 12),
                SelectableText(task.filePath),
              ],
              const SizedBox(height: 16),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(tr('关闭')),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _storageWarning(BuildContext context, String message) => Padding(
    key: const ValueKey('download-storage-warning'),
    padding: const EdgeInsets.only(bottom: 12),
    child: BakaCard(
      insideMargin: const EdgeInsets.all(16),
      child: Text(
        message,
        style: MiuixTheme.of(context).textStyles.body2
            .copyWith(color: MiuixTheme.of(context).colors.error),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);

    final service = this.service ?? DownloadService.instance;
    final compact = AdaptiveLayout.of(context).compactHeight;
    return MiuixScaffold(
      topBar: MiuixSmallTopAppBar(
        title: tr("下载管理"),
        subtitle: compact
            ? ''
            : tr("最多 {0} 个任务同时下载", [DownloadService.maxConcurrent]),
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
      content: (padding) => AdaptivePageBody(
        padding: padding,
        builder: (context, padding) => Material(
          type: MaterialType.transparency,
          child: ListenableBuilder(
            listenable: Listenable.merge([
              service.tasksNotifier,
              service.storageErrorNotifier,
            ]),
            builder: (context, _) {
              final tasks = service.tasksNotifier.value;
              final warning = service.storageErrorNotifier.value;
              if (tasks.isEmpty) {
                final theme = MiuixTheme.of(context);
                return CustomScrollView(
                  slivers: [
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Padding(
                        padding:
                            padding + const EdgeInsets.symmetric(vertical: 24),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (warning != null)
                                _storageWarning(context, warning),
                              Icon(
                                Icons.download_for_offline_outlined,
                                size: 48,
                                color: theme.colors.onSurfaceVariantSummary,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                tr("下载列表为空"),
                                style: theme.textStyles.title3,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                tr("在搜索结果的更多菜单中选择“下载”"),
                                textAlign: TextAlign.center,
                                style: theme.textStyles.body2.copyWith(
                                  color: theme.colors.onSurfaceVariantSummary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              }
              return ListView.builder(
                key: const PageStorageKey('downloads-scroll'),
                padding: padding + const EdgeInsets.only(top: 12, bottom: 24),
                itemCount: tasks.length + (warning == null ? 0 : 1),
                itemBuilder: (context, index) {
                  if (warning != null && index == 0) {
                    return _storageWarning(context, warning);
                  }
                  return _taskCard(
                    context,
                    tasks[index - (warning == null ? 0 : 1)],
                    service,
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}
