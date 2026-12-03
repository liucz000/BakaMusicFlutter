import 'package:flutter_miuix/miuix.dart' show MiuixScaffold;
import 'package:baka_music/l10n/app_locale.dart';

import 'dart:async';
import 'dart:io';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../download/download_directory.dart';
import '../../rust/bridge.dart';
import '../../ui/wallpaper/theme_wallpaper.dart';
import '../../ui/wallpaper/wallpaper_settings.dart';
import '../../widgets/baka_menu.dart';
import '../../ui/adaptive/adaptive_sheet.dart';
import '../../ui/adaptive/adaptive_layout.dart';
import 'local_plugin_import.dart';
import 'plugin_network_dialog.dart';
import '../../services/external_document_inbox.dart';
import '../../plugins/plugin_import_content.dart';
import '../../plugins/plugin_contract.dart' show pluginSourceByteLimit;
import '../../plugins/plugin_display_name.dart';
import '../../plugins/phone_plugin_import.dart';
import 'phone_plugin_import_panel.dart';

class PluginsPage extends StatefulWidget {
  const PluginsPage({super.key, this.wallpaperSettings});
  final WallpaperSettings? wallpaperSettings;
  @override
  State<PluginsPage> createState() => _PluginsPageState();
}

class _PluginsPageState extends State<PluginsPage> {
  final _input = TextEditingController();
  final _bridge = RustBridge.instance;
  bool _busy = false;
  bool _reordering = false;
  bool _selecting = false;
  bool _showPluginNetwork = false;
  final Set<String> _selected = {};
  String? _batchMessage;
  final Set<String> _toggling = {};
  final Map<String, bool> _optimisticEnabled = {};
  Future<void> _toggleQueue = Future.value();
  String? _message;
  bool _externalImportBusy = false;

