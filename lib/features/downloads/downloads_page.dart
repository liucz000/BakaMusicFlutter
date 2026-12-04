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
import '../../ui/wallpaper/theme_wallpaper.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../ui/adaptive/adaptive_sheet.dart';
import '../../widgets/baka_menu.dart';
import '../../widgets/baka_category_tab.dart';

class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key, this.service});

  final DownloadService? service;

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

enum _DownloadFilter { all, active, completed, failed, cancelled }

class _DownloadActionsScope extends InheritedWidget {
  const _DownloadActionsScope({required this.flags, required super.child});

  final ({bool failed, bool retryable, bool finished}) flags;

  static ({bool failed, bool retryable, bool finished}) of(
    BuildContext context,
  ) => context
      .dependOnInheritedWidgetOfExactType<_DownloadActionsScope>()!
      .flags;

  @override
  bool updateShouldNotify(_DownloadActionsScope oldWidget) =>
      flags != oldWidget.flags;
}

class _DownloadsPageState extends State<DownloadsPage> {
  _DownloadFilter _filter = _DownloadFilter.all;
  bool _busy = false;
  final _snackbar = MiuixSnackbarHostState();

  @override
  void dispose() {
    _snackbar.dispose();
    super.dispose();
  }

  DownloadService get _service => widget.service ?? DownloadService.instance;

  String _filterLabel(_DownloadFilter filter) => switch (filter) {
    _DownloadFilter.all => tr('全部'),
    _DownloadFilter.active => tr('进行中'),
    _DownloadFilter.completed => tr('已完成'),
    _DownloadFilter.failed => tr('失败'),
    _DownloadFilter.cancelled => tr('已取消'),
  };

  void _feedback(String message) {
    if (!mounted) return;
    unawaited(_snackbar.showSnackbar(message));
  }

