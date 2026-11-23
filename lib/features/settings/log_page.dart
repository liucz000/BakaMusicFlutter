import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../core/app_log.dart';
import '../../l10n/app_locale.dart';
import '../../services/backup_file_service.dart';
import '../../ui/adaptive/adaptive_dialog.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../ui/adaptive/adaptive_page_route.dart';
import '../../ui/adaptive/adaptive_sheet.dart';
import '../../ui/wallpaper/theme_wallpaper.dart';
import '../../widgets/baka_menu.dart';
import '../../ui/shell/workspace_page_scaffold.dart';
import '../../widgets/baka_card.dart';

class LogPreference extends StatelessWidget {
  const LogPreference({super.key});
  @override
  Widget build(BuildContext context) => MiuixArrowPreference(
    title: tr('日志'),
    summary: tr('查看运行记录与导出诊断信息'),
    onClick: () => Navigator.of(context).push(
      AdaptivePageRoute<void>(
        settings: const RouteSettings(name: '/settings/logs'),
        builder: (_) => const LogPage(),
      ),
    ),
  );
}

const logCategories = <String, String>{
  'app': '应用',
  'crash': '异常',
  'playback': '播放',
  'lyrics': '歌词',
  'library': '音乐库',
  'download': '下载',
  'plugin': '插件',
  'network': '网络',
  'native': '原生',
  'platform': '系统',
};

class LogPage extends StatefulWidget {
  const LogPage({super.key, this.service});
  final AppLog? service;
  @override
  State<LogPage> createState() => _LogPageState();
}

class _LogPageState extends State<LogPage> with WidgetsBindingObserver {
  AppLog get _service => widget.service ?? AppLog.instance;
  final _search = TextEditingController();
  Timer? _timer, _debounce;
  List<Map<String, dynamic>> _entries = [];
  String _level = '', _category = '';
  String? _error, _notice;
  bool _crashes = false, _live = true, _loading = false, _busy = false;
  bool _clear = false;
  bool _foreground = true;
  Map<String, dynamic>? _detail;
  int _matched = 0, _total = 0, _offset = 0, _generation = 0;
  int _nativeDropped = 0;

