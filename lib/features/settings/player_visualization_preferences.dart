import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../l10n/app_locale.dart';
import '../../player/player_visualization_settings.dart';
import '../../player/player_visualization_painter.dart';
import '../../services/player_visualization_capture.dart';
import '../../widgets/baka_card.dart';

String playerVisualizationLabel(PlayerVisualizationStyle style) =>
    tr(switch (style) {
      PlayerVisualizationStyle.off => '关闭',
      PlayerVisualizationStyle.wave => '光点波浪',
      PlayerVisualizationStyle.segmented => '点阵频谱',
      PlayerVisualizationStyle.flow => '流动曲线',
      PlayerVisualizationStyle.mirrored => '镜像频谱',
      PlayerVisualizationStyle.particles => '粒子跃动',
      PlayerVisualizationStyle.strings => '律动弦线',
      PlayerVisualizationStyle.bars => '经典柱状',
      PlayerVisualizationStyle.ripple => '水波纹',
      PlayerVisualizationStyle.cover => '封面频谱',
    });

class PlayerVisualizationPreferences extends StatefulWidget {
  const PlayerVisualizationPreferences({
    super.key,
    this.settings,
    this.embedded = false,
  });
  final PlayerVisualizationSettings? settings;
  final bool embedded;
  @override
  State<PlayerVisualizationPreferences> createState() =>
      _PlayerVisualizationPreferencesState();
}

