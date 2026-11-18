import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/strings.dart';
import '../../services/local_import_controller.dart';
import '../../widgets/baka_card.dart';

/// Embedded progress UI. The owning feature retains and shuts down the controller.
/// This widget neither acquires file grants nor starts an import on mount.
class LocalImportPanel extends StatefulWidget {
  const LocalImportPanel({
    super.key,
    required this.controller,
    this.onRestart,
    this.compactCompleted = false,
  });
  final LocalImportController controller;
  final Future<void> Function()? onRestart;
  final bool compactCompleted;

  @override
  State<LocalImportPanel> createState() => _LocalImportPanelState();
}

class _LocalImportPanelState extends State<LocalImportPanel> {
  bool _busy = false;
  bool _commandFailed = false;
  bool _expanded = false;
  bool _dismissed = false;
  Timer? _dismissTimer;
  LocalImportPhase? _lastPhase;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_updatePhase);
    _updatePhase();
  }

  @override
  void didUpdateWidget(covariant LocalImportPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_updatePhase);
      widget.controller.addListener(_updatePhase);
      _lastPhase = null;
      _updatePhase();
    }
  }

  void _updatePhase() {
    final phase = widget.controller.phase;
    if (_lastPhase == phase) return;
    _lastPhase = phase;
    _dismissTimer?.cancel();
    _dismissed = false;
    _expanded = false;
    if (phase == LocalImportPhase.complete) _scheduleDismiss();
  }

  void _scheduleDismiss() {
    _dismissTimer?.cancel();
    final completed = widget.controller.completedAt;
    final elapsed = completed == null
        ? Duration.zero
        : DateTime.now().difference(completed);
    final remaining = const Duration(milliseconds: 1200) - elapsed;
    if (remaining <= Duration.zero) {
      _dismissed = true;
      return;
    }
    _dismissTimer = Timer(remaining, _dismiss);
  }

  void _dismiss() {
    _dismissTimer?.cancel();
    if (mounted) setState(() => _dismissed = true);
  }

  void _showDetails(bool expanded) {
    _dismissTimer?.cancel();
    setState(() => _expanded = expanded);
    if (!expanded) _scheduleDismiss();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_updatePhase);
    _dismissTimer?.cancel();
    super.dispose();
  }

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
      if (_dismissed) return const SizedBox.shrink();
      final closeButton = IconButton(
        tooltip: tr('关闭扫描提示'),
        onPressed: _dismiss,
        icon: const Icon(Icons.close_rounded),
      );
      final theme = MiuixTheme.of(context);
      final title = switch (phase) {
        LocalImportPhase.idle => tr('等待选择音乐目录'),
        LocalImportPhase.starting => tr('正在准备扫描'),
        LocalImportPhase.running =>
          controller.enriching ? tr('正在补全歌曲信息') : tr('正在扫描音乐目录'),
        LocalImportPhase.paused => tr('扫描已暂停'),
        LocalImportPhase.complete => tr('目录扫描完成'),
        LocalImportPhase.cancelled => tr('扫描已取消'),
        LocalImportPhase.error => tr('扫描遇到问题'),
      };
      if (widget.compactCompleted &&
          phase == LocalImportPhase.complete &&
          !_expanded) {
        return BakaCard(
          child: Row(
            children: [
              Expanded(
                child: MiuixArrowPreference(
                  title: title,
                  summary: tr('已识别 {0} 首歌曲 · 跳过 {1} 项', [
                    controller.imported,
                    controller.skipped,
                  ]),
                  onClick: () => _showDetails(true),
                ),
              ),
              closeButton,
            ],
          ),
        );
      }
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
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(title, style: theme.textStyles.title3),
                    ),
                  ),
                  if (phase == LocalImportPhase.complete) closeButton,
                ],
              ),
              const SizedBox(height: 12),
              Text(
                tr('已检查 {0} 项 · 已加入曲库 {1} 项 · 已跳过 {2} 项', [
                  controller.examined,
                  controller.imported,
                  controller.skipped,
                ]),
              ),
              if (phase == LocalImportPhase.cancelled) ...[
                const SizedBox(height: 8),
                Text(tr('已加入曲库的音乐会保留，取消扫描不会删除文件。')),
              ],
              if (phase == LocalImportPhase.error || _commandFailed) ...[
                const SizedBox(height: 8),
                // Do not expose raw native errors containing private directory paths.
                Text(
                  tr('请检查音乐目录是否可以访问，然后重试。已加入曲库的音乐会保留。'),
                  style: TextStyle(color: theme.colors.error),
                ),
              ],
              if (_busy) ...[const SizedBox(height: 8), Text(tr('正在处理…'))],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (widget.compactCompleted &&
                      phase == LocalImportPhase.complete)
                    TextButton(
                      onPressed: () => _showDetails(false),
                      child: Text(tr('收起扫描详情')),
                    ),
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
                    button(tr('取消扫描'), controller.cancel),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}
