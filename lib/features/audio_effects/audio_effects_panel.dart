part of 'audio_effects_sheet.dart';

extension _AudioEffectsPanel on _AudioEffectsSheetState {
  Widget _card(List<Widget> children) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Material(
      color: Theme.of(context).colorScheme.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: Theme.of(context).colorScheme.outlineVariant
              .withValues(alpha: .18),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
  Widget _effectRow({
    required String title,
    required String summary,
    required IconData icon,
    required bool value,
    required ValueChanged<bool> onChanged,
    bool? enabled,
    VoidCallback? onOpen,
    Widget? leading,
    bool? expanded,
  }) => InkWell(
    onTap: (enabled ?? _enabled) ? onOpen ?? () => onChanged(!value) : null,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 90),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
        child: Row(
          children: [
            leading ??
                Icon(
                  icon,
                  size: 27,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr(title),
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    summary,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.35,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            MiuixSwitch(
              value: value,
              enabled: enabled ?? _enabled,
              onChanged: onChanged,
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 19,
              child: onOpen != null
                  ? AnimatedRotation(
                      duration: _motionDuration,
                      turns: expanded == true ? .25 : 0,
                      child: Icon(
                        Icons.chevron_right_rounded,
                        size: 19,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    )
                  : null,
            ),
          ],
        ),
      ),
    ),
  );
  Widget _switch(String title, String key) => _effectRow(
    title: title,
    summary: tr(switch (key) {
      'compressorEnabled' => '减小强弱变化',
      'loudnessEnabled' => '平衡不同歌曲的音量',
      'reverbEnabled' => '为声音增添自然余韵',
      _ => '细调音乐的每一处层次',
    }),
    icon: switch (key) {
      'equalizerEnabled' => Icons.tune_rounded,
      'reverbEnabled' => Icons.waves_rounded,
      'compressorEnabled' => Icons.compress_rounded,
      _ => Icons.volume_up_rounded,
    },
    value: _prefs[key] == true,
    onChanged: (v) => _change(key, v),
  );
  List<Widget> _main() => [
    StreamBuilder<double>(
      stream: widget.speedStream,
      initialData: widget.initialSpeed,
      builder: (context, snapshot) => SizedBox(
        height: 70,
        child: SingleChildScrollView(
          controller: _speedScroll,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            children: [
              for (final speed in [
                .25,
                .5,
                .75,
                .8,
                .9,
                .95,
                1.0,
                1.05,
                1.1,
                1.25,
                1.5,
                1.75,
                2.0,
                2.5,
                3.0,
              ])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _selection(
                    label: '$speed×',
                    selected: snapshot.data == speed,
                    onTap: _busy
                        ? null
                        : () => _run(() => widget.setSpeed(speed)),
                    width: 68,
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
    const SizedBox(height: 10),
    if (widget.effectsSupported) ...[
      if (!widget.settings.available.value)
        _card([ListTile(title: Text(tr('音效暂不可用，请稍后重试')))]),
      _card([
        _effectRow(
          title: '参数均衡器',
          summary:
              '${_prefs['presetName'] ?? tr('自定义')} · ${_bands.length} ${tr('频段')}',
          icon: Icons.tune_rounded,
          value: _prefs['equalizerEnabled'] == true,
          onChanged: (v) => _change('equalizerEnabled', v),
          onOpen: () => _openPage('editor'),
        ),
      ]),
      _headphones(),
      _card([
        _effectRow(
          title: '音乐厅空间',
          summary: tr('营造宽广的空间感'),
          icon: Icons.surround_sound_rounded,
          value: _prefs['hallEnabled'] == true,
          onChanged: (v) => _change('hallEnabled', v),
          onOpen: () => _rebuild(() => _hallExpanded = !_hallExpanded),
          expanded: _hallExpanded,
        ),
        ClipRect(
          key: const ValueKey('hall-disclosure'),
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: _hallExpanded ? 1 : 0),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : Duration(milliseconds: _hallExpanded ? 280 : 210),
            curve: Curves.easeOutCubic,
            builder: (context, value, child) => Align(
              alignment: Alignment.topCenter,
              heightFactor: value,
              child: Opacity(opacity: value, child: child),
            ),
            child: ExcludeSemantics(
              excluding: !_hallExpanded,
              child: IgnorePointer(
                ignoring: !_hallExpanded,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Divider(height: 1, indent: 20, endIndent: 20),
                    _slider('空间大小', 'roomSize', .1, .95, fallback: .9),
                    _slider('混合比例', 'wetMix', 0, 1, fallback: .75),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: _enabled
                            ? () => _run(
                                () => widget.settings.update({
                                  'roomSize': .9,
                                  'wetMix': .75,
                                }),
                              )
                            : null,
                        child: Text(tr('恢复默认')),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ]),
      _card([_switch('立体声混响', 'reverbEnabled')]),
      _card([_switch('压缩器', 'compressorEnabled')]),
      _card([
        _switch('响度平衡', 'loudnessEnabled'),
        if (_prefs['loudnessEnabled'] == true)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Row(
              children: [
                for (final target in [-14, -16, -18])
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: _selection(
                        label: '$target LUFS',
                        selected: _prefs['targetLufs'] == target,
                        onTap: _enabled
                            ? () => _change('targetLufs', target)
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ]),
      _card([
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 6,
          ),
          minLeadingWidth: 27,
          horizontalTitleGap: 16,
          leading: const Icon(Icons.equalizer_rounded, size: 27),
          title: Text(tr('系统均衡器')),
          trailing: const Icon(Icons.chevron_right_rounded, size: 19),
          onTap: _busy
              ? null
              : () => _run(() async {
                  final opened = await AudioEffectsSettings.openSystemEqualizer(
                    PlayerService.instance.handler.player.androidAudioSessionId,
                  );
                  if (!opened && mounted) {
                    _rebuild(() => _notice = tr('未找到可用的系统均衡器'));
                  }
                }),
        ),
      ]),
    ],
  ];
  Widget _selection({
    required String label,
    required bool selected,
    VoidCallback? onTap,
    double? width,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: selected ? colors.primary : colors.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: selected
              ? colors.primary
              : colors.outlineVariant.withValues(alpha: .4),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          width: width,
          constraints: const BoxConstraints(minHeight: 46),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? colors.onPrimary : colors.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }

  Widget _headphones() => ValueListenableBuilder(
    valueListenable: HpxSettings.instance.available,
    builder: (context, available, _) => ValueListenableBuilder(
      valueListenable: HpxSettings.instance.preferences,
      builder: (context, prefs, _) => _card([
        _effectRow(
          title: '耳机空间音效',
          summary: tr('让音乐在耳边舒展'),
          icon: Icons.headphones_rounded,
          enabled: available && !_busy,
          value: prefs['enabled'] == true,
          onChanged: (v) =>
              _run(() => HpxSettings.instance.change('enabled', v)),
        ),
        if (prefs['enabled'] == true) ...[
          const Divider(height: 1, indent: 20, endIndent: 20),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final e in const {
                  'default': '自然空间',
                  'front': '前方舞台',
                  'wide': '宽阔空间',
                  'upmix': '环绕扩展',
                }.entries)
                  ChoiceChip(
                    label: Text(tr(e.value)),
                    selected: prefs['mode'] == e.key,
                    onSelected: available && !_busy
                        ? (_) => _run(
                            () => HpxSettings.instance.change('mode', e.key),
                          )
                        : null,
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final e in const {
                  'earbuds': '入耳式',
                  'onEar': '贴耳式',
                  'overEar': '包耳式',
                }.entries)
                  ChoiceChip(
                    label: Text(tr(e.value)),
                    selected: prefs['headphones'] == e.key,
                    onSelected: available && !_busy
                        ? (_) => _run(
                            () => HpxSettings.instance.change(
                              'headphones',
                              e.key,
                            ),
                          )
                        : null,
                  ),
              ],
            ),
          ),
        ],
      ]),
    ),
  );
}