  Map<String, Object?> get _filter => {
    'query': _search.text,
    'level': _level,
    'category': _category,
    'crashes': _crashes,
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_foreground &&
          TickerMode.valuesOf(context).enabled &&
          _live &&
          !_loading &&
          !_busy &&
          _detail == null &&
          !_clear) {
        _refresh();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground && _live) _refresh();
  }

  Future<void> _refresh() async {
    final generation = ++_generation;
    setState(() => _loading = true);
    try {
      final result = await _service.command({
        'op': 'read',
        ..._filter,
        'offset': _offset,
        'limit': 200,
      });
      if (!mounted || generation != _generation) return;
      setState(() {
        _entries = (result['entries'] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _matched = result['matched'] as int;
        _total = result['total'] as int;
        _nativeDropped = (result['dropped'] as num?)?.toInt() ?? 0;
        _error = result['persistent'] != true || result['storageError'] != null
            ? tr('日志存储不可用，当前记录可能无法保留')
            : null;
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _error = tr('读取日志失败，请重试'));
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  void _filterChanged() {
    _offset = 0;
    _refresh();
  }

  Future<void> _action(Future<void> Function() body) async {
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await body();
    } catch (_) {
      if (mounted) setState(() => _notice = tr('操作失败，请重试'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export(bool all) => _action(() async {
    final result = await _service.command({
      'op': 'export',
      if (!all) ..._filter,
      'environment': _service.environment,
    });
    final path = await BackupFileService.save(
      'BakaMusic-logs-${DateTime.now().millisecondsSinceEpoch}.txt',
      result['text'] as String,
      mimeType: 'text/plain',
    );
    if (mounted) {
      setState(
        () => _notice = path == null ? tr('已取消导出') : tr('日志已导出：{0}', [path]),
      );
    }
  });

  String _text(Map<String, dynamic> entry) =>
      '${_time(entry)} [${entry['level']}] ${entry['category']}/${entry['tag']}\n'
      'session: ${entry['session'] ?? ''}\n'
      '${entry['message']}\n${entry['detail']}';
  String _time(Map<String, dynamic> entry) =>
      DateTime.fromMillisecondsSinceEpoch((entry['time'] as num).toInt())
          .toLocal()
          .toString();

  Widget _select(
    String label,
    String value,
    Map<String, String> values,
    ValueChanged<String> changed,
  ) {
    final keys = ['', ...values.keys];
    return MiuixWindowDropdownPreference(
      title: tr(label),
      items: [tr('全部'), ...values.values.map(tr)],
      selectedIndex: keys.indexOf(value),
      insideMargin: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      onSelectedIndexChange: (index) {
        setState(() => changed(keys[index]));
        _filterChanged();
      },
    );
  }

  Widget _iconAction(
    String label,
    IconData icon,
    VoidCallback? action, {
    Color? color,
  }) => Tooltip(
    message: tr(label),
    child: SizedBox.square(
      dimension: 40,
      child: MiuixIconButton(
        onPressed: action,
        child: Icon(icon, size: 22, color: color),
      ),
    ),
  );

  Future<void> _showDetail(Map<String, dynamic> entry) async {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _detail = entry);
    try {
      await showAppAdaptiveSheet<void>(
        context,
        builder: (sheetContext) => AdaptiveSheetBody(
          heightFraction: .82,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 32,
                    height: 4,
                    decoration: BoxDecoration(
                      color: MiuixTheme.of(sheetContext).colors.dividerLine,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('日志详情'),
                        style: MiuixTheme.of(sheetContext).textStyles.title4,
                      ),
                    ),
                    _iconAction(
                      '复制',
                      Icons.copy_rounded,
                      () => _action(() async {
                        await Clipboard.setData(
                          ClipboardData(text: _text(entry)),
                        );
                        if (sheetContext.mounted) {
                          Navigator.of(sheetContext).pop();
                        }
                        if (mounted) {
                          setState(() => _notice = tr('已复制到剪贴板'));
                        }
                      }),
                    ),
                    _iconAction(
                      '关闭',
                      Icons.close_rounded,
                      () => Navigator.of(sheetContext).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                BakaCard(
                  cornerRadius: 16,
                  insideMargin: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      _LogDetailField(label: tr('时间'), value: _time(entry)),
                      _LogDetailField(
                        label: tr('级别'),
                        value: '${entry['level']}',
                      ),
                      _LogDetailField(
                        label: tr('分类'),
                        value: tr(
                          logCategories[entry['category']] ??
                              '${entry['category']}',
                        ),
                      ),
                      _LogDetailField(
                        label: tr('标签'),
                        value: '${entry['tag']}',
                      ),
                      if ('${entry['session'] ?? ''}'.isNotEmpty)
                        _LogDetailField(
                          label: tr('会话'),
                          value: '${entry['session']}',
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                _detailText(sheetContext, tr('消息'), '${entry['message']}'),
                if ('${entry['detail'] ?? ''}'.trim().isNotEmpty) ...[
                  const SizedBox(height: 24),
                  _detailText(sheetContext, tr('详细信息'), '${entry['detail']}'),
                ],
              ],
            ),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _detail = null);
    }
  }

  Widget _detailText(BuildContext context, String label, String value) {
    final theme = MiuixTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: theme.textStyles.body2.copyWith(
            color: theme.colors.onSurfaceVariantSummary,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        SelectableText(
          value,
          style: theme.textStyles.body2.copyWith(
            color: theme.colors.onSurface,
            height: 1.5,
          ),
        ),
      ],
    );
  }

  Widget _header(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final notices = [
      if (_error != null || _service.failure != null)
        _error ?? tr(_service.failure!),
      if (_service.dropped + _nativeDropped > 0)
        tr('部分日志未保留：{0} 条', [_service.dropped + _nativeDropped]),
      ?_notice,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (final crashes in [false, true]) ...[
              if (crashes) const SizedBox(width: 9),
              Expanded(
                child: Semantics(
                  selected: _crashes == crashes,
                  inMutuallyExclusiveGroup: true,
                  child: Material(
                    color: _crashes == crashes
                        ? WallpaperScope.surface(
                            context,
                            theme.colors.surfaceContainer,
                          )
                        : Colors.transparent,
                    shape: MiuixSquircleBorder(
                      cornerRadius: 12,
                      side: BorderSide(color: theme.colors.outline, width: 1),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () {
                        setState(() {
                          _crashes = crashes;
                          _category = '';
                        });
                        _filterChanged();
                      },
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 42),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: Text(
                            tr(crashes ? '异常记录' : '运行日志'),
                            textAlign: TextAlign.center,
                            style: theme.textStyles.body1.copyWith(
                              color: _crashes == crashes
                                  ? theme.colors.onSurface
                                  : theme.colors.onSurfaceVariantSummary,
                              fontWeight: _crashes == crashes
                                  ? FontWeight.w700
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),
        BakaCard(
          cornerRadius: 16,
          insideMargin: EdgeInsets.zero,
          child: Column(
            children: [
              _select('级别', _level, const {
                'DEBUG': '调试',
                'INFO': '信息',
                'WARN': '警告',
                'ERROR': '错误',
              }, (value) => _level = value),
              if (!_crashes) ...[
                const _LogDivider(),
                _select(
                  '分类',
                  _category,
                  logCategories,
                  (value) => _category = value,
                ),
              ],
              const _LogDivider(),
              MiuixSwitchPreference(
                title: tr('实时刷新'),
                value: _live,
                insideMargin: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 14,
                ),
                onChanged: (value) {
                  setState(() => _live = value);
                  if (value) {
                    _offset = 0;
                    _refresh();
                  }
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        BakaCard(
          cornerRadius: 16,
          insideMargin: EdgeInsets.zero,
          child: TextField(
            controller: _search,
            style: theme.textStyles.body2.copyWith(
              color: theme.colors.onSurface,
            ),
            decoration: InputDecoration(
              hintText: tr('搜索日志'),
              hintStyle: theme.textStyles.body2.copyWith(
                color: theme.colors.onSurfaceVariantSummary,
              ),
              prefixIcon: Icon(
                Icons.search_rounded,
                size: 22,
                color: theme.colors.onSurfaceVariantSummary,
              ),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: tr('清除搜索'),
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: () {
                        _debounce?.cancel();
                        setState(_search.clear);
                        _filterChanged();
                      },
                    ),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              filled: false,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 16,
              ),
            ),
            onChanged: (_) {
              setState(() {});
              _debounce?.cancel();
              _debounce = Timer(
                const Duration(milliseconds: 300),
                _filterChanged,
              );
            },
          ),
        ),
        for (final notice in notices) ...[
          const SizedBox(height: 12),
          BakaCard(
            cornerRadius: 16,
            insideMargin: const EdgeInsets.all(16),
            child: SelectableText(
              notice,
              style: theme.textStyles.body2.copyWith(
                color: theme.colors.onSurface,
              ),
            ),
          ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 20, 4, 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  tr('匹配 {0} 条 · 共 {1} 条', [_matched, _total]),
                  style: theme.textStyles.footnote1.copyWith(
                    color: theme.colors.onSurfaceVariantSummary,
                  ),
                ),
              ),
              _iconAction(
                '刷新',
                Icons.refresh_rounded,
                _loading || _busy ? null : _refresh,
              ),
            ],
          ),
        ),
        if (_busy || (_loading && _entries.isEmpty))
          const LinearProgressIndicator(minHeight: 2),
        if (_entries.isEmpty)
          BakaCard(
            cornerRadius: 16,
            insideMargin: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 32,
            ),
            child: Text(
              tr(
                _loading
                    ? '正在读取日志…'
                    : _crashes
                    ? '暂无异常记录'
                    : '暂无匹配日志，可尝试调整筛选。',
              ),
              textAlign: TextAlign.center,
              style: theme.textStyles.body2.copyWith(
                color: theme.colors.onSurfaceVariantSummary,
              ),
            ),
          ),
      ],
    );
  }

  Widget _pagination() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Row(
      children: [
        _iconAction(
          '上一页',
          Icons.chevron_left_rounded,
          _offset == 0 || _loading
              ? null
              : () {
                  setState(() {
                    _offset = (_offset - 200).clamp(0, _matched);
                    _live = false;
                  });
                  _refresh();
                },
        ),
        Expanded(
          child: Text(
            '${_matched == 0 ? 0 : _offset + 1}–${(_offset + _entries.length).clamp(0, _matched)} / $_matched',
            textAlign: TextAlign.center,
            style: MiuixTheme.of(context).textStyles.footnote1.copyWith(
              color: MiuixTheme.of(context).colors.onSurfaceVariantSummary,
            ),
          ),
        ),
        _iconAction(
          '下一页',
          Icons.chevron_right_rounded,
          _offset + 200 >= _matched || _loading
              ? null
              : () {
                  setState(() {
                    _offset += 200;
                    _live = false;
                  });
                  _refresh();
                },
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    // A secondary route must paint its own wallpaper: the outgoing workspace
    // remains painted beneath it throughout the route transition.
    return ThemeWallpaper(child: Builder(builder: _buildPage));
  }

  Widget _buildPage(BuildContext context) {
    final theme = MiuixTheme.of(context);
    return WorkspacePageScaffold(
      title: tr('日志'),
      subtitle: '',
      secondary: true,
      topBar: WallpaperHeaderBlur(
        child: MiuixSmallTopAppBar(
          title: tr('日志'),
          color: WallpaperScope.surface(
            context,
            theme.colors.surface,
            header: true,
          ),
          navigationIcon: _iconAction(
            '返回',
            Icons.arrow_back_rounded,
            () => Navigator.of(context).maybePop(),
          ),
          actions: [
            SizedBox.square(
              dimension: 40,
              child: BakaMenu<bool>(
                tooltip: tr('导出日志'),
                enabled: !_busy,
                items: [
                  BakaMenuItem(
                    false,
                    tr('导出筛选结果'),
                    icon: Icons.filter_alt_outlined,
                  ),
                  BakaMenuItem(
                    true,
                    tr('导出全部日志'),
                    icon: Icons.description_outlined,
                    summary: tr('分享前请检查是否包含个人信息。'),
                  ),
                ],
                onSelected: _export,
                child: const Icon(Icons.ios_share_rounded, size: 22),
              ),
            ),
            const SizedBox(width: 4),
            _iconAction(
              '清空记录',
              Icons.delete_outline_rounded,
              _busy
                  ? null
                  : () {
                      FocusManager.instance.primaryFocus?.unfocus();
                      setState(() => _clear = true);
                    },
              color: theme.colors.error,
            ),
          ],
        ),
      ),
      content: (padding) => Stack(
        fit: StackFit.expand,
        children: [
          AdaptivePageBody(
            padding: padding,
            builder: (context, insets) => ListView.builder(
              key: const PageStorageKey('log-entries'),
              padding: insets + const EdgeInsets.fromLTRB(12, 8, 12, 24),
              itemCount: _entries.length + 2,
              itemBuilder: (context, index) {
                if (index == 0) return _header(context);
                if (index == _entries.length + 1) {
                  return _matched > 200
                      ? _pagination()
                      : const SizedBox(height: 16);
                }
                final entry = _entries[index - 1];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _LogEntryCard(
                    key: ValueKey(entry['id']),
                    entry: entry,
                    onTap: () => _showDetail(entry),
                  ),
                );
              },
            ),
          ),
          Positioned.fill(
            child: AdaptiveOverlayDialog(
              show: _clear,
              title: tr('清空记录'),
              summary: tr(
                _crashes ? '清空全部异常记录？此操作无法撤销。' : '清空全部运行和异常记录？此操作无法撤销。',
              ),
              onDismissRequest: () => setState(() => _clear = false),
              content: Row(
                children: [
                  Expanded(
                    child: MiuixTextButton(
                      tr('取消'),
                      onPressed: () => setState(() => _clear = false),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: MiuixButton(
                      onPressed: _busy
                          ? null
                          : () {
                              setState(() => _clear = false);
                              _action(() async {
                                await _service.command({
                                  'op': 'clear',
                                  'crashes': _crashes,
                                });
                                _offset = 0;
                                await _refresh();
                              });
                            },
                      child: Text(tr('清空')),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LogDivider extends StatelessWidget {
  const _LogDivider();
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 18),
    child: Divider(
      height: 1,
      thickness: .5,
      color: MiuixTheme.of(context).colors.dividerLine,
    ),
  );
}

class _LogEntryCard extends StatelessWidget {
  const _LogEntryCard({super.key, required this.entry, required this.onTap});
  final Map<String, dynamic> entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final level = '${entry['level']}';
    final accent = switch (level) {
      'ERROR' || 'CRASH' => theme.colors.error,
      'WARN' || 'WARNING' =>
        theme.brightness == Brightness.dark
            ? const Color(0xFFE9BC70)
            : const Color(0xFF926117),
      'DEBUG' => theme.colors.onSurfaceVariantSummary,
      _ => theme.colors.primary,
    };
    final time = DateTime.fromMillisecondsSinceEpoch(
      (entry['time'] as num).toInt(),
    ).toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    return BakaCard(
      cornerRadius: 16,
      insideMargin: const EdgeInsets.all(16),
      onPressed: onTap,
      feedbackType: MiuixPressFeedbackType.sink,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 6,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: .12),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      level,
                      style: TextStyle(
                        color: accent,
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: .4,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      tr(
                        logCategories[entry['category']] ??
                            '${entry['category']}',
                      ),
                      style: theme.textStyles.body2.copyWith(
                        color: theme.colors.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              Text(
                '${two(time.hour)}:${two(time.minute)}:${two(time.second)}',
                style: theme.textStyles.footnote1.copyWith(
                  color: theme.colors.onSurfaceVariantSummary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '${entry['message']}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textStyles.body2.copyWith(
              color: theme.colors.onSurface,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            '${entry['tag']}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textStyles.footnote1.copyWith(
              color: theme.colors.onSurfaceVariantSummary,
            ),
          ),
        ],
      ),
    );
  }
}

class _LogDetailField extends StatelessWidget {
  const _LogDetailField({required this.label, required this.value});
  final String label, value;
  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            label,
            style: theme.textStyles.footnote1.copyWith(
              color: theme.colors.onSurfaceVariantSummary,
            ),
          ),
          const SizedBox(height: 3),
          SelectableText(
            value,
            style: theme.textStyles.body2.copyWith(
              color: theme.colors.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}
