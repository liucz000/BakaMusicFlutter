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
  ) => SizedBox(
    width: 150,
    child: DropdownButtonFormField<String>(
      key: ValueKey('$label:$value'),
      initialValue: value,
      decoration: InputDecoration(labelText: tr(label)),
      isExpanded: true,
      items: [
        DropdownMenuItem(value: '', child: Text(tr('全部'))),
        for (final item in values.entries)
          DropdownMenuItem(value: item.key, child: Text(tr(item.value))),
      ],
      onChanged: (v) {
        setState(() => changed(v ?? ''));
        _filterChanged();
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return WorkspacePageScaffold(
      title: tr('日志'),
      subtitle: '',
      secondary: true,
      topBar: MiuixSmallTopAppBar(
        title: tr('日志'),
        navigationIcon: MiuixIconButton(
          onPressed: () => Navigator.of(context).maybePop(),
          child: MiuixIcon(
            icon: Icons.arrow_back_rounded,
            contentDescription: tr('返回'),
          ),
        ),
      ),
      content: (padding) => Stack(
        fit: StackFit.expand,
        children: [
          AdaptivePageBody(
            padding: padding,
            builder: (context, insets) => ListView(
              padding: insets + const EdgeInsets.all(16),
              children: [
                BakaCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 8,
                        children: [
                          ChoiceChip(
                            label: Text(tr('运行日志')),
                            selected: !_crashes,
                            onSelected: (_) {
                              setState(() {
                                _crashes = false;
                                _category = '';
                              });
                              _filterChanged();
                            },
                          ),
                          ChoiceChip(
                            label: Text(tr('异常记录')),
                            selected: _crashes,
                            onSelected: (_) {
                              setState(() {
                                _crashes = true;
                                _category = '';
                              });
                              _filterChanged();
                            },
                          ),
                        ],
                      ),
                      TextField(
                        controller: _search,
                        decoration: InputDecoration(
                          labelText: tr('搜索日志'),
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: IconButton(
                            tooltip: tr('清除搜索'),
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              _debounce?.cancel();
                              _search.clear();
                              _filterChanged();
                            },
                          ),
                        ),
                        onChanged: (_) {
                          _debounce?.cancel();
                          _debounce = Timer(
                            const Duration(milliseconds: 300),
                            _filterChanged,
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _select('级别', _level, const {
                            'DEBUG': '调试',
                            'INFO': '信息',
                            'WARN': '警告',
                            'ERROR': '错误',
                          }, (v) => _level = v),
                          if (!_crashes)
                            _select(
                              '类型',
                              _category,
                              logCategories,
                              (v) => _category = v,
                            ),
                          FilterChip(
                            label: Text(tr('实时刷新')),
                            selected: _live,
                            onSelected: (v) {
                              setState(() => _live = v);
                              if (v) {
                                _offset = 0;
                                _refresh();
                              }
                            },
                          ),
                          IconButton(
                            tooltip: tr('刷新'),
                            onPressed: _loading ? null : _refresh,
                            icon: const Icon(Icons.refresh),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: [
                          TextButton(
                            onPressed: _busy ? null : () => _export(false),
                            child: Text(tr('导出筛选结果')),
                          ),
                          TextButton(
                            onPressed: _busy ? null : () => _export(true),
                            child: Text(tr('导出全部日志')),
                          ),
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => setState(() => _clear = true),
                            child: Text(tr('清空记录')),
                          ),
                        ],
                      ),
                      Text(tr('日志会自动清理较早记录。导出前请检查是否包含个人信息。')),
                    ],
                  ),
                ),
                if (_error != null || _service.failure != null)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(_error ?? tr(_service.failure!)),
                  ),
                if (_service.dropped + _nativeDropped > 0)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      tr('部分日志未保留：{0} 条', [_service.dropped + _nativeDropped]),
                    ),
                  ),
                if (_notice != null)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: SelectableText(_notice!),
                  ),
                if (_busy) const LinearProgressIndicator(),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(tr('匹配 {0} 条 · 共 {1} 条', [_matched, _total])),
                ),
                if (_entries.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      tr(
                        _loading
                            ? '正在读取日志…'
                            : _crashes
                            ? '暂无异常记录'
                            : '暂无匹配日志，试试调整筛选条件',
                      ),
                    ),
                  ),
                // A page contains at most 200 lightweight rows. Details expand on demand.
                for (final entry in _entries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: BakaCard(
                      insideMargin: EdgeInsets.zero,
                      child: ListTile(
                        isThreeLine: true,
                        title: Text(
                          '${entry['level']} · ${entry['tag']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${_time(entry)}\n${entry['message']}',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => setState(() => _detail = entry),
                      ),
                    ),
                  ),
                Wrap(
                  spacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton(
                      onPressed: _offset == 0 || _loading
                          ? null
                          : () {
                              setState(() {
                                _offset = (_offset - 200).clamp(0, _matched);
                                _live = false;
                              });
                              _refresh();
                            },
                      child: Text(tr('上一页')),
                    ),
                    Text(
                      '${_matched == 0 ? 0 : _offset + 1}–${(_offset + _entries.length).clamp(0, _matched)} / $_matched',
                    ),
                    TextButton(
                      onPressed: _offset + 200 >= _matched || _loading
                          ? null
                          : () {
                              setState(() {
                                _offset += 200;
                                _live = false;
                              });
                              _refresh();
                            },
                      child: Text(tr('下一页')),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Positioned.fill(
            child: AdaptiveOverlayDialog(
              show: _detail != null,
              title: tr('日志详情'),
              onDismissRequest: () => setState(() => _detail = null),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _detail == null
                      ? const SizedBox.shrink()
                      : SizedBox(
                          height: MediaQuery.sizeOf(context).height * .45,
                          child: SingleChildScrollView(
                            child: SelectableText(_text(_detail!)),
                          ),
                        ),
                  Wrap(
                    children: [
                      TextButton(
                        onPressed: _detail == null
                            ? null
                            : () => _action(() async {
                                await Clipboard.setData(
                                  ClipboardData(text: _text(_detail!)),
                                );
                                if (mounted) {
                                  setState(() {
                                    _detail = null;
                                    _notice = tr('已复制');
                                  });
                                }
                              }),
                        child: Text(tr('复制')),
                      ),
                      TextButton(
                        onPressed: () => setState(() => _detail = null),
                        child: Text(tr('关闭')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          Positioned.fill(
            child: AdaptiveOverlayDialog(
              show: _clear,
              title: tr('清空记录'),
              onDismissRequest: () => setState(() => _clear = false),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    tr(_crashes ? '清空所有异常记录？此操作无法撤销。' : '清空所有运行和异常记录？此操作无法撤销。'),
                  ),
                  Wrap(
                    children: [
                      TextButton(
                        onPressed: () => setState(() => _clear = false),
                        child: Text(tr('取消')),
                      ),
                      TextButton(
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
                    ],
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
