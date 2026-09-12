import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import 'desktop_lyric_settings.dart';

export 'desktop_lyric_settings.dart' show desktopLyricColorPresets;

class DesktopLyricColors extends StatelessWidget {
  const DesktopLyricColors({
    super.key,
    required this.settings,
    required this.onChanged,
    this.editable = false,
  });
  final bool editable;
  final DesktopLyricSettings settings;
  final ValueChanged<Map<String, dynamic>> onChanged;

  Future<void> _edit(
    BuildContext context,
    int index,
    DesktopLyricPreset preset,
  ) async {
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      barrierColor: Colors.transparent,
      builder: (_) => MiuixPopupScope(
        establishRoot: true,
        child: MiuixPopupHost(
          child: _PresetEditor(
            index: index,
            preset: preset,
            opacity: settings.opacity,
            selected: settings.colorEditorTab,
            onSelected: (tab) => onChanged({'colorEditorTab': tab}),
          ),
        ),
      ),
    );
    if (result == null || !context.mounted) return;
    final custom = {
      for (final entry in settings.customPresets.entries)
        entry.key: entry.value.toMap(),
    };
    if (result['reset'] == true) {
      custom.remove('$index');
    } else {
      custom['$index'] = {
        for (final field in _PresetEditorState._fields) field: result[field],
      };
    }
    onChanged({
      ...(result['reset'] == true
          ? desktopLyricColorPresets[index].toMap()
          : result),
      'customPresets': custom,
    });
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      alignment: WrapAlignment.center,
      children: [
        for (var index = 0; index < desktopLyricColorPresets.length; index++)
          for (final preset in [
            settings.customPresets['$index'] ?? desktopLyricColorPresets[index],
          ])
            Tooltip(
              message: tr("已播放 / 未播放：{0}", [tr(preset.name)]),
              child: Semantics(
                label: tr("已播放 / 未播放：{0}", [tr(preset.name)]),
                button: true,
                selected:
                    settings.color == preset.sung &&
                    settings.unsungColor == preset.unsung &&
                    settings.backgroundColor == preset.background,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => onChanged(preset.toMap()),
                  onLongPress: editable
                      ? () => _edit(context, index, preset)
                      : null,
                  child: SizedBox(
                    width: 48,
                    height: 44,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.circle,
                              size: 22,
                              color: Color(preset.sung),
                            ),
                            Icon(
                              Icons.circle,
                              size: 22,
                              color: Color(preset.unsung),
                            ),
                          ],
                        ),
                        if (settings.color == preset.sung &&
                            settings.unsungColor == preset.unsung &&
                            settings.backgroundColor == preset.background)
                          const Icon(
                            Icons.check,
                            size: 20,
                            color: Colors.black,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
      ],
    );
  }
}

class _PresetEditor extends StatefulWidget {
  const _PresetEditor({
    required this.index,
    required this.preset,
    required this.opacity,
    required this.selected,
    required this.onSelected,
  });
  final double opacity;
  final int selected;
  final ValueChanged<int> onSelected;
  final int index;
  final DesktopLyricPreset preset;
  @override
  State<_PresetEditor> createState() => _PresetEditorState();
}

class _PresetEditorState extends State<_PresetEditor> {
  late final Map<String, dynamic> _draft = widget.preset.toMap();
  static const _fields = ['color', 'unsungColor', 'backgroundColor'];
  late int _selected = widget.selected;
  late double _opacity = widget.opacity;
  late final _hex = TextEditingController(text: _hexValue());
  String? _hexError;

  String _hexValue() => ((_draft[_fields[_selected]] as int) & 0xFFFFFF)
      .toRadixString(16)
      .padLeft(6, '0')
      .toUpperCase();

  void _syncHex() {
    _hex.text = _hexValue();
    _hexError = null;
  }

  void _select(int index) {
    if (_selected == index) return;
    setState(() {
      _selected = index;
      _syncHex();
    });
    widget.onSelected(index);
  }

  void _inputHex(String value) {
    final normalized = value.trim().replaceFirst(
      RegExp(r'^(#|0x)', caseSensitive: false),
      '',
    );
    final valid = RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(normalized);
    setState(() {
      _hexError = valid ? null : tr("请输入 6 位十六进制颜色");
      if (valid) {
        final rgb = 0xFF000000 | int.parse(normalized, radix: 16);
        _draft[_fields[_selected]] = rgb;
        _colors[_selected] = HSLColor.fromColor(Color(rgb));
      }
    });
  }

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  late final List<HSLColor> _colors = [
    for (final field in _fields)
      HSLColor.fromColor(Color(_draft[field] as int)),
  ];

