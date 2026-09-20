import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/strings.dart';
import '../../services/local_import_controller.dart';
import '../../widgets/baka_card.dart';

/// Embedded progress UI. The owning feature retains and shuts down the controller.
/// This widget neither acquires file grants nor starts an import on mount.
class LocalImportPanel extends StatefulWidget {
  const LocalImportPanel({super.key, required this.controller, this.onRestart});
  final LocalImportController controller;
  final Future<void> Function()? onRestart;

  @override
  State<LocalImportPanel> createState() => _LocalImportPanelState();
}

class _LocalImportPanelState extends State<LocalImportPanel> {
  bool _busy = false;
  bool _commandFailed = false;

  Future<void> _command(Future<void> Function() command) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _commandFailed = false;
    });
    try {
      await command();
    } catch (_) {
      if (mounted) setState(() => _commandFailed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final controller = widget.controller;
      final phase = controller.phase;
      final theme = MiuixTheme.of(context);
      final title = switch (phase) {
        LocalImportPhase.idle => tr('等待选择音乐目录'),
        LocalImportPhase.starting => tr('正在准备导入'),
        LocalImportPhase.running => tr('正在扫描音乐目录'),
        LocalImportPhase.paused => tr('导入已暂停'),
        LocalImportPhase.complete => tr('目录扫描完成'),
        LocalImportPhase.cancelled => tr('导入已取消'),
        LocalImportPhase.error => tr('导入遇到问题'),
      };
      Widget button(String label, Future<void> Function() command) =>
          MiuixTextButton(
            label,
            minHeight: 48,
            onPressed: _busy ? null : () => _command(command),
          );
      return BakaCard(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                liveRegion: true,
                child: Text(title, style: theme.textStyles.title3),
              ),
              const SizedBox(height: 12),
              Text(
                tr('已检查 {0} 项 · 已导入 {1} 项 · 已跳过 {2} 项', [
                  controller.examined,
                  controller.imported,
                  controller.skipped,
                ]),
              ),
              const SizedBox(height: 8),
              Text(tr('导入数量为音频候选文件，不代表全部可播放。')),
              if (phase == LocalImportPhase.cancelled) ...[
                const SizedBox(height: 8),
                Text(tr('已入库的文件会保留，取消不会删除音乐。')),
              ],
              if (phase == LocalImportPhase.error || _commandFailed) ...[
                const SizedBox(height: 8),
                // Do not expose raw native errors containing private directory paths.
                Text(
                  tr('请检查目录访问状态后重试；已入库的文件会保留。'),
                  style: TextStyle(color: theme.colors.error),
                ),
              ],
              if (_busy) ...[const SizedBox(height: 8), Text(tr('正在处理…'))],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (phase == LocalImportPhase.running)
                    button(tr('暂停'), controller.pause),
                  if (phase == LocalImportPhase.paused)
                    button(tr('继续'), controller.resume),
                  if (phase == LocalImportPhase.error)
                    if (controller.hasSession)
                      button(tr('重试'), controller.resume)
                    else if (widget.onRestart != null)
                      button(tr('重新选择目录'), widget.onRestart!),
                  if (controller.hasSession &&
                      phase != LocalImportPhase.complete)
                    button(tr('取消导入'), controller.cancel),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}