  @override
  void initState() {
    super.initState();
    ExternalDocumentInbox.instance.revision.addListener(_drainExternalPlugins);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _drainExternalPlugins(),
    );
  }

  @override
  void dispose() {
    ExternalDocumentInbox.instance.revision.removeListener(
      _drainExternalPlugins,
    );
    _input.dispose();
    super.dispose();
  }

  Future<void> _drainExternalPlugins() async {
    if (!mounted || _externalImportBusy || _busy || _reordering) return;
    _externalImportBusy = true;
    try {
      final candidates = <ExternalDocument>{};
      for (final document in ExternalDocumentInbox.instance.pending) {
        if (!document.isReadable) continue;
        final file = File(document.path);
        try {
          if (await file.length() <= pluginSourceByteLimit &&
              isPluginImportContent(await file.readAsString())) {
            candidates.add(document);
          }
        } on FileSystemException {
          continue;
        } on FormatException {
          continue;
        }
      }
      final documents = ExternalDocumentInbox.instance.takeWhere(
        candidates.contains,
      );
      for (final document in documents) {
        if (!mounted) {
          ExternalDocumentInbox.instance.requeue([document]);
          break;
        }
        if (document.error != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(tr("文件读取失败：{0}", [document.error!]))),
          );
          continue;
        }
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(tr("导入插件？")),
            content: Text(document.name),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(tr("取消")),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(tr("导入")),
              ),
            ],
          ),
        );
        if (confirmed != true) {
          await document.delete();
          continue;
        }
        try {
          final source = await File(document.path).readAsString();
          final previous = {
            for (final item in _bridge.installedPlugins)
              item['id']: item['source'],
          };
          await _bridge.importPluginContent(document.name, source);
          _showImportedSection(previous);
          await document.delete();
          if (mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(tr("插件已导入"))));
          }
        } catch (error) {
          if (mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(tr("导入失败：{0}", [error]))));
          }
        }
      }
    } finally {
      _externalImportBusy = false;
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || _reordering || !mounted) return;
    setState(() {
      _busy = true;
      _message = null;
      _batchMessage = null;
    });
    try {
      await action();
      if (mounted) setState(() => _message = '操作完成');
    } catch (e) {
      if (mounted) {
        setState(() {
          _message = e.toString();
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
      unawaited(_drainExternalPlugins());
    }
  }

  String _importKind = 'auto';

  Future<void> _import() => _run(() async {
    final previous = {
      for (final item in _bridge.installedPlugins) item['id']: item['source'],
    };
    // Clipboard URLs may carry a BOM; stripping it prevents falling through
    // to File.length(), which produces a misleading PathNotFoundException.
    final input = _input.text.replaceFirst('\uFEFF', '').trim();
    if (_isRemotePluginUrl(input)) {
      final result = await _bridge.reloadPluginsFromUrls([
        input,
      ], kind: _importKind);
      _showImportedSection(previous, kind: _importKind);
      if (result.failures.isNotEmpty) {
        throw StateError(result.failures.join('\n'));
      }
    } else {
      if (input.isEmpty) {
        throw FormatException(tr('请输入插件地址或选择本地文件。'));
      }
      final file = File(input);
      if (await file.length() > pluginSourceByteLimit) {
        throw FormatException(tr("插件超过 10 MB"));
      }
      await _bridge.importPluginContent(
        file.uri.pathSegments.last,
        await file.readAsString(),
        kind: _importKind,
      );
    }
    _showImportedSection(previous, kind: _importKind);
  });

  void _showImportedSection(
    Map<String?, String?> previous, {
    String kind = 'auto',
  }) {
    if (!mounted) return;
    final changed = _bridge.installedPlugins.where(
      (item) =>
          !previous.containsKey(item['id']) ||
          previous[item['id']] != item['source'],
    );
    if (changed.any((item) => item['kind'] == 'resolver')) {
      setState(() => _sectionKind = 'resolver');
    } else if (changed.any((item) => item['kind'] == 'provider')) {
      setState(() => _sectionKind = 'provider');
    } else if (kind == 'lx') {
      setState(() => _sectionKind = 'resolver');
    }
  }

  bool _isRemotePluginUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  Future<void> _pick() => _run(() async {
    final previous = {
      for (final item in _bridge.installedPlugins) item['id']: item['source'],
    };
    final channel = const MethodChannel('cc.baka.music/documents');
    final info = await DownloadDirectory.storageInfo();
    if ((info?['sdk'] as int? ?? 30) <= 29 &&
        !await Permission.storage.isGranted &&
        !await Permission.storage.request().isGranted) {
      throw StateError(tr("请授予存储访问权限后重试"));
    }
    try {
      await importLocalPlugins(
        channel: channel,
        importPlugin: (name, source) =>
            _bridge.importPluginContent(name, source, kind: _importKind),
      );
    } finally {
      // A multi-file import can install valid sources before reporting failures.
      _showImportedSection(previous);
    }
  });

  // Retired/current installations can share an ID, so use this record's name.
  String _legacyPluginName(Map<String, String> item) {
    final name = item['name'];
    return name != null && name.trim().isNotEmpty && name.trim() != item['id']
        ? name
        : tr('音乐插件');
  }

  Future<void> _upgradeLegacy(Map<String, String> item) async {
    final replacementId = item['replacementId'];
    final targets = _bridge.pluginCatalog
        .where(
          (plugin) =>
              plugin.kind == 'provider' &&
              (replacementId == null || plugin.id == replacementId),
        )
        .toList();
    if (targets.isEmpty) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('先添加新版插件')),
          content: Text(
            replacementId == null
                ? tr('请先添加对应的新版音乐插件，再回到旧插件选择“迁移到新版”。旧插件已停用，收藏和歌单仍然保留。')
                : tr('上次迁移尚未完成。请重新添加并启用“{0}”，再继续迁移；关联记录将继续使用上次选择的插件。', [
                    pluginDisplayName(
                      replacementId,
                      fallbackName: item['replacementName'],
                    ),
                  ]),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('关闭')),
            ),
          ],
        ),
      );
      return;
    }
    final targetId = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(tr('选择对应的新版插件')),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Text(
              tr('请选择与“{0}”对应的音乐插件，收藏、歌单等记录会改用它。', [_legacyPluginName(item)]),
            ),
          ),
          for (final target in targets)
            SimpleDialogOption(
              key: ValueKey('plugin-upgrade-target-${target.id}'),
              onPressed: () => Navigator.pop(context, target.id),
              child: Text(target.displayName),
            ),
        ],
      ),
    );
    if (targetId == null || !mounted) return;
    final target = targets.firstWhere((plugin) => plugin.id == targetId);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(tr('迁移到 {0}？', [target.displayName])),
        content: Text(
          tr(
            '将“{0}”的收藏、歌单和其他关联记录迁移到所选插件。迁移成功后删除旧插件文件。若未完成，请保留旧插件并重试。请确认两个插件对应同一个音乐来源。',
            [_legacyPluginName(item)],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('确认迁移')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(() => _bridge.migrateLegacyPlugin(item['id']!, targetId));
  }

  Future<void> _migrateData(PluginCatalogItem source) async {
    if (_busy || _reordering || _selecting) return;
    late List<PluginCatalogItem> targets;
    try {
      targets = await _bridge.pluginDataMigrationTargets(source.id);
    } catch (error) {
      if (mounted) setState(() => _message = error.toString());
      return;
    }
    if (!mounted) return;
    if (targets.isEmpty) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('迁移数据')),
          content: Text(tr('请先添加并启用同平台的其他音乐插件。若上次迁移未完成，请恢复之前选择的目标插件后重试。')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('关闭')),
            ),
          ],
        ),
      );
      return;
    }
    final targetId = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(tr('选择目标插件')),
        children: [
          for (final target in targets)
            SimpleDialogOption(
              key: ValueKey('plugin-migrate-target-${target.id}'),
              onPressed: () => Navigator.pop(context, target.id),
              child: Text(target.displayName),
            ),
        ],
      ),
    );
    if (targetId == null || !mounted) return;
    final target = targets.firstWhere((plugin) => plugin.id == targetId);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(tr('迁移到 {0}？', [target.displayName])),
        content: Text(
          tr(
            '将“{0}”的收藏、歌单、播放记录和其他关联数据迁移到所选插件。两个插件都会保留，插件设置不会改变。请确认它们使用同一平台的歌曲和歌单编号。',
            [source.displayName],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('确认迁移')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(() => _bridge.migratePluginData(source.id, targetId));
  }

  Future<void> _remove(String id, String name, {bool legacy = false}) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(tr("删除 {0}？", [name])),
        content: Text(tr("移除插件及其本地脚本，已收藏歌曲将保留。")),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr("取消")),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr("删除")),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _run(
        () =>
            legacy ? _bridge.removeLegacyPlugin(id) : _bridge.removePlugin(id),
      );
    }
  }

  List<Map<String, String>> get _selectedPlugins => _bridge.installedPlugins
      .where((item) => _selected.contains(item['id']))
      .toList();

  Future<void> _batchRemove() async {
    final items = _selectedPlugins;
    if (_busy || _reordering || items.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('删除选中的 {0} 个插件？', [items.length])),
        content: Text(tr('移除插件及其本地脚本，已收藏歌曲将保留。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('取消')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('删除')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(() async {
      await _toggleQueue;
      await _bridge.removePlugins(items.map((item) => item['id']!));
      if (!mounted) return;
      _selected.clear();
      _batchMessage = tr('已删除 {0} 个插件', [items.length]);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('已移除 {0} 个插件', [items.length]))),
      );
    });
  }

  Future<void> _batchUpdate() async {
    final items = _selectedPlugins;
    if (items.isEmpty) return;
    await _run(() async {
      await _toggleQueue;
      var succeeded = 0;
      var skipped = 0;
      final failures = <String>[];
      // Submit the whole snapshot so the bridge can overlap source downloads.
      final remote = items
          .where((item) => _isRemotePluginUrl(item['srcUrl'] ?? ''))
          .toList();
      skipped = items.length - remote.length;
      final result = await _bridge.reloadPluginsFromUrls(
        remote.map((item) => item['srcUrl']!),
      );
      for (final item in remote) {
        if (result.restoredUrls.contains(item['srcUrl'])) {
          succeeded++;
          if (mounted) _selected.remove(item['id']);
        } else {
          final errors = result.failures
              .where((error) => error.startsWith('${item['srcUrl']}：'))
              .toList();
          failures.add(
            '${item['id']}: ${(errors.isEmpty ? result.failures : errors).join('\n')}',
          );
        }
      }
      if (!mounted) return;
      _batchMessage = [
        tr('批量更新完成：成功 {0}，失败 {1}，跳过 {2}', [
          succeeded,
          failures.length,
          skipped,
        ]),
        if (skipped > 0) tr('没有在线地址的本地插件已跳过。'),
        ...failures,
      ].join('\n');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('更新：成功 {0}，失败 {1}，跳过 {2}', [
              succeeded,
              failures.length,
              skipped,
            ]),
          ),
        ),
      );
    });
  }

  Widget _batchControls() => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            key: const ValueKey('plugin-batch-update'),
            onPressed: _busy || _selectedPlugins.isEmpty ? null : _batchUpdate,
            icon: const Icon(Icons.update_rounded),
            label: Text(tr('批量更新')),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: OutlinedButton.icon(
            key: const ValueKey('plugin-batch-delete'),
            onPressed: _busy || _selectedPlugins.isEmpty ? null : _batchRemove,
            icon: const Icon(Icons.delete_outline),
            label: Text(tr('批量删除')),
          ),
        ),
      ],
    ),
  );

  Widget _selectAll(List<Map<String, String>> visible) {
    final ids = visible.map((item) => item['id']!).toSet();
    final all = ids.isNotEmpty && ids.every(_selected.contains);
    return Semantics(
      checked: all,
      mixed: !all && ids.any(_selected.contains),
      label: tr('全选'),
      child: IconButton(
        key: const ValueKey('plugin-batch-select-all'),
        tooltip: tr('全选'),
        onPressed: _busy || ids.isEmpty
            ? null
            : () => setState(() {
                if (all) {
                  _selected.removeAll(ids);
                } else {
                  _selected.addAll(ids);
                }
              }),
        icon: const Icon(Icons.select_all_rounded),
      ),
    );
  }

  void _togglePlugin(String id, bool enabled) {
    if (_toggling.contains(id)) return;
    final affected = {id};
    setState(() {
      _toggling.addAll(affected);
      for (final pluginId in affected) {
        _optimisticEnabled[pluginId] = pluginId == id && enabled;
      }
    });
    _toggleQueue = _toggleQueue.then((_) async {
      try {
        await _bridge.setPluginEnabled(id, enabled);
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(tr("插件开关保存失败：{0}", [error]))));
        }
      } finally {
        if (mounted) {
          setState(() {
            _toggling.removeAll(affected);
            for (final pluginId in affected) {
              _optimisticEnabled.remove(pluginId);
            }
          });
        }
      }
    });
  }

  Future<void> _logs(String id) => _run(() async {
    final logs = await _bridge.callEntry(id, '__hostLogs', []);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(tr("插件日志")),
        content: SizedBox(
          width: 600,
          child: SingleChildScrollView(
            child: SelectableText(
              (logs as List).isEmpty ? tr("暂无日志") : logs.join('\n'),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr("关闭")),
          ),
        ],
      ),
    );
  });

  Future<void> _variables(
    Map<String, String> item,
    PluginCatalogItem plugin,
  ) async {
    final saved = jsonDecode(item['variables'] ?? '{}') as Map;
    final controllers = <String, TextEditingController>{};
    for (final v in plugin.userVariables) {
      final key = v['key'];
      if (key is String) {
        controllers[key] = TextEditingController(
          text: saved[key]?.toString() ?? v['defaultValue']?.toString() ?? '',
        );
      }
    }
    try {
      final values = await showDialog<Map<String, String>>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(tr("{0} · 配置", [plugin.displayName])),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final v in plugin.userVariables)
                  if (controllers.containsKey(v['key']))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: TextField(
                        controller: controllers[v['key']],
                        decoration: InputDecoration(
                          labelText: (v['name'] ?? v['key']).toString(),
                          helperText: v['hint']?.toString(),
                        ),
                        obscureText: v['type'] == 'password',
                      ),
                    ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr("取消")),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, {
                for (final e in controllers.entries) e.key: e.value.text,
              }),
              child: Text(tr("保存")),
            ),
          ],
        ),
      );
      if (values != null) {
        await _run(() => _bridge.setPluginVariables(item['id']!, values));
      }
    } finally {
      for (final c in controllers.values) {
        c.dispose();
      }
    }
  }

  String _sectionKind = 'provider';

  Future<void> _showImport() async {
    var working = false;
    var phone = false;
    PhonePluginImportClient? phoneClient;
    Map<String?, String?> previous = {};
    _message = null;
    await showAdaptiveSheet<void>(
      context,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, update) => Padding(
          padding: const EdgeInsets.all(24),
          child: SingleChildScrollView(
            child: FocusTraversalGroup(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    tr('添加插件'),
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(tr('导入你信任的插件，扩展音乐来源。')),
                  const SizedBox(height: 20),
                  SegmentedButton<bool>(
                    key: const ValueKey('plugin-import-tabs'),
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(value: false, label: Text(tr('链接导入'))),
                      ButtonSegment(value: true, label: Text(tr('手机导入'))),
                    ],
                    selected: {phone},
                    onSelectionChanged: working
                        ? null
                        : (value) {
                            if (phone == value.first) return;
                            FocusScope.of(sheetContext).unfocus();
                            update(() {
                              phone = value.first;
                              if (phone) {
                                phoneClient = _bridge
                                    .createPhonePluginImportClient();
                                previous = {
                                  for (final item in _bridge.installedPlugins)
                                    item['id']: item['source'],
                                };
                              }
                            });
                          },
                  ),
                  const SizedBox(height: 16),
                  if (phone)
                    PhonePluginImportPanel(
                      client: phoneClient!,
                      kind: _importKind,
                      onImported: () {
                        _showImportedSection(previous, kind: _importKind);
                        if (sheetContext.mounted) Navigator.pop(sheetContext);
                      },
                    )
                  else ...[
                    TextField(
                      key: const ValueKey('plugin-import-input'),
                      controller: _input,
                      enabled: !working,
                      decoration: InputDecoration(
                        labelText: tr('插件或订阅地址'),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    BakaMenu<String>(
                      key: const ValueKey('plugin-import-kind'),
                      tooltip: tr('插件类型'),
                      selected: _importKind,
                      enabled: !working,
                      items: [
                        BakaMenuItem(
                          'auto',
                          tr('自动识别'),
                          icon: Icons.auto_awesome_outlined,
                        ),
                        BakaMenuItem(
                          'v2',
                          tr('音乐插件'),
                          icon: Icons.extension_outlined,
                        ),
                        BakaMenuItem(
                          'lx',
                          tr('LX 音源'),
                          icon: Icons.graphic_eq_rounded,
                        ),
                      ],
                      onSelected: (value) => update(() {
                        _importKind = value;
                        _message = null;
                      }),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            const Icon(Icons.extension_outlined, size: 20),
                            const SizedBox(width: 12),
                            Expanded(child: Text(tr('插件类型'))),
                            Text(
                              {
                                'auto': tr('自动识别'),
                                'v2': tr('音乐插件'),
                                'lx': tr('LX 音源'),
                              }[_importKind]!,
                            ),
                            const SizedBox(width: 8),
                            const Icon(Icons.expand_more, size: 18),
                          ],
                        ),
                      ),
                    ),
                    if (_message != null &&
                        _message != '操作完成' &&
                        _importKind == 'auto')
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(tr('请选择插件类型后重新导入。')),
                      ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      key: const ValueKey('plugin-import-submit'),
                      onPressed: working
                          ? null
                          : () async {
                              update(() => working = true);
                              await _import();
                              if (!sheetContext.mounted) return;
                              update(() => working = false);
                              if (_message == '操作完成') {
                                Navigator.pop(sheetContext);
                              }
                            },
                      icon: working
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.add_rounded),
                      label: Text(tr(working ? '正在导入…' : '导入插件')),
                    ),
                  ],
                  if (Platform.isAndroid)
                    TextButton.icon(
                      key: const ValueKey('plugin-import-local-file'),
                      onPressed: working
                          ? null
                          : () async {
                              update(() => working = true);
                              await _pick();
                              if (!sheetContext.mounted) return;
                              update(() => working = false);
                              if (_message == '操作完成') {
                                Navigator.pop(sheetContext);
                              }
                            },
                      icon: const Icon(Icons.folder_open_rounded),
                      label: Text(tr('从设备选择插件或订阅（可多选）')),
                    ),
                  if (_message != null && _message != '操作完成')
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        _message!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ).whenComplete(() async {
      // A popped sheet can remain mounted through its exit animation.
      // Close the receiver as soon as dismissal completes its route future.
      try {
        await phoneClient?.stop();
      } catch (_) {
        // Cleanup diagnostics must not expose a credential-bearing address.
      }
    });
  }

  bool _isConvertedLxResolver(PluginCatalogItem? plugin) {
    final conversion = plugin?.manifest['conversion'];
    return conversion is Map && conversion['format'] == 'lx-to-v2';
  }

  Future<void> _chooseResolver(PluginCatalogItem provider) async {
    if (_busy || _selecting) return;
    final chosen = await showBakaChoices<String>(
      context,
      title: tr('选择解析方式'),
      selected: _bridge.resolverFor(provider.id)?.id ?? '',
      items: [
        BakaMenuItem('', tr('使用插件自带音源'), icon: Icons.music_note_rounded),
        for (final resolver in _bridge.pluginCatalog.where(
          (p) => p.kind == 'resolver' && p.sources.contains(provider.sourceId),
        ))
          BakaMenuItem(
            resolver.id,
            resolver.displayName,
            icon: _isConvertedLxResolver(resolver)
                ? Icons.graphic_eq_rounded
                : Icons.extension_rounded,
            summary: pluginSourceDisplayCodes(resolver).join(' · '),
            enabled: _bridge.installedPlugins.any(
              (item) => item['id'] == resolver.id && item['enabled'] != 'false',
            ),
          ),
      ],
    );
    if (chosen == null || !mounted) return;
    await _run(
      () => _bridge.bindResolver(provider.id, chosen.isEmpty ? null : chosen),
    );
  }

  Future<void> _reorder(
    List<Map<String, String>> visible,
    int oldIndex,
    int newIndex,
  ) async {
    if (_busy || _reordering || _selecting || oldIndex == newIndex) return;
    final ids = visible.map((p) => p['id']!).toList();
    ids.insert(newIndex, ids.removeAt(oldIndex));
    final visibleIds = ids.toSet();
    var cursor = 0;
    _reordering = true;
    try {
      await _bridge.reorderPlugins([
        for (final p in _bridge.installedPlugins)
          visibleIds.contains(p['id']) ? ids[cursor++] : p['id']!,
      ]);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tr("排序保存失败：{0}", [error]))));
      }
    } finally {
      if (mounted) setState(() => _reordering = false);
    }
  }

  Widget _pluginCard(Map<String, String> item, int index) {
    final colors = Theme.of(context).colorScheme;
    final id = item['id']!;
    final legacy = item['requiresUpgrade'] == 'true';
    final p = legacy ? null : _bridge.installedPluginInfo(id);
    final enabled =
        !legacy && (_optimisticEnabled[id] ?? (item['enabled'] != 'false'));
    final isResolver = item['kind'] == 'resolver';
    final isLxResolver = isResolver && (legacy || _isConvertedLxResolver(p));
    final name = legacy ? _legacyPluginName(item) : pluginDisplayName(id);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 24),
      padding: const EdgeInsets.fromLTRB(0, 20, 0, 10),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: colors.outlineVariant.withValues(alpha: .5),
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (_selecting && !legacy)
                Semantics(
                  label: tr('选择 {0}', [name]),
                  checked: _selected.contains(id),
                  child: SizedBox.square(
                    dimension: 44,
                    child: Center(
                      child: Checkbox(
                        key: ValueKey('plugin-select-$id'),
                        value: _selected.contains(id),
                        shape: const CircleBorder(),
                        activeColor: colors.primary,
                        checkColor: colors.onPrimary,
                        onChanged: _busy
                            ? null
                            : (value) => setState(() {
                                if (value == true) {
                                  _selected.add(id);
                                } else {
                                  _selected.remove(id);
                                }
                              }),
                      ),
                    ),
                  ),
                )
              else
                Container(
                  key: ValueKey('plugin-logo-$id'),
                  width: 44,
                  height: 44,
                  margin: const EdgeInsets.only(right: 12),
                  decoration: BoxDecoration(
                    color: isLxResolver
                        ? colors.tertiaryContainer
                        : colors.primaryContainer,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    isLxResolver
                        ? Icons.graphic_eq_rounded
                        : Icons.extension_rounded,
                    color: isLxResolver
                        ? colors.onTertiaryContainer
                        : colors.onPrimaryContainer,
                    size: 23,
                  ),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        if (p?.displayVersion.isNotEmpty ?? false)
                          p!.displayVersion,
                        if (p?.author.isNotEmpty ?? false) p!.author,
                        enabled ? tr("已启用") : tr("已停用"),
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Semantics(
                label: tr('启用 {0}', [name]),
                child: Switch(
                  key: ValueKey('plugin-switch-$id'),
                  value: enabled,
                  onChanged:
                      legacy || _busy || _selecting || _toggling.contains(id)
                      ? null
                      : (v) => _togglePlugin(id, v),
                ),
              ),
            ],
          ),
          if (p?.supportsResolverBinding ?? false)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: ValueKey('plugin-resolver-${p!.id}'),
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(44, 44),
                ),
                onPressed: _busy || _selecting
                    ? null
                    : () => _chooseResolver(p),
                icon: const Icon(Icons.graphic_eq_rounded, size: 18),
                label: Text(
                  _bridge.resolverFor(id)?.displayName ?? tr('使用插件自带音源'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          if (p?.description.isNotEmpty ?? false)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                p!.description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          if (legacy)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr(
                      isResolver
                          ? '旧版LX解析已停用。可尝试自动升级；升级完成后替换旧版本，失败时保留旧版本以便重试。'
                          : '旧版插件已停用，收藏和歌单已保留。先添加对应的新版插件，再迁移关联记录。',
                    ),
                    style: TextStyle(
                      fontSize: 13,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  TextButton.icon(
                    key: ValueKey('plugin-upgrade-$id'),
                    onPressed: _busy || _selecting
                        ? null
                        : () => isResolver
                              ? _run(() => _bridge.upgradeLegacyLxPlugin(id))
                              : _upgradeLegacy(item),
                    icon: const Icon(Icons.upgrade_rounded),
                    label: Text(tr(isResolver ? '自动升级LX解析' : '迁移到新版')),
                  ),
                ],
              ),
            ),
          if (!legacy && (item['error']?.isNotEmpty ?? false))
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                item['error']!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: colors.error),
              ),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              ReorderableDragStartListener(
                index: index,
                enabled: !legacy && !_busy && !_reordering && !_selecting,
                child: Tooltip(
                  message: tr("拖动排序"),
                  child: Padding(
                    padding: EdgeInsets.only(right: 12, top: 12, bottom: 12),
                    child: Icon(Icons.drag_handle_rounded),
                  ),
                ),
              ),
              Expanded(
                child: isResolver
                    ? Text(
                        p == null
                            ? tr("解析插件")
                            : pluginSourceDisplayCodes(p).join(' · '),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          letterSpacing: .6,
                          color: colors.onSurfaceVariant,
                        ),
                      )
                    : Text(
                        p?.capabilities
                                .where(
                                  (m) => [
                                    'search',
                                    'lyrics.get',
                                    'collections.get',
                                    'collections.members',
                                  ].contains(m),
                                )
                                .map(
                                  (m) => {
                                    'search': tr("搜索"),
                                    'lyrics.get': tr("歌词"),
                                    'collections.get': tr("专辑"),
                                    'collections.members': tr("歌单"),
                                  }[m],
                                )
                                .join(' · ') ??
                            tr("音乐插件"),
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
              ),
              BakaMenu<String>(
                tooltip: tr("插件选项"),
                enabled: !_busy && !_selecting,
                onSelected: (value) {
                  switch (value) {
                    case 'migrate':
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) _migrateData(p!);
                      });
                    case 'resolver':
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) _chooseResolver(p!);
                      });
                    case 'update':
                      _run(() async {
                        final result = await _bridge.reloadPluginsFromUrls([
                          item['srcUrl']!,
                        ]);
                        if (result.failures.isNotEmpty) {
                          throw StateError(result.failures.join('\n'));
                        }
                      });
                    case 'logs':
                      _logs(id);
                    case 'config':
                      _variables(item, p!);
                    case 'remove':
                      _remove(id, name, legacy: legacy);
                    case 'info':
                      showDialog<void>(
                        context: context,
                        builder: (context) => AlertDialog(
                          scrollable: true,
                          title: Text(name),
                          content: SingleChildScrollView(
                            child: SelectableText(
                              [
                                name,
                                isResolver ? tr('解析插件') : tr('音乐插件'),
                                if ((p?.displayVersion ?? item['version'] ?? '')
                                    .isNotEmpty)
                                  tr('版本：{0}', [
                                    p?.displayVersion ?? item['version']!,
                                  ]),
                                if ((p?.author ?? item['author'] ?? '')
                                    .isNotEmpty)
                                  tr('作者：{0}', [p?.author ?? item['author']!]),
                                legacy
                                    ? tr('已停用 · 待升级')
                                    : enabled
                                    ? tr('已启用')
                                    : tr('已停用'),
                                (item['srcUrl'] ?? '').isEmpty
                                    ? tr('本地导入')
                                    : item['srcUrl']!,
                                if (p != null &&
                                    pluginSourceDisplayCodes(p).isNotEmpty)
                                  tr('支持来源：{0}', [
                                    pluginSourceDisplayCodes(p).join(' · '),
                                  ]),
                                if (p?.description.isNotEmpty ?? false)
                                  p!.description,
                                if (legacy)
                                  tr(
                                    isResolver
                                        ? '旧版LX解析已停用。可尝试自动升级；升级完成后替换旧版本，失败时保留旧版本以便重试。'
                                        : '添加对应的新版插件后，可在旧插件卡片迁移收藏、歌单和其他关联记录。',
                                  ),
                              ].join('\n\n'),
                            ),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context),
                              child: Text(tr("关闭")),
                            ),
                          ],
                        ),
                      );
                  }
                },
                items: [
                  if (p != null && p.userVariables.isNotEmpty)
                    BakaMenuItem(
                      'config',
                      tr("插件配置"),
                      icon: Icons.tune_rounded,
                    ),
                  if (p?.supportsResolverBinding ?? false)
                    BakaMenuItem(
                      'resolver',
                      tr('选择解析方式'),
                      icon: Icons.graphic_eq_rounded,
                    ),
                  if (!legacy && (item['srcUrl']?.isNotEmpty ?? false))
                    BakaMenuItem(
                      'update',
                      tr("检查更新"),
                      icon: Icons.update_rounded,
                    ),
                  BakaMenuItem('info', tr("插件信息"), icon: Icons.info_outline),
                  if (p != null)
                    BakaMenuItem(
                      'logs',
                      tr("运行日志"),
                      icon: Icons.receipt_long_outlined,
                    ),
                  if (!legacy && p?.kind == 'provider')
                    BakaMenuItem(
                      'migrate',
                      tr('迁移数据'),
                      icon: Icons.swap_horiz_rounded,
                    ),
                  BakaMenuItem(
                    'remove',
                    tr("删除插件"),
                    icon: Icons.delete_outline,
                    destructive: true,
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final colors = Theme.of(context).colorScheme;
    final compact = AdaptiveLayout.of(context).compactHeight;
    return ThemeWallpaper(
      settings: widget.wallpaperSettings,
      child: Builder(
        builder: (context) => MiuixScaffold(
          containerColor: Colors.transparent,
          content: (_) => Stack(
            fit: StackFit.expand,
            children: [
              ValueListenableBuilder<int>(
                valueListenable: _bridge.catalogRevision,
                builder: (context, _, child) {
                  final installed = [
                    ..._bridge.installedPlugins,
                    ..._bridge.legacyPlugins,
                  ];
                  final visible = installed
                      .where((p) => (p['kind'] ?? 'provider') == _sectionKind)
                      .toList();
                  final selectable = visible
                      .where((p) => p['requiresUpgrade'] != 'true')
                      .toList();
                  return Scaffold(
                    backgroundColor: Colors.transparent,
                    appBar: AppBar(
                      // Match other wallpaper secondary headers: no Material
                      // fill/tint may be composited over the shared backdrop.
                      forceMaterialTransparency:
                          WallpaperScope.activeOf(context) &&
                          !MediaQuery.highContrastOf(context),
                      surfaceTintColor: Colors.transparent,
                      backgroundColor: WallpaperScope.surface(
                        context,
                        colors.surface,
                        header: true,
                      ),
                      elevation: 0,
                      scrolledUnderElevation: 0,
                      flexibleSpace: const WallpaperHeaderBlur(
                        child: SizedBox.expand(),
                      ),
                      title: Text(
                        _selecting
                            ? tr('已选择 {0} 个插件', [_selectedPlugins.length])
                            : tr('插件管理'),
                        style: _selecting
                            ? const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                              )
                            : null,
                      ),
                      leading: _selecting
                          ? IconButton(
                              tooltip: tr('完成选择'),
                              icon: const Icon(Icons.close_rounded),
                              onPressed: _busy
                                  ? null
                                  : () => setState(() {
                                      _selecting = false;
                                      _selected.clear();
                                    }),
                            )
                          : null,
                      actions: [
                        if (_selecting) ...[
                          _selectAll(selectable),
                          IconButton(
                            key: const ValueKey('plugin-batch-clear'),
                            tooltip: tr('清空选择'),
                            onPressed: _busy || _selected.isEmpty
                                ? null
                                : () => setState(_selected.clear),
                            icon: const Icon(Icons.deselect_rounded),
                          ),
                        ],
                        if (!_selecting) ...[
                          IconButton(
                            tooltip: tr('插件联网设置'),
                            onPressed: _busy
                                ? null
                                : () =>
                                      setState(() => _showPluginNetwork = true),
                            icon: const Icon(Icons.settings_ethernet_rounded),
                          ),
                          IconButton(
                            tooltip: tr('批量管理'),
                            onPressed: _busy || _reordering
                                ? null
                                : () => setState(() {
                                    _selecting = true;
                                    _selected.clear();
                                  }),
                            icon: const Icon(Icons.checklist_rounded),
                          ),
                          IconButton(
                            tooltip: tr('添加插件'),
                            onPressed: _busy ? null : _showImport,
                            icon: const Icon(Icons.add_rounded),
                          ),
                        ],
                        const SizedBox(width: 8),
                      ],
                    ),
                    bottomNavigationBar: _selecting
                        ? Material(
                            key: const ValueKey('plugin-batch-toolbar'),
                            color: WallpaperScope.surface(
                              context,
                              colors.surfaceContainerLow,
                            ),
                            child: SafeArea(
                              top: false,
                              child: Center(
                                heightFactor: 1,
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 960,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      0,
                                      16,
                                      12,
                                    ),
                                    child: _batchControls(),
                                  ),
                                ),
                              ),
                            ),
                          )
                        : null,
                    body: SafeArea(
                      top: false,
                      bottom: false,
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 960),
                          child: ColoredBox(
                            color: WallpaperScope.surface(
                              context,
                              colors.surface,
                            ),
                            child: CustomScrollView(
                              key: const ValueKey('plugin-list'),
                              slivers: [
                                SliverToBoxAdapter(
                                  child: Padding(
                                    padding: EdgeInsets.fromLTRB(
                                      24,
                                      compact ? 4 : 24,
                                      24,
                                      16,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        if (!compact && !_selecting) ...[
                                          Text(
                                            (_sectionKind == 'resolver'
                                                ? tr('让每一份热爱，都有回响')
                                                : tr('循声而来，遇见所爱')),
                                            style: const TextStyle(
                                              fontSize: 30,
                                              height: 1.2,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: -1,
                                            ),
                                          ),
                                          const SizedBox(height: 12),
                                          Text(
                                            (_sectionKind == 'resolver'
                                                ? tr('为已有的音乐来源添加播放解析')
                                                : tr('添加音乐来源，选择喜欢的播放解析。')),
                                            style: TextStyle(
                                              fontSize: 14,
                                              height: 1.5,
                                              color: colors.onSurfaceVariant,
                                            ),
                                          ),
                                          const SizedBox(height: 28),
                                        ],
                                        SizedBox(
                                          width: double.infinity,
                                          child: SegmentedButton<String>(
                                            showSelectedIcon: false,
                                            segments: [
                                              ButtonSegment(
                                                value: 'provider',
                                                icon: const Icon(
                                                  Icons.extension_rounded,
                                                  key: ValueKey(
                                                    'plugin-tab-provider-icon',
                                                  ),
                                                ),
                                                label: Text(
                                                  tr('音乐插件 {0}', [
                                                    installed
                                                        .where(
                                                          (p) =>
                                                              p['kind'] !=
                                                              'resolver',
                                                        )
                                                        .length,
                                                  ]),
                                                ),
                                              ),
                                              ButtonSegment(
                                                value: 'resolver',
                                                icon: const Icon(
                                                  Icons.graphic_eq_rounded,
                                                  key: ValueKey(
                                                    'plugin-tab-resolver-icon',
                                                  ),
                                                ),
                                                label: Text(
                                                  tr('解析插件 {0}', [
                                                    installed
                                                        .where(
                                                          (p) =>
                                                              p['kind'] ==
                                                              'resolver',
                                                        )
                                                        .length,
                                                  ]),
                                                ),
                                              ),
                                            ],
                                            selected: {_sectionKind},
                                            onSelectionChanged: (v) => setState(
                                              () => _sectionKind = v.first,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 14),
                                        Text(
                                          _sectionKind == 'resolver'
                                              ? tr('为已有音乐来源提供播放解析，可在音乐插件中选择。')
                                              : tr('搜索歌曲、浏览歌单，从这里开始。'),
                                          style: TextStyle(
                                            fontSize: 13,
                                            height: 1.5,
                                            color: colors.onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (_busy)
                                  const SliverToBoxAdapter(
                                    child: LinearProgressIndicator(
                                      minHeight: 2,
                                    ),
                                  ),
                                for (final message in [
                                  ?_batchMessage,
                                  if (_message != null && _message != '操作完成')
                                    _message!,
                                  ?_bridge.startupPluginError,
                                ])
                                  SliverToBoxAdapter(
                                    child: Padding(
                                      padding: const EdgeInsets.all(24),
                                      child: SelectableText(message),
                                    ),
                                  ),
                                if (visible.isEmpty)
                                  SliverToBoxAdapter(
                                    child: Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        24,
                                        40,
                                        24,
                                        48,
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Icon(
                                            _sectionKind == 'resolver'
                                                ? Icons.graphic_eq_rounded
                                                : Icons.library_music_outlined,
                                            size: 40,
                                            color: colors.primary,
                                          ),
                                          const SizedBox(height: 20),
                                          Text(
                                            _sectionKind == 'resolver'
                                                ? tr('还没有解析插件')
                                                : tr('还没有音乐插件'),
                                            style: const TextStyle(
                                              fontSize: 20,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          const SizedBox(height: 8),
                                          Text(
                                            _sectionKind == 'resolver'
                                                ? tr('为已有的音乐来源添加播放解析')
                                                : tr('添加插件后，即可搜索音乐和浏览歌单'),
                                            style: TextStyle(
                                              height: 1.5,
                                              color: colors.onSurfaceVariant,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                SliverReorderableList(
                                  itemCount: visible.length,
                                  proxyDecorator: (child, index, animation) =>
                                      Material(
                                        color: WallpaperScope.surface(
                                          context,
                                          colors.surfaceContainerLow,
                                        ),
                                        borderRadius: BorderRadius.circular(12),
                                        child: child,
                                      ),
                                  onReorderItem: (oldIndex, newIndex) =>
                                      newIndex >= selectable.length
                                      ? Future<void>.value()
                                      : _reorder(
                                          selectable,
                                          oldIndex,
                                          newIndex,
                                        ),
                                  itemBuilder: (context, i) => KeyedSubtree(
                                    key: visible[i]['requiresUpgrade'] == 'true'
                                        ? ValueKey(('legacy', visible[i]['id']))
                                        : ValueKey(visible[i]['id']),
                                    child: _pluginCard(visible[i], i),
                                  ),
                                ),
                                SliverToBoxAdapter(
                                  child: SizedBox(
                                    height:
                                        MediaQuery.paddingOf(context).bottom +
                                        24,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
              Positioned.fill(
                child: PluginNetworkDialog(
                  show: _showPluginNetwork,
                  onDismiss: () => setState(() => _showPluginNetwork = false),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
