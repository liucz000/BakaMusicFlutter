import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../download/embedded_lyric_options.dart';
import '../../l10n/app_locale.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../ui/wallpaper/theme_wallpaper.dart';
import '../../widgets/baka_card.dart';

String _formatSummary(EmbeddedLyricFormat format) => switch (format) {
  EmbeddedLyricFormat.elrc => 'ELRC',
  EmbeddedLyricFormat.complexTtml => tr('普通歌词 ELRC · 复杂歌词 TTML'),
  EmbeddedLyricFormat.ttml => tr('全部使用 TTML'),
};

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
    _formatSummary(options.format),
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
  late EmbeddedLyricFormat _format;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final options = widget.initialOptions;
    _format = options.format;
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
      format: _format,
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

  Widget _formatRow(EmbeddedLyricFormat format, String title, String summary) =>
      MiuixRadioButtonPreference(
        key: ValueKey('embedded-format-${format.name}'),
        title: tr(title),
        summary: tr(summary),
        selected: _format == format,
        enabled: !_busy,
        insideMargin: const EdgeInsets.symmetric(vertical: 12),
        onClick: _busy ? null : () => setState(() => _format = format),
      );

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
            title: tr('内嵌歌词'),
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
                  _card(tr('写入格式'), tr('选择优先兼容其他播放器，还是保留复杂歌词的声部信息。'), [
                    _formatRow(
                      EmbeddedLyricFormat.elrc,
                      'ELRC（默认）',
                      '写入所选内容和可用的逐字时间，优先兼容其他播放器。对唱分组、伴唱关系等信息会简化。',
                    ),
                    _formatRow(
                      EmbeddedLyricFormat.complexTtml,
                      '复杂歌词使用 TTML',
                      '普通歌词写入 ELRC；需要保留对唱、伴唱或并行声部等信息时写入 TTML。部分播放器可能无法显示 TTML 歌词。',
                    ),
                    _formatRow(
                      EmbeddedLyricFormat.ttml,
                      '全部使用 TTML',
                      '所有歌曲均写入 TTML，保留所选内容的复杂结构与时间信息。需要播放器支持 TTML 内嵌歌词。',
                    ),
                    Text(tr('保留的信息受内容选择与逐字开关约束；ELRC 逐字显示也取决于播放器支持。')),
                  ]),
                  const SizedBox(height: 12),
                  _card(tr('歌词内容与顺序'), tr('勾选要写入的内容，拖动调整排列顺序。没有提供的内容会跳过。'), [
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
                    Text(tr('ELRC 按此顺序写入；TTML 的显示顺序由播放器决定。')),
                  ]),
                  const SizedBox(height: 12),
                  _card(tr('逐字时间'), tr('有逐字时间时保留；没有时按行写入。逐字显示效果取决于播放器支持。'), [
                    MiuixSwitchPreference(
                      key: const ValueKey('embedded-original-timing'),
                      title: tr('原文逐字时间'),
                      summary: tr('有逐字时间时保留，缺失时按逐行写入。'),
                      value: _wordByWord,
                      enabled:
                          !_busy &&
                          _selected.contains(EmbeddedLyricPart.original),
                      onChanged: (value) => setState(() => _wordByWord = value),
                    ),
                    MiuixSwitchPreference(
                      key: const ValueKey('embedded-romanization-timing'),
                      title: tr('音译逐字时间'),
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
                  _card(tr('内容示意'), tr('仅示意所选内容与顺序，实际显示方式由播放器决定。'), [
                    Text(
                      _formatSummary(_format),
                      key: const ValueKey('embedded-format-summary'),
                    ),
                    const SizedBox(height: 8),
                    for (final part in _parts.where(_selected.contains))
                      _preview(part),
                  ]),
                  const SizedBox(height: 16),
                  _card(tr('生效范围'), tr('用于之后新建的下载任务和本地歌曲的歌词写入，不修改已有文件。'), [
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
                  ]),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
