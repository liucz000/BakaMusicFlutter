import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../download/embedded_lyric_options.dart';
import '../../l10n/app_locale.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../ui/wallpaper/theme_wallpaper.dart';
import '../../widgets/baka_card.dart';

String embeddedLyricSummary(EmbeddedLyricOptions options) {
  final timing = <String>[
    if (options.order.contains(EmbeddedLyricPart.original) &&
        options.wordByWord)
      tr('原文逐字'),
    if (options.order.contains(EmbeddedLyricPart.romanization) &&
        options.romanizationWordByWord)
      tr('音译逐字'),
  ];
  return [
    options.order.map((part) => part.label).join(' → '),
    timing.isEmpty ? tr('按句') : timing.join(' · '),
  ].join('\n');
}

class EmbeddedLyricSettingsPage extends StatefulWidget {
  const EmbeddedLyricSettingsPage({
    super.key,
    required this.initialOptions,
    required this.onSave,
  });

  final EmbeddedLyricOptions initialOptions;
  final Future<void> Function(EmbeddedLyricOptions) onSave;

  @override
  State<EmbeddedLyricSettingsPage> createState() =>
      _EmbeddedLyricSettingsPageState();
}

class _EmbeddedLyricSettingsPageState extends State<EmbeddedLyricSettingsPage> {
  late final List<EmbeddedLyricPart> _parts;
  late final Set<EmbeddedLyricPart> _selected;
  late bool _wordByWord;
  late bool _romanizationWordByWord;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final options = widget.initialOptions;
    _selected = options.order.toSet();
    _parts = [
      ...options.order,
      ...EmbeddedLyricPart.values.where((part) => !_selected.contains(part)),
    ];
    _wordByWord = options.wordByWord;
    _romanizationWordByWord = options.romanizationWordByWord;
  }

  void _move(int from, int to) {
    if (_busy) return;
    setState(() => _parts.insert(to, _parts.removeAt(from)));
  }

  Future<void> _save() async {
    if (_busy) return;
    if (_selected.isEmpty) {
      setState(() => _error = '至少选择一种歌词内容');
      return;
    }
    final route = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    final options = EmbeddedLyricOptions(
      order: _parts.where(_selected.contains).toList(growable: false),
      wordByWord: _wordByWord,
      romanizationWordByWord: _romanizationWordByWord,
    );
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSave(options);
      if (mounted && route?.isCurrent == true) navigator.pop();
    } catch (_) {
      if (mounted) setState(() => _error = '歌词设置保存失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _card(String title, String summary, List<Widget> children) => BakaCard(
    insideMargin: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Text(
          summary,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        ...children,
      ],
    ),
  );

  Widget _partRow(int index) {
    final part = _parts[index];
    final selected = _selected.contains(part);
    return Semantics(
      key: ValueKey('embedded-part-${part.name}'),
      customSemanticsActions: {
        if (!_busy && index > 0)
          CustomSemanticsAction(label: tr('上移{0}', [part.label])): () =>
              _move(index, index - 1),
        if (!_busy && index < _parts.length - 1)
          CustomSemanticsAction(label: tr('下移{0}', [part.label])): () =>
              _move(index, index + 1),
      },
      child: MiuixCheckboxPreference(
        title: part.label,
        value: selected,
        enabled: !_busy,
        insideMargin: const EdgeInsets.symmetric(vertical: 12),
        onChanged: (value) => setState(() {
          value ? _selected.add(part) : _selected.remove(part);
          _error = null;
        }),
        endActions: [
          ReorderableDragStartListener(
            key: ValueKey('embedded-drag-${part.name}'),
            index: index,
            enabled: !_busy,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Icon(
                Icons.drag_handle_rounded,
                semanticLabel: tr('拖动调整顺序'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _preview(EmbeddedLyricPart part) {
    final timed = switch (part) {
      EmbeddedLyricPart.original => _wordByWord,
      EmbeddedLyricPart.romanization => _romanizationWordByWord,
      EmbeddedLyricPart.translation => false,
    };
    final text = switch (part) {
      EmbeddedLyricPart.original => '星光落在你身旁',
      EmbeddedLyricPart.translation => 'Starlight falls beside you',
      EmbeddedLyricPart.romanization => 'xīng guāng luò zài nǐ shēn páng',
    };
    return Padding(
      key: ValueKey('embedded-preview-${part.name}'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: timed
                  ? text.substring(
                      0,
                      text.contains(' ') ? text.indexOf(' ') : 2,
                    )
                  : text,
              style: timed
                  ? TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.bold,
                    )
                  : null,
            ),
            if (timed)
              TextSpan(
                text: text.substring(
                  text.contains(' ') ? text.indexOf(' ') : 2,
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return ThemeWallpaper(
      child: Builder(
        builder: (context) => MiuixScaffold(
          containerColor: Colors.transparent,
          topBar: WallpaperSmallTopAppBar(
            title: tr('嵌入歌词设置'),
            titlePadding: 72,
            navigationIcon: IconButton(
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          ),
          content: (padding) => AdaptivePageBody(
            padding: padding,
            maxWidth: 720,
            builder: (context, insets) => SingleChildScrollView(
              padding:
                  insets +
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _card(tr('歌词内容与顺序'), tr('勾选要写入的内容，拖动调整每句内的排列顺序。'), [
                    ReorderableListView(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      buildDefaultDragHandles: false,
                      proxyDecorator: (child, index, animation) => Material(
                        key: const ValueKey('embedded-lyric-drag-proxy'),
                        color: WallpaperScope.surface(
                          context,
                          Theme.of(context).colorScheme.surfaceContainerLow,
                        ),
                        borderRadius: BorderRadius.circular(12),
                        child: child,
                      ),
                      onReorderItem: _move,
                      children: [
                        for (var i = 0; i < _parts.length; i++) _partRow(i),
                      ],
                    ),
                  ]),
                  const SizedBox(height: 12),
                  _card(tr('逐字时间'), tr('逐字高亮效果取决于播放应用。'), [
                    MiuixSwitchPreference(
                      key: const ValueKey('embedded-original-timing'),
                      title: tr('保留逐字时间'),
                      summary: tr('有逐字时间时保留，缺失时按逐行写入。'),
                      value: _wordByWord,
                      enabled:
                          !_busy &&
                          _selected.contains(EmbeddedLyricPart.original),
                      onChanged: (value) => setState(() => _wordByWord = value),
                    ),
                    MiuixSwitchPreference(
                      key: const ValueKey('embedded-romanization-timing'),
                      title: tr('保留音译逐字时间'),
                      summary: tr('有音译逐字时间时保留，缺失时按逐行写入。'),
                      value: _romanizationWordByWord,
                      enabled:
                          !_busy &&
                          _selected.contains(EmbeddedLyricPart.romanization),
                      onChanged: (value) =>
                          setState(() => _romanizationWordByWord = value),
                    ),
                  ]),
                  const SizedBox(height: 12),
                  _card(tr('效果预览'), tr('示例内容，实际以歌曲提供的歌词为准。'), [
                    for (final part in _parts.where(_selected.contains))
                      _preview(part),
                  ]),
                  const SizedBox(height: 16),
                  Text(tr('仅用于之后新建的下载任务，不修改已下载文件。')),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        tr(_error!),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  const SizedBox(height: 16),
                  MiuixButton(
                    key: const ValueKey('embedded-save'),
                    onPressed: _busy ? null : _save,
                    child: Text(tr(_busy ? '保存中…' : '保存')),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
