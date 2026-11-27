import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../ui/adaptive/adaptive_layout.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../rust/bridge.dart';
import '../../services/library_service.dart';
import '../../services/player_service.dart';
import '../../services/plugin_discovery.dart';
import '../../services/provider_selection_preferences.dart';
import '../collections/collection_page.dart';
import 'import_playlist_preview.dart';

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
      ? importProviderPreferenceKey
      : playProviderPreferenceKey;
  List<PluginCatalogItem> get _plugins => RustBridge.instance.pluginCatalog
      .where(
        (p) =>
            p.kind == 'provider' &&
            (widget.importPlaylist
                ? p.capabilities.contains('links.resolve')
                : p.capabilities.contains('media.resolve') ||
                      p.capabilities.contains('entities.get')),
      )
      .toList();

  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() async {
    final prefs = await SharedPreferences.getInstance();
    final remembered = await readProviderPreference(
      prefs,
      _preference,
      widget.importPlaylist
          ? 'musicInput.importPlugin'
          : 'musicInput.playPlugin',
    );
    if (!mounted) return;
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
        () =>
            _error = widget.importPlaylist ? tr("请输入歌单链接或 ID") : tr("请输入歌曲 ID"),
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
      if (mounted) setState(() => _error = tr("保存失败：{0}", [error]));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _open() {
    final sheet = _sheet!;
    final platform = sheet['ownerId'] as String;
    Navigator.of(context).push(
      AdaptivePageRoute<void>(
        builder: (_) => CollectionPage(
          entity: MusicEntity.local(
            ownerId: platform,
            kind: SearchKind.sheet,
            raw: sheet,
          ),
          allowSave: true,
          localLoader: () => decodeImportedPlaylistTracks(sheet),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);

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
        title: widget.importPlaylist ? tr("导入歌单") : tr("通过 ID 播放"),
        navigationIcon: MiuixIconButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Icon(Icons.arrow_back),
        ),
      ),
      content: (padding) => AdaptivePageBody(
        padding: padding,
        maxWidth: 720,
        builder: (context, padding) => Material(
          color: theme.colors.background,
          child: ListView(
            key: const PageStorageKey('music-input-scroll'),
            padding: padding + const EdgeInsets.only(top: 20, bottom: 24),
            children: [
              if (!_ready)
                const Center(child: MiuixCircularProgressIndicator())
              else if (plugins.isEmpty)
                Text(tr("暂无支持此功能的已启用插件"))
              else if (sheet == null) ...[
                BakaCard(
                  child: MiuixWindowDropdownPreference(
                    maxHeight: (AdaptiveLayout.of(context).visibleHeight - 16)
                        .clamp(0, 600),
                    title: tr("来源插件"),
                    items: [for (final plugin in plugins) plugin.displayName],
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
                BakaCard(
                  insideMargin: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      MiuixTextField(
                        controller: _input,
                        enabled: !_busy,
                        label: widget.importPlaylist
                            ? tr("歌单链接或 ID")
                            : tr("歌曲 ID"),
                        singleLine: true,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _submit(),
                      ),
                      const SizedBox(height: 20),
                      MiuixButton(
                        onPressed: _busy ? null : _submit,
                        colors: MiuixButtonDefaults.buttonColorsPrimary(
                          context,
                        ),
                        child: Text(
                          _busy
                              ? tr("正在处理…")
                              : widget.importPlaylist
                              ? tr("解析歌单")
                              : tr("播放"),
                        ),
                      ),
                    ],
                  ),
                ),
                if (hints.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  BakaCard(
                    insideMargin: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr("插件说明"), style: theme.textStyles.subtitle),
                        for (final hint in hints) ...[
                          const SizedBox(height: 8),
                          SelectableText(hint, style: theme.textStyles.body2),
                        ],
                      ],
                    ),
                  ),
                ],
              ] else
                ImportPlaylistPreview(
                  sheet: sheet,
                  busy: _busy,
                  saved: _saved,
                  onSave: _save,
                  onOpen: _open,
                  onContinue: () => setState(() {
                    _sheet = null;
                    _input.clear();
                    _error = null;
                    _saved = false;
                  }),
                ),
              if (_error != null) ...[
                const SizedBox(height: 16),
                Text(_error!, style: TextStyle(color: theme.colors.error)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