class _PlayerVisualizationPreferencesState
    extends State<PlayerVisualizationPreferences> {
  PlayerVisualizationSettings get _settings =>
      widget.settings ?? PlayerVisualizationSettings.instance;
  bool _busy = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    try {
      await _settings.initialize();
    } catch (_) {
      if (mounted) setState(() => _error = '音乐可视化读取失败，请重试');
    }
  }

  Future<void> _save(
    PlayerVisualizationOptions options, {
    bool requestPermission = false,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (requestPermission &&
          options.style != PlayerVisualizationStyle.off &&
          options.style != PlayerVisualizationStyle.wave) {
        if (!PlayerVisualizationCapture.supported) {
          if (mounted) setState(() => _error = '当前设备暂不支持音频频谱');
          return;
        }
        if (!await PlayerVisualizationCapture.requestPermission()) {
          if (mounted) setState(() => _error = '当前未允许音频可视化，请在系统设置中允许麦克风权限');
          return;
        }
        if (!mounted) return;
      }
      await _settings.update(options);
    } catch (_) {
      if (mounted) setState(() => _error = '音乐可视化保存失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final content = ValueListenableBuilder<PlayerVisualizationOptions>(
      valueListenable: _settings,
      builder: (context, options, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr('音乐可视化'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 500 ? 4 : 2;
              final width =
                  (constraints.maxWidth - (columns - 1) * 8) / columns;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final style in PlayerVisualizationStyle.values)
                    SizedBox(
                      width: width,
                      child: Semantics(
                        selected: options.style == style,
                        child: OutlinedButton(
                          key: ValueKey('player-visualization-${style.name}'),
                          onPressed: _busy
                              ? null
                              : () => _save(
                                  _settings.value.copyWith(style: style),
                                  requestPermission: true,
                                ),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.all(10),
                            backgroundColor: options.style == style
                                ? Theme.of(context).colorScheme.primaryContainer
                                : null,
                          ),
                          child: Column(
                            children: [
                              SizedBox(
                                height: 38,
                                width: double.infinity,
                                child: CustomPaint(
                                  painter: _PreviewPainter(
                                    style,
                                    Theme.of(context).colorScheme.primary,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                playerVisualizationLabel(style),
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          if (options.style != PlayerVisualizationStyle.off) ...[
            const SizedBox(height: 12),
            Text(
              tr(
                options.style == PlayerVisualizationStyle.wave
                    ? '装饰动效，不随音乐变化'
                    : '启用频谱需要系统音频权限，仅用于分析当前播放声音',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            SwitchListTile.adaptive(
              key: const ValueKey('player-visualization-blur-enabled'),
              contentPadding: EdgeInsets.zero,
              title: Text(tr('模糊')),
              value: options.blurEnabled,
              onChanged: _busy
                  ? null
                  : (enabled) => _save(
                      _settings.value.copyWith(
                        blurEnabled: enabled,
                        blur: enabled && options.blur == 0 ? 8 : options.blur,
                      ),
                    ),
            ),
            if (options.blurEnabled)
              _slider(
                '模糊强度',
                'blur',
                options.blur,
                0,
                40,
                (v) => _settings.value.copyWith(blur: v),
              ),
            _slider(
              '高度',
              'height',
              options.height,
              50,
              200,
              (v) => _settings.value.copyWith(height: v),
            ),
            _slider(
              '不透明度',
              'opacity',
              options.opacity,
              20,
              100,
              (v) => _settings.value.copyWith(opacity: v),
            ),
          ],
          ValueListenableBuilder<String?>(
            valueListenable: PlayerVisualizationCapture.status,
            builder: (context, status, _) {
              final message =
                  _error ??
                  (options.style != PlayerVisualizationStyle.off &&
                          options.style != PlayerVisualizationStyle.wave
                      ? status
                      : null);
              return message == null
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        tr(message),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    );
            },
          ),
        ],
      ),
    );
    return widget.embedded
        ? content
        : BakaCard(insideMargin: const EdgeInsets.all(16), child: content);
  }

  Widget _slider(
    String label,
    String key,
    double value,
    double min,
    double max,
    PlayerVisualizationOptions Function(double) update,
  ) => _VisualizationSlider(
    key: ValueKey(
      'player-visualization-${_settings.value.style.name}-$key-row',
    ),
    label: label,
    controlKey: key,
    value: value,
    min: min,
    max: max,
    enabled: !_busy,
    onCommitted: (value) => _save(update(value)),
  );
}

/// Drag updates stay within this row. Persistence and the player are notified
/// exactly once on release, rather than at pointer-event frequency.
class _VisualizationSlider extends StatefulWidget {
  const _VisualizationSlider({
    super.key,
    required this.label,
    required this.controlKey,
    required this.value,
    required this.min,
    required this.max,
    required this.enabled,
    required this.onCommitted,
  });
  final String label, controlKey;
  final double value, min, max;
  final bool enabled;
  final Future<void> Function(double) onCommitted;

  @override
  State<_VisualizationSlider> createState() => _VisualizationSliderState();
}

class _VisualizationSliderState extends State<_VisualizationSlider> {
  double? _draft;
  bool _committing = false;

  @override
  void didUpdateWidget(_VisualizationSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value ||
        (!_committing && oldWidget.enabled != widget.enabled)) {
      _draft = null;
    }
  }

  Future<void> _commit(double value) async {
    if (!mounted || _committing) return;
    _committing = true;
    try {
      await widget.onCommitted(value);
    } finally {
      _committing = false;
      if (mounted) setState(() => _draft = null);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 12),
      Text(
        '${tr(widget.label)} · ${(_draft ?? widget.value).round()}${widget.controlKey == 'blur' ? '' : '%'}',
      ),
      Slider(
        key: ValueKey('player-visualization-${widget.controlKey}'),
        value: _draft ?? widget.value,
        min: widget.min,
        max: widget.max,
        divisions: (widget.max - widget.min).round(),
        onChanged: widget.enabled
            ? (value) => setState(() => _draft = value)
            : null,
        onChangeEnd: widget.enabled ? _commit : null,
      ),
    ],
  );
}

/// Static examples communicate shape without starting audio capture in Settings.
class _PreviewPainter extends CustomPainter {
  const _PreviewPainter(this.style, this.color);
  final PlayerVisualizationStyle style;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final center = Offset(size.width / 2, size.height / 2);
    if (style == PlayerVisualizationStyle.off) {
      canvas.drawCircle(center, 12, paint..style = PaintingStyle.stroke);
      canvas.drawLine(
        center + const Offset(-8, -8),
        center + const Offset(8, 8),
        paint,
      );
      return;
    }
    if (style == PlayerVisualizationStyle.wave) {
      for (var i = 0; i < 16; i++) {
        for (var j = 0; j < 3; j++) {
          canvas.drawCircle(
            Offset(
              (i + .5) * size.width / 16,
              8 + j * 9 + math.sin(i * .6 + j) * 4,
            ),
            1.4,
            paint,
          );
        }
      }
      return;
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(6)),
      Paint()..color = Color.lerp(color, const Color(0xff17191d), .78)!,
    );
    PlayerVisualizationPainter(
      style: style,
      color: color,
      levels: List.generate(64, (i) => .12 + .65 * math.sin(i * .12).abs()),
      strings: List.generate(
        64,
        (i) => size.height * (.5 + .15 * math.sin(i * .3)),
      ),
      particles: [
        for (var i = 0; i < 20; i++) ...[
          (i + .5) * size.width / 20,
          size.height * (.2 + .6 * math.sin(i * .7).abs()),
          1.5 + (i % 3) * .35,
          .5 + (i % 4) * .1,
        ],
      ],
    ).paint(canvas, size);
  }

  @override
  bool shouldRepaint(_PreviewPainter oldDelegate) =>
      style != oldDelegate.style || color != oldDelegate.color;
}
