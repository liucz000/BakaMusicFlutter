import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../l10n/app_locale.dart';
import '../services/workspace_upgrade_notice.dart';
import 'baka_card.dart';

class WorkspaceUpgradeNotice extends StatefulWidget {
  const WorkspaceUpgradeNotice({super.key, this.store});
  final WorkspaceUpgradeNoticeStore? store;
  @override
  State<WorkspaceUpgradeNotice> createState() => _WorkspaceUpgradeNoticeState();
}

class _WorkspaceUpgradeNoticeState extends State<WorkspaceUpgradeNotice> {
  late final _store = widget.store ?? WorkspaceUpgradeNoticeStore.device();
  bool _visible = false, _saving = false, _failed = false;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final visible = await _store.shouldShow();
      if (mounted) setState(() => _visible = visible);
    } catch (_) {
      // Do not claim preservation or acknowledge an unavailable store.
      // This non-blocking notice can be checked again on the next launch.
    }
  }

  Future<void> _dismiss() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      await _store.acknowledge();
      if (mounted) setState(() => _visible = false);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    if (!_visible) return const SizedBox.shrink();
    final theme = MiuixTheme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: BakaCard(
        key: const ValueKey('workspace-upgrade-notice'),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('原有数据已保留'),
                style: theme.textStyles.title3.copyWith(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: theme.colors.onSurface,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                tr('这次更新不会删除原有数据。你可以先听本地音乐。'),
                style: TextStyle(
                  height: 1.5,
                  color: theme.colors.onSurfaceVariantSummary,
                ),
              ),
              const SizedBox(height: 8),
              if (_failed) Text(tr('操作失败，请重试。')),
              MiuixTextButton(
                tr('知道了'),
                minHeight: 48,
                onPressed: _saving ? null : _dismiss,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