  void _change(HSLColor color) => setState(() {
    _colors[_selected] = color;
    _draft[_fields[_selected]] = color.toColor().toARGB32();
    _syncHex();
  });

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);

    final color = _colors[_selected];
    return MiuixOverlayDialog(
      show: true,
      largeScreen: false,
      title: tr("自定义预设 {0}", [widget.index + 1]),
      onDismissRequest: () => Navigator.pop(context),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight:
              (MediaQuery.sizeOf(context).height -
                      MediaQuery.paddingOf(context).vertical -
                      MediaQuery.viewInsetsOf(context).bottom -
                      130)
                  .clamp(0, 600),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Column(
                  children: [
                    Container(
                      key: const ValueKey('lyric-color-preview'),
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 18),
                      decoration: BoxDecoration(
                        color: Color(_draft['backgroundColor'] as int)
                            .withValues(alpha: _opacity),
                        // Same opacity source as the collapsed desktop overlay.
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: tr("已播放 "),
                              style: TextStyle(
                                color: Color(_draft['color'] as int),
                              ),
                            ),
                            TextSpan(
                              text: tr("未播放"),
                              style: TextStyle(
                                color: Color(_draft['unsungColor'] as int),
                              ),
                            ),
                          ],
                        ),
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      key: const ValueKey('lyric-color-tabs'),
                      children: [
                        for (var index = 0; index < _fields.length; index++)
                          Expanded(
                            child: Semantics(
                              selected: _selected == index,
                              button: true,
                              child: InkWell(
                                onTap: () => _select(index),
                                borderRadius: BorderRadius.circular(10),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 180),
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 3,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 9,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _selected == index
                                        ? MiuixTheme.of(context).colors.primary
                                              .withValues(alpha: .12)
                                        : MiuixTheme.of(context)
                                              .colors
                                              .surfaceContainer,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 12,
                                        height: 12,
                                        decoration: BoxDecoration(
                                          color: _colors[index].toColor(),
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: MiuixTheme.of(context)
                                                .colors
                                                .dividerLine,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        [tr("已播放"), tr("未播放"), tr("背景")][index],
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: _selected == index
                                              ? FontWeight.w600
                                              : FontWeight.w400,
                                          color: _selected == index
                                              ? MiuixTheme.of(context)
                                                    .colors
                                                    .primary
                                              : MiuixTheme.of(context)
                                                    .colors
                                                    .onSurface,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _ColorSurface(
                      key: const ValueKey('lyric-color-plane'),
                      label: tr("饱和度与明度"),
                      position: Offset(color.saturation, 1 - color.lightness),
                      onChanged: (point) => _change(
                        color
                            .withSaturation(point.dx)
                            .withLightness(1 - point.dy),
                      ),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: HSLColor.fromAHSL(
                            1,
                            color.hue,
                            1,
                            .5,
                          ).toColor(),
                        ),
                        child: const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [Color(0xFF808080), Color(0x00808080)],
                            ),
                          ),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Colors.white,
                                  Color(0x00FFFFFF),
                                  Colors.black,
                                ],
                              ),
                            ),
                            child: SizedBox.expand(),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    _ColorSurface(
                      key: const ValueKey('lyric-color-hue'),
                      label: tr("色相"),
                      height: 32,
                      position: Offset(color.hue / 360, .5),
                      onChanged: (point) =>
                          _change(color.withHue(point.dx * 360)),
                      child: const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              Colors.red,
                              Colors.yellow,
                              Colors.green,
                              Colors.cyan,
                              Colors.blue,
                              Color(0xFFFF00FF),
                              Colors.red,
                            ],
                          ),
                        ),
                        child: SizedBox.expand(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Material(
                      type: MaterialType.transparency,
                      child: TextField(
                        key: const ValueKey('lyric-color-hex'),
                        controller: _hex,
                        autocorrect: false,
                        enableSuggestions: false,
                        textCapitalization: TextCapitalization.characters,
                        onChanged: _inputHex,
                        decoration: InputDecoration(
                          labelText: tr("十六进制颜色"),
                          helperText: tr("RRGGBB · 支持粘贴 # 或 0x 前缀"),
                          errorText: _hexError,
                          prefixIcon: Icon(
                            Icons.circle,
                            color: color.toColor(),
                            size: 18,
                          ),
                          filled: true,
                          fillColor: MiuixTheme.of(context)
                              .colors
                              .surfaceContainer,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                          isDense: true,
                        ),
                      ),
                    ),
                    if (_selected == 2) ...[
                      const SizedBox(height: 12),
                      BakaCard(
                        insideMargin: const EdgeInsets.all(12),
                        child: Column(
                          children: [
                            Text(
                              tr("背景不透明度  {0}%", [(_opacity * 100).round()]),
                            ),
                            MiuixSlider(
                              value: _opacity,
                              min: 0,
                              max: .85,
                              onValueChanged: (value) => setState(() {
                                _opacity = value;
                                _draft['opacity'] = value;
                              }),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  IconButton(
                    tooltip: tr("恢复本组默认"),
                    onPressed: () => Navigator.pop(context, {'reset': true}),
                    icon: const Icon(Icons.restart_alt_rounded),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: MiuixTextButton(
                      tr("取消"),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: MiuixButton(
                      onPressed: _hexError == null
                          ? () => Navigator.pop(context, _draft)
                          : null,
                      child: Text(tr("保存并应用")),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ColorSurface extends StatelessWidget {
  const _ColorSurface({
    super.key,
    required this.label,
    required this.position,
    required this.onChanged,
    required this.child,
    this.height = 180,
  });

  final String label;
  final Offset position;
  final ValueChanged<Offset> onChanged;
  final Widget child;
  final double height;

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        void update(Offset offset) => onChanged(
          Offset(
            (offset.dx / width).clamp(0, 1),
            (offset.dy / height).clamp(0, 1),
          ),
        );
        return Semantics(
          label: label,
          child: MouseRegion(
            cursor: SystemMouseCursors.precise,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (details) => update(details.localPosition),
              onPanStart: (details) => update(details.localPosition),
              onPanUpdate: (details) => update(details.localPosition),
              child: SizedBox(
                height: height,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: child,
                      ),
                    ),
                    Positioned(
                      left: (position.dx * width - 9).clamp(0, width - 18),
                      top: (position.dy * height - 9).clamp(0, height - 18),
                      child: IgnorePointer(
                        child: Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2),
                            boxShadow: const [
                              BoxShadow(
                                color: Colors.black54,
                                blurRadius: 2,
                                spreadRadius: 1,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
