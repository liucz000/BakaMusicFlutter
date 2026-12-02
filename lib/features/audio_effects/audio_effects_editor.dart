part of 'audio_effects_sheet.dart';

extension _AudioEffectsEditor on _AudioEffectsSheetState {
  Widget _slider(
    String title,
    String key,
    double min,
    double max, {
    double fallback = 0,
  }) => _EffectSlider(
    label: tr(title),
    value: (_prefs[key] as num?)?.toDouble() ?? fallback,
    min: min,
    max: max,
    enabled: _enabled,
    suffix: key == 'preampDb' || key == 'postampDb' ? ' dB' : '',
    onCommit: (v) => _change(key, v),
  );
  List<Widget> _editor() => [
    _card([
      _effectRow(
        title: '均衡器预设',
        summary: '${_prefs['presetName'] ?? tr('自定义')}',
        icon: Icons.tune_rounded,
        value: _prefs['equalizerEnabled'] == true,
        onChanged: (v) => _change('equalizerEnabled', v),
        onOpen: _showPresets,
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 22),
        child: Semantics(
          label: tr('频率响应'),
          child: SizedBox(
            height: 170,
            child: CustomPaint(
              painter: _ResponsePainter(
                _points,
                Theme.of(context).colorScheme.primary,
                Theme.of(context).dividerColor.withValues(alpha: .3),
              ),
            ),
          ),
        ),
      ),
    ]),
    _card([
      _slider('前级增益', 'preampDb', -24, 24),
      _slider('后级增益', 'postampDb', -24, 24),
    ]),
    for (final (index, band) in _bands.indexed)
      _card([
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${index + 1}',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: Theme.of(context).colorScheme.onPrimaryContainer,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  tr('频段 {0}', [index + 1]),
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                  ),
                ),
              ),
              MiuixSwitch(
                value: band['enabled'] != false,
                enabled: _enabled,
                onChanged: (v) => _band(index, 'enabled', v),
              ),
              IconButton(
                tooltip: tr('删除频段'),
                icon: const Icon(Icons.remove_circle_outline_rounded, size: 21),
                onPressed: _enabled && _bands.length > 1
                    ? () {
                        final bands = _bands..removeAt(index);
                        _change('bands', bands);
                      }
                    : null,
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              for (final e in const {
                'peaking': '峰值',
                'lowShelf': '低架',
                'highShelf': '高架',
                'lowPass': '低通',
                'highPass': '高通',
              }.entries)
                ChoiceChip(
                  label: Text(tr(e.value)),
                  selected: band['type'] == e.key,
                  onSelected: _enabled
                      ? (_) => _band(index, 'type', e.key)
                      : null,
                ),
            ],
          ),
        ),
        _EffectSlider(
          label: tr('频率'),
          value: (band['frequencyHz'] as num).toDouble(),
          min: 20,
          max: 20000,
          logarithmic: true,
          suffix: ' Hz',
          enabled: _enabled,
          onCommit: (v) => _band(index, 'frequencyHz', v),
        ),
        _EffectSlider(
          label: tr('增益'),
          value: (band['gainDb'] as num).toDouble(),
          min: -24,
          max: 24,
          suffix: ' dB',
          enabled: _enabled,
          onCommit: (v) => _band(index, 'gainDb', v),
        ),
        _EffectSlider(
          label: 'Q',
          value: (band['q'] as num).toDouble(),
          min: .1,
          max: 20,
          enabled: _enabled,
          onCommit: (v) => _band(index, 'q', v),
        ),
      ]),
    _card([
      ListTile(
        leading: const Icon(Icons.add_rounded),
        title: Text(tr('添加频段')),
        onTap: _enabled && _bands.length < 16
            ? () => _change('bands', [
                ..._bands,
                {
                  'type': 'peaking',
                  'frequencyHz': 1000,
                  'gainDb': 0,
                  'q': 1,
                  'enabled': true,
                },
              ])
            : null,
      ),
      ListTile(
        leading: const Icon(Icons.restart_alt_rounded),
        title: Text(tr('重置均衡器')),
        onTap: _enabled
            ? () => _run(() => widget.settings.selectPreset('builtin.original'))
            : null,
      ),
    ]),
  ];
  bool _matches(Map<String, dynamic> preset) {
    if (preset['name'] != _prefs['presetName'] ||
        preset['preampDb'] != _prefs['preampDb'] ||
        preset['postampDb'] != _prefs['postampDb']) {
      return false;
    }
    final bands = preset['bands'] as List? ?? [];
    if (bands.length != _bands.length) return false;
    for (var i = 0; i < bands.length; i++) {
      for (final key in ['type', 'frequencyHz', 'gainDb', 'q', 'enabled']) {
        if ((bands[i] as Map)[key] != _bands[i][key]) return false;
      }
    }
    return true;
  }

  List<Widget> _picker() => [
    TextField(
      decoration: InputDecoration(
        hintText: tr('搜索预设'),
        prefixIcon: const Icon(Icons.search_rounded),
        filled: true,
        fillColor: Theme.of(context).colorScheme.surfaceContainer,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
      ),
      onChanged: (v) => _rebuild(() => _query = v),
    ),
    const SizedBox(height: 12),
    SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final e in const {
            'all': '全部',
            'builtin': '内置',
            'autoeq': '耳机',
            'imported': '已导入',
          }.entries)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(tr(e.value)),
                selected: _category == e.key,
                onSelected: (_) => _rebuild(() => _category = e.key),
              ),
            ),
        ],
      ),
    ),
    const SizedBox(height: 14),
    for (final preset in _presets.where(
      (p) =>
          (_category == 'all' || p['category'] == _category) &&
          '${p['name']}'.toLowerCase().contains(_query.toLowerCase()),
    ))
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Material(
          color: Theme.of(context).colorScheme.surfaceContainer,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
              color: _matches(preset)
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).colorScheme.outlineVariant
                        .withValues(alpha: .2),
            ),
          ),
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 8,
            ),
            title: Text(
              '${preset['name']}',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(
                '${(preset['bands'] as List? ?? []).length} ${tr('频段')} · ${preset['preampDb'] ?? 0} dB',
              ),
            ),
            trailing: _matches(preset)
                ? Icon(
                    Icons.check_circle_rounded,
                    color: Theme.of(context).colorScheme.primary,
                  )
                : null,
            onTap: _enabled
                ? () => _run(() async {
                    await widget.settings.selectPreset('${preset['id']}');
                    if (mounted) _rebuild(() => _page = 'editor');
                  })
                : null,
          ),
        ),
      ),
    _card([
      ListTile(
        leading: const Icon(Icons.file_open_outlined),
        title: Text(tr('导入预设')),
        subtitle: const Text('AutoEQ.txt / JSON'),
        onTap: _enabled ? _import : null,
      ),
      for (final format in ['json', 'autoeq'])
        ListTile(
          leading: const Icon(Icons.save_alt_rounded),
          title: Text(tr(format == 'json' ? '导出 JSON' : '导出 AutoEQ.txt')),
          onTap: _enabled ? () => _export(format) : null,
        ),
    ]),
  ];
}
