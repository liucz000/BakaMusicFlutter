import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/strings.dart';
import '../../services/local_library_service.dart';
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
                      BakaMenu<String>(
                        tooltip: tr('管理 {0}', [source.label]),
                        enabled: !disabled,
                        items: [
                          if (widget.onCleanMissing != null)
                            BakaMenuItem(
                              'clean',
                              tr('清理缺失歌曲'),
                              icon: Icons.cleaning_services_outlined,
                              enabled:
                                  source.availability ==
                                  LocalSourceAvailability.available,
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
                      ),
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