  Future<void> _run(Future<String> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      _feedback(await action());
    } catch (_) {
      _feedback(tr('操作未完成，请重试。'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _batchAction(String action) => _run(() async {
    switch (action) {
      case 'retry-failed':
        final count = await _service.retryFailed();
        return tr('已重新加入 {0} 个下载任务', [count]);
      case 'clear-failed':
        final count = await _service.clearFailed();
        return tr('已清除 {0} 条失败记录，文件已保留', [count]);
      case 'clear-finished':
        await _service.clearFinished();
        return tr('已清除已完成和已取消的记录，文件已保留');
      default:
        throw StateError(action);
    }
  });

  Future<void> _taskAction(String action, DownloadTask task) async {
    if (action == 'details') {
      _showDetails(context, task);
      return;
    }
    if (action == 'export') {
      await _run(() async {
        final location = await BackupFileService.saveFile(
          task.filePath,
          fileName: p.basename(task.filePath),
        );
        return location == null ? tr('已取消导出') : tr('文件已导出：{0}', [location]);
      });
      return;
    }
    await _run(() async {
      switch (action) {
        case 'cancel':
          await _service.cancel(task.id);
          return tr('已取消下载');
        case 'retry':
          await _service.retry(task.id);
          return tr('已重新加入下载队列');
        case 'remove':
          await _service.remove(task.id);
          return tr('已移除记录，文件已保留');
        case 'delete':
          await _service.remove(task.id, deleteFiles: true);
          return tr('文件已删除');
        default:
          throw StateError(action);
      }
    });
  }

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
            ? tr('下载中 · {0}% · {1} / {2}', [
                (task.progress * 100).round(),
                received,
                _formatBytes(task.totalBytes),
              ])
            : tr("{0} / 正在获取大小", [received]);
      case DownloadTaskState.completed:
        if (task.warnings.isNotEmpty) {
          return tr("已完成 · {0}", [task.warnings.join('；')]);
        }
        return tr("已完成 · {0}", [p.basename(task.filePath)]);
      case DownloadTaskState.failed:
        return tr('下载失败，请重试或查看详情。');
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

  Widget _taskCard(BuildContext context, DownloadTask task) {
    final theme = MiuixTheme.of(context);
    final active =
        task.state == DownloadTaskState.queued ||
        task.state == DownloadTaskState.downloading;
    final retryable = task.canRetry;

    return Padding(
      key: ValueKey(task.id),
      padding: const EdgeInsets.only(bottom: 8),
      child: BakaCard(
        insideMargin: const EdgeInsets.fromLTRB(12, 8, 4, 10),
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
                if (task.state == DownloadTaskState.failed && retryable)
                  IconButton(
                    tooltip: tr('重试下载'),
                    onPressed: _busy
                        ? null
                        : () => unawaited(_taskAction('retry', task)),
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                BakaMenu<String>(
                  tooltip: tr('更多操作'),
                  enabled: !_busy,
                  onSelected: (action) => unawaited(_taskAction(action, task)),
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
              const SizedBox(height: 8),
              MiuixLinearProgressIndicator(
                progress: task.totalBytes > 0 ? task.progress : null,
              ),
            ],
            const SizedBox(height: 4),
            Text(
              _status(task),
              maxLines: 1,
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
              if (task.state == DownloadTaskState.failed &&
                  task.error != null) ...[
                const SizedBox(height: 12),
                SelectableText(task.error!),
              ],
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

  Widget _overview(BuildContext context, List<int> counts) =>
      SingleChildScrollView(
        key: const ValueKey('download-overview'),
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final filter in _DownloadFilter.values)
              BakaCategoryTab(
                key: ValueKey('download-filter-${filter.name}'),
                label: Text(
                  tr('{0} {1}', [_filterLabel(filter), counts[filter.index]]),
                  maxLines: 1,
                  softWrap: false,
                ),
                selected: _filter == filter,
                onSelected: (_) => setState(() => _filter = filter),
              ),
          ],
        ),
      );

  Widget _configuration(BuildContext context) {
    final theme = MiuixTheme.of(context);
    return BakaCard(
      key: const ValueKey('download-configuration'),
      insideMargin: const EdgeInsets.fromLTRB(16, 4, 4, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            children: [
              Text(tr('同时下载数'), style: theme.textStyles.main),
              BakaMenu<int>(
                key: const ValueKey('download-concurrency'),
                tooltip: tr('同时下载数'),
                enabled: !_busy,
                selected: _service.concurrentLimit,
                items: [
                  for (var limit = 1; limit <= 5; limit++)
                    BakaMenuItem(limit, tr('{0} 个任务', [limit])),
                ],
                onSelected: (limit) => unawaited(
                  _run(() async {
                    await _service.setConcurrentLimit(limit);
                    return tr('同时下载数已设为 {0}', [limit]);
                  }),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        tr('{0} 个任务', [_service.concurrentLimit]),
                        style: theme.textStyles.body2.copyWith(
                          color: theme.colors.primary,
                        ),
                      ),
                      const SizedBox(width: 6),
                      const Icon(Icons.expand_more_rounded, size: 20),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            tr('调低后，正在下载的任务会继续；后续任务按新数量开始。'),
            style: theme.textStyles.footnote1.copyWith(
              color: theme.colors.onSurfaceVariantSummary,
            ),
          ),
          if (_busy) ...[
            const SizedBox(height: 12),
            const MiuixLinearProgressIndicator(),
          ],
        ],
      ),
    );
  }

  Widget _empty(BuildContext context, {required bool allEmpty}) {
    final theme = MiuixTheme.of(context);
    return Padding(
      key: const ValueKey('download-empty'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 40),
      child: Column(
        children: [
          Icon(
            Icons.download_for_offline_outlined,
            size: 48,
            color: theme.colors.onSurfaceVariantSummary,
          ),
          const SizedBox(height: 12),
          Text(
            allEmpty ? tr('下载列表为空') : tr('暂无{0}的任务', [_filterLabel(_filter)]),
            style: theme.textStyles.title3,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            allEmpty ? tr('在歌曲菜单中选择“下载”，即可在这里查看进度。') : tr('可以切换到其他分类查看下载任务。'),
            textAlign: TextAlign.center,
            style: theme.textStyles.body2.copyWith(
              color: theme.colors.onSurfaceVariantSummary,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final service = _service;
    return ThemeWallpaper(
      child: Builder(
        builder: (context) {
          final configuration = ListenableBuilder(
            listenable: service.concurrencyNotifier,
            builder: (context, _) => _configuration(context),
          );
          final topBar = WallpaperSmallTopAppBar(
            title: tr('下载管理'),
            titlePadding: 72,
            navigationIcon: IconButton(
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.arrow_back_rounded),
            ),
            actions: [
              Builder(
                builder: (context) {
                  final flags = _DownloadActionsScope.of(context);
                  return BakaMenu<String>(
                    key: const ValueKey('download-actions'),
                    tooltip: tr('下载操作'),
                    enabled: !_busy,
                    onSelected: (action) => unawaited(_batchAction(action)),
                    items: [
                      BakaMenuItem(
                        'retry-failed',
                        tr('重试失败任务'),
                        icon: Icons.refresh_rounded,
                        enabled: flags.retryable,
                      ),
                      BakaMenuItem(
                        'clear-failed',
                        tr('清除失败记录'),
                        icon: Icons.error_outline_rounded,
                        summary: tr('仅清除记录，保留文件'),
                        enabled: flags.failed,
                      ),
                      BakaMenuItem(
                        'clear-finished',
                        tr('清除已结束记录'),
                        icon: Icons.cleaning_services_outlined,
                        summary: tr('清除已完成和已取消的记录，保留文件'),
                        enabled: flags.finished,
                      ),
                    ],
                    child: const SizedBox.square(
                      dimension: 48,
                      child: Icon(Icons.more_vert_rounded),
                    ),
                  );
                },
              ),
            ],
          );
          return ListenableBuilder(
            listenable: Listenable.merge([
              service.tasksNotifier,
              service.storageErrorNotifier,
            ]),
            builder: (context, _) {
              final tasks = service.tasksNotifier.value;
              final counts = List<int>.filled(_DownloadFilter.values.length, 0);
              final filtered = <DownloadTask>[];
              var failed = false;
              var retryable = false;
              var finished = false;
              for (final task in tasks) {
                final category = switch (task.state) {
                  DownloadTaskState.queued ||
                  DownloadTaskState.downloading => _DownloadFilter.active,
                  DownloadTaskState.completed => _DownloadFilter.completed,
                  DownloadTaskState.failed => _DownloadFilter.failed,
                  DownloadTaskState.cancelled => _DownloadFilter.cancelled,
                };
                counts[_DownloadFilter.all.index]++;
                counts[category.index]++;
                if (_filter == _DownloadFilter.all || _filter == category) {
                  filtered.add(task);
                }
                if (category == _DownloadFilter.failed) {
                  failed = true;
                  retryable = retryable || task.canRetry;
                }
                finished =
                    finished ||
                    category == _DownloadFilter.completed ||
                    category == _DownloadFilter.cancelled;
              }
              final warning = service.storageErrorNotifier.value;
              return _DownloadActionsScope(
                flags: (
                  failed: failed,
                  retryable: retryable,
                  finished: finished,
                ),
                child: MiuixScaffold(
                  snackbarHost: MiuixSnackbarHost(state: _snackbar),
                  containerColor: Colors.transparent,
                  topBar: topBar,
                  content: (padding) => AdaptivePageBody(
                    padding: padding,
                    maxWidth: 720,
                    builder: (context, insets) => Material(
                      type: MaterialType.transparency,
                      child: CustomScrollView(
                        key: const PageStorageKey('downloads-scroll'),
                        slivers: [
                          SliverPadding(
                            padding:
                                insets +
                                const EdgeInsets.fromLTRB(16, 12, 16, 24),
                            sliver: SliverList(
                              delegate: SliverChildBuilderDelegate(
                                (context, index) {
                                  if (index == 0) {
                                    return Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: 12,
                                      ),
                                      child: configuration,
                                    );
                                  }
                                  if (index == 1) {
                                    return Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: 12,
                                      ),
                                      child: _overview(context, counts),
                                    );
                                  }
                                  if (warning != null && index == 2) {
                                    return _storageWarning(context, warning);
                                  }
                                  final taskIndex =
                                      index - 2 - (warning == null ? 0 : 1);
                                  if (filtered.isEmpty) {
                                    return _empty(
                                      context,
                                      allEmpty: tasks.isEmpty,
                                    );
                                  }
                                  return _taskCard(
                                    context,
                                    filtered[taskIndex],
                                  );
                                },
                                childCount:
                                    2 +
                                    (warning == null ? 0 : 1) +
                                    (filtered.isEmpty ? 1 : filtered.length),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
