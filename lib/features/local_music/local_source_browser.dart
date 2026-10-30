import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/strings.dart';
import '../../services/local_library_service.dart';
import '../../widgets/baka_card.dart';
import '../../widgets/baka_menu.dart';

/// Bounded browsing only. Platform permission and rescanning remain explicit.
class LocalSourceBrowser extends StatefulWidget {
  const LocalSourceBrowser({
    super.key,
    required this.library,
    required this.onSelect,
    this.selectedId,
    this.revision = 0,
    this.disabled = false,
    this.initiallyExpanded = false,
    this.onRemove,
    this.onCleanMissing,
  });
  final LocalLibraryService library;
  final Future<void> Function(String) onSelect;
  final Future<void> Function(LocalSource)? onRemove, onCleanMissing;
  final String? selectedId;
  final bool disabled, initiallyExpanded;
  final int revision;
  @override
  State<LocalSourceBrowser> createState() => _LocalSourceBrowserState();
}

class _LocalSourceBrowserState extends State<LocalSourceBrowser> {
  bool _expanded = false, _loading = false, _failed = false;
  List<LocalSource> _sources = const [];
  final _previous = <String?>[];
  String? _cursor;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
    if (_expanded) _load();
  }

  @override
  void didUpdateWidget(LocalSourceBrowser oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.library != widget.library) {
      _request++;
      _expanded = widget.initiallyExpanded;
      _loading = _failed = false;
      _sources = const [];
      _previous.clear();
      _cursor = null;
      if (_expanded) _load();
    } else if (oldWidget.revision != widget.revision && _expanded) {
      _load();
    }
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final sources = await widget.library.sourcePage(
        afterId: _cursor,
        limit: 50,
      );
      if (!mounted || request != _request) return;
      setState(() => _sources = sources);
    } catch (_) {
      if (mounted && request == _request) setState(() => _failed = true);
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final disabled = widget.disabled || _loading;
    if (widget.initiallyExpanded) return _managementView(context, disabled);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!widget.initiallyExpanded)
          MiuixArrowPreference(
            title: tr(_expanded ? '收起来源' : '切换音乐来源'),
            onClick: widget.disabled
                ? null
                : () {
                    setState(() => _expanded = !_expanded);
                    if (_expanded) _load();
                  },
          ),
        if (_expanded) ...[
          Text(
            tr(
              widget.initiallyExpanded
                  ? '音乐保留在原目录中。移除目录只清理曲库记录，不会删除设备上的文件。'
                  : '切换来源会取消当前扫描，不改变播放队列。需要更新文件时，请重新扫描当前来源。',
            ),
          ),
          if (_loading) Text(tr('正在读取来源…')),
          if (_failed) Text(tr('来源读取失败，请重试。')),
          if (!_loading && !_failed) ...[
            if (_sources.isEmpty) Text(tr('本页没有来源')),
            for (final source in _sources)
              Semantics(
                key: ValueKey('local-source-${source.id}'),
                selected: source.id == widget.selectedId,
                child: Row(
                  children: [
                    Expanded(
                      child: MiuixArrowPreference(
                        title: source.label,
                        summary: source.id == widget.selectedId
                            ? tr('当前来源 · {0}', [localSourceStatus(source)])
                            : localSourceStatus(source),
                        onClick: disabled || source.id == widget.selectedId
                            ? null
                            : () => widget.onSelect(source.id),
                      ),
                    ),
                    if (widget.onRemove != null ||
                        widget.onCleanMissing != null)
                      _managementMenu(source, disabled),
                  ],
                ),
              ),
          ],
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              MiuixTextButton(
                tr('刷新来源'),
                minHeight: 48,
                onPressed: disabled ? null : _load,
              ),
              if (_previous.isNotEmpty)
                MiuixTextButton(
                  tr('上一页来源'),
                  minHeight: 48,
                  onPressed: disabled
                      ? null
                      : () {
                          _cursor = _previous.removeLast();
                          _load();
                        },
                ),
              if (!_failed && _sources.length == 50)
                MiuixTextButton(
                  tr('下一页来源'),
                  minHeight: 48,
                  onPressed: disabled
                      ? null
                      : () {
                          _previous.add(_cursor);
                          _cursor = _sources.last.id;
                          _load();
                        },
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _managementView(BuildContext context, bool disabled) {
    final theme = MiuixTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 8, bottom: 12),
          child: Row(
            children: [
              Expanded(
                child: Text(tr('已添加的目录'), style: theme.textStyles.subtitle),
              ),
              IconButton(
                tooltip: tr('刷新来源'),
                onPressed: disabled ? null : _load,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
        ),
        if (_loading)
          BakaCard(
            insideMargin: const EdgeInsets.all(24),
            child: Semantics(
              liveRegion: true,
              child: Row(
                children: [
                  SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: theme.colors.primary,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(child: Text(tr('正在读取来源…'))),
                ],
              ),
            ),
          )
        else if (_failed)
          _directoryNotice(
            context,
            icon: Icons.folder_off_outlined,
            title: tr('来源读取失败，请重试。'),
            action: TextButton.icon(
              onPressed: widget.disabled ? null : _load,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Text(tr('重试')),
            ),
          )
        else if (_sources.isEmpty)
          _directoryNotice(
            context,
            icon: Icons.folder_open_rounded,
            title: tr(_previous.isEmpty ? '还没有添加目录' : '本页没有来源'),
            summary: _previous.isEmpty ? tr('添加一个音乐目录，就能在这里浏览和播放。') : null,
          )
        else
          for (final source in _sources)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _directoryCard(context, source, disabled),
            ),
        if (_previous.isNotEmpty || (!_failed && _sources.length == 50))
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 16),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (_previous.isNotEmpty)
                  MiuixTextButton(
                    tr('上一页来源'),
                    minHeight: 48,
                    onPressed: disabled
                        ? null
                        : () {
                            _cursor = _previous.removeLast();
                            _load();
                          },
                  ),
                if (!_failed && _sources.length == 50)
                  MiuixTextButton(
                    tr('下一页来源'),
                    minHeight: 48,
                    onPressed: disabled
                        ? null
                        : () {
                            _previous.add(_cursor);
                            _cursor = _sources.last.id;
                            _load();
                          },
                  ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.shield_outlined,
                size: 16,
                color: theme.colors.onSurfaceVariantSummary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tr('音乐保留在原目录中。移除目录只清理曲库记录，不会删除设备上的文件。'),
                  style: theme.textStyles.footnote1.copyWith(
                    color: theme.colors.onSurfaceVariantSummary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _directoryNotice(
    BuildContext context, {
    required IconData icon,
    required String title,
    String? summary,
    Widget? action,
  }) {
    final theme = MiuixTheme.of(context);
    return BakaCard(
      insideMargin: const EdgeInsets.all(24),
      child: Column(
        children: [
          Icon(icon, size: 36, color: theme.colors.onSurfaceVariantSummary),
          const SizedBox(height: 16),
          Text(
            title,
            style: theme.textStyles.subtitle,
            textAlign: TextAlign.center,
          ),
          if (summary != null) ...[
            const SizedBox(height: 8),
            Text(
              summary,
              textAlign: TextAlign.center,
              style: theme.textStyles.body2.copyWith(
                color: theme.colors.onSurfaceVariantSummary,
              ),
            ),
          ],
          if (action != null) ...[const SizedBox(height: 12), action],
        ],
      ),
    );
  }

  Widget _directoryCard(
    BuildContext context,
    LocalSource source,
    bool disabled,
  ) {
    final theme = MiuixTheme.of(context);
    final selected = source.id == widget.selectedId;
    final available = source.availability == LocalSourceAvailability.available;
    final statusColor = available
        ? theme.colors.onSurfaceVariantSummary
        : theme.colors.error;
    return Semantics(
      key: ValueKey('local-source-${source.id}'),
      selected: selected,
      child: BakaCard(
        insideMargin: EdgeInsets.zero,
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: disabled || selected
                    ? null
                    : () => widget.onSelect(source.id),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 8, 20),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: theme.colors.primary.withValues(alpha: .10),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          source.kind == LocalSourceKind.managedFiles
                              ? Icons.audio_file_outlined
                              : Icons.folder_rounded,
                          size: 24,
                          color: theme.colors.primary,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              source.label,
                              style: theme.textStyles.main.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              localSourceStatus(source),
                              style: theme.textStyles.footnote1.copyWith(
                                color: statusColor,
                              ),
                            ),
                            if (selected) ...[
                              const SizedBox(height: 10),
                              Text(
                                tr('当前来源'),
                                style: theme.textStyles.footnote1.copyWith(
                                  color: theme.colors.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (widget.onRemove != null || widget.onCleanMissing != null)
              _managementMenu(source, disabled)
            else
              const SizedBox(width: 12),
          ],
        ),
      ),
    );
  }

  Widget _managementMenu(LocalSource source, bool disabled) => BakaMenu<String>(
    tooltip: tr('管理 {0}', [source.label]),
    enabled: !disabled,
    items: [
      if (widget.onCleanMissing != null)
        BakaMenuItem(
          'clean',
          tr('清理缺失歌曲'),
          icon: Icons.cleaning_services_outlined,
          enabled: source.availability == LocalSourceAvailability.available,
        ),
      if (widget.onRemove != null)
        BakaMenuItem(
          'remove',
          tr('移除目录'),
          icon: Icons.remove_circle_outline,
          destructive: true,
        ),
    ],
    onSelected: (value) {
      if (value == 'remove') {
        widget.onRemove?.call(source);
      } else {
        widget.onCleanMissing?.call(source);
      }
    },
    child: const SizedBox.square(
      dimension: 48,
      child: Icon(Icons.more_horiz_rounded),
    ),
  );
}

String localSourceStatus(LocalSource source) =>
    tr(switch (source.availability) {
      LocalSourceAvailability.available => '可用',
      LocalSourceAvailability.permissionRequired =>
        source.grantRef?.startsWith('android-original-document-v1:') == true
            ? '需要文件访问权限'
            : '需要目录访问权限',
      LocalSourceAvailability.offline => '来源离线',
    });
