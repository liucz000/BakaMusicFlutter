import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/model/models.dart';
import '../../rust/bridge.dart';
import '../../services/library_service.dart';
import '../../services/player_service.dart';
import '../../services/plugin_discovery.dart';
import '../collections/collection_page.dart';

class MusicInputPage extends StatefulWidget {
  const MusicInputPage({super.key, required this.importPlaylist});
  final bool importPlaylist;

  @override
  State<MusicInputPage> createState() => _MusicInputPageState();
}

class _MusicInputPageState extends State<MusicInputPage> {
  final _input = TextEditingController();
  String? _selected, _error;
  bool _busy = false, _ready = false, _saved = false;
  Map<String, dynamic>? _sheet;
  String get _preference => widget.importPlaylist
      ? 'musicInput.importPlugin'
      : 'musicInput.playPlugin';
  List<PluginCatalogItem> get _plugins => RustBridge.instance.pluginCatalog
      .where(
        (p) =>
            p.kind != 'lx' &&
            (widget.importPlaylist
                ? p.methods.contains('importMusicSheet')
                : p.methods.contains('getMediaSource') ||
                      p.methods.contains('getMusicInfo')),
      )
      .toList();

  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final remembered = prefs.getString(_preference);
    setState(() {
      _selected = _plugins.any((p) => p.id == remembered)
          ? remembered
          : _plugins.firstOrNull?.id;
      _ready = true;
    });
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_ready || _selected == null) return;
    final input = _input.text.trim();
    if (input.isEmpty) {
      setState(
        () => _error = widget.importPlaylist ? '请输入歌单链接或 ID' : '请输入歌曲 ID',
      );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_preference, _selected!);
      if (widget.importPlaylist) {
        final result = await RustBridge.instance.callEntry(
          _selected!,
          '__importMusicSheet',
          [input],
        );
        if (!mounted) return;
        setState(() {
          _sheet = (result as Map).cast<String, dynamic>();
          _saved = false;
        });
      } else {
        await PlayerService.instance.playById(_selected!, input);
        if (mounted) Navigator.of(context).pop();
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = '${widget.importPlaylist ? '导入失败' : '播放失败'}：$error',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_busy || _saved) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await LibraryService.instance.saveImportedPlaylist(_sheet!);
      if (mounted) setState(() => _saved = true);
    } catch (error) {
      if (mounted) setState(() => _error = '保存失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _open() {
    final sheet = _sheet!;
    final platform = sheet['platform'] as String;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CollectionPage(
          entity: MusicEntity(
            platform: platform,
            kind: SearchKind.sheet,
            raw: sheet,
          ),
          localLoader: () async => [
            for (final item in sheet['musicList'] as List)
              Track.fromJson(
                (item as Map).cast<String, dynamic>(),
                platform: platform,
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final plugins = _plugins;
    final selected = plugins.where((p) => p.id == _selected).firstOrNull;
    final hints =
        selected?.hints[widget.importPlaylist
            ? 'importMusicSheet'
            : 'getMusicInfo'] ??
        const <String>[];
    final sheet = _sheet;
    return MiuixScaffold(
      topBar: MiuixSmallTopAppBar(
        title: widget.importPlaylist ? '导入歌单' : '通过 ID 播放',
        navigationIcon: MiuixIconButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Icon(Icons.arrow_back),
        ),
      ),
      content: (padding) => Material(
        color: theme.colors.background,
        child: ListView(
          padding: padding.add(
            EdgeInsets.fromLTRB(
              16,
              20,
              16,
              MediaQuery.viewInsetsOf(context).bottom + 24,
            ),
          ),
          children: [
            if (!_ready)
              const Center(child: MiuixCircularProgressIndicator())
            else if (plugins.isEmpty)
              const Text('暂无支持此功能的已启用插件')
            else if (sheet == null) ...[
              BakaCard(
                child: MiuixOverlayDropdownPreference(
                  title: '来源插件',
                  items: [for (final plugin in plugins) plugin.platform],
                  selectedIndex: plugins
                      .indexWhere((p) => p.id == _selected)
                      .clamp(0, plugins.length - 1),
                  onSelectedIndexChange: (index) {
                    if (!_busy) {
                      setState(() {
                        _selected = plugins[index].id;
                        _error = null;
                      });
                    }
                  },
                ),
              ),
              const SizedBox(height: 20),
              MiuixTextField(
                controller: _input,
                enabled: !_busy,
                label: widget.importPlaylist ? '歌单链接或 ID' : '歌曲 ID',
                singleLine: true,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 20),
              MiuixButton(
                onPressed: _busy ? null : _submit,
                colors: MiuixButtonDefaults.buttonColorsPrimary(context),
                child: Text(
                  _busy
                      ? '正在处理…'
                      : widget.importPlaylist
                      ? '解析歌单'
                      : '播放',
                ),
              ),
              if (hints.isNotEmpty) ...[
                const SizedBox(height: 20),
                BakaCard(
                  insideMargin: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('插件说明', style: theme.textStyles.subtitle),
                      for (final hint in hints) ...[
                        const SizedBox(height: 8),
                        SelectableText(hint, style: theme.textStyles.body2),
                      ],
                    ],
                  ),
                ),
              ],
            ] else ...[
              if (sheet['artwork'] is String)
                Center(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.network(
                      sheet['artwork'] as String,
                      width: 160,
                      height: 160,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox(
                        width: 160,
                        height: 160,
                        child: Icon(Icons.queue_music, size: 64),
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 20),
              Text(sheet['title'] as String, style: theme.textStyles.title3),
              const SizedBox(height: 8),
              Text('${(sheet['musicList'] as List).length} 首歌曲'),
              if (sheet['artist'] != null) Text(sheet['artist'].toString()),
              if (sheet['description'] != null)
                Text(sheet['description'].toString()),
              const SizedBox(height: 20),
              MiuixButton(
                onPressed: _busy ? null : _open,
                child: const Text('打开歌单'),
              ),
              const SizedBox(height: 12),
              MiuixButton(
                onPressed: _busy || _saved ? null : _save,
                child: Text(_saved ? '已保存到音乐库' : '保存到音乐库'),
              ),
              MiuixTextButton(
                '继续导入',
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _sheet = null;
                        _input.clear();
                        _error = null;
                      }),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(_error!, style: TextStyle(color: theme.colors.error)),
            ],
          ],
        ),
      ),
    );
  }
}
