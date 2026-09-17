// Copyright 2026, compose-miuix-ui contributors
// SPDX-License-Identifier: Apache-2.0
// Flutter port of BgEffectPainter/BgEffectModifier (OS3).
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_miuix/miuix.dart';

import 'about_background_presets.dart';

class AboutBackground extends StatefulWidget {
  const AboutBackground({super.key, required this.opacity});
  final double opacity;

  @override
  State<AboutBackground> createState() => _AboutBackgroundState();
}

class _AboutBackgroundState extends State<AboutBackground>
    with SingleTickerProviderStateMixin {
  static Future<ui.FragmentProgram>? _program;
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 240),
  );
  ui.FragmentShader? _shader;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final program = await (_program ??= ui.FragmentProgram.fromAsset(
        'shaders/about_os3.frag',
      ));
      if (mounted) setState(() => _shader = program.fragmentShader());
    } catch (_) {
      // Unsupported raster backends retain the normal Miuix surface.
      _program = null;
    }
  }

  void _syncAnimation() {
    if (widget.opacity > 0 &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled) {
      if (!_clock.isAnimating) _clock.repeat();
    } else {
      _clock.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(AboutBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncAnimation();
  }

  @override
  void dispose() {
    _clock.dispose();
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final wide = MediaQuery.sizeOf(context).width >= 600;
    return RepaintBoundary(
      child: ColoredBox(
        color: theme.colors.surface,
        child: CustomPaint(
          painter: _BackgroundPainter(
            _shader,
            _clock,
            wide
                ? (dark ? padDark : padLight)
                : (dark ? phoneDark : phoneLight),
            widget.opacity,
          ),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

class _BackgroundPainter extends CustomPainter {
  _BackgroundPainter(this.shader, this.clock, this.preset, this.opacity)
    : super(repaint: clock);
  final ui.FragmentShader? shader;
  final Animation<double> clock;
  final AboutBackgroundPreset preset;
  final double opacity;

  static final _spring = SpringSimulation(
    SpringDescription.withDampingRatio(mass: 1, stiffness: 35, ratio: 0.9),
    0,
    1,
    0,
  );

  @override
  void paint(Canvas canvas, Size size) {
    final shader = this.shader;
    if (shader == null || size.isEmpty || opacity <= 0) return;
    final time = clock.value * 240;
    final halfPeriod = preset.period / 2;
    // The original waits half a period, then springs to the next color stage.
    final cycleDuration = halfPeriod + 1.8;
    final stage = (time / cycleDuration).floor();
    final elapsed = time % cycleDuration - halfPeriod;
    final fraction = elapsed < 0 ? 0.0 : _spring.x(elapsed).clamp(0.0, 1.0);
    List<double> colors(int stage) =>
        preset.colors[switch (stage % 4) {
          1 => 0,
          3 => 2,
          _ => 1,
        }];
    final a = colors(stage);
    final b = colors(stage + 1);
    final aspect = size.width / size.height;
    final bound = aspect <= 1
        ? [0.0, 0.2, 1.0, 0.8]
        : [0.0, 0.6 - aspect / 2, 1.0, aspect];
    const points = [0.8, 0.2, 1.0, 0.8, 0.9, 1.0, 0.2, 0.9, 1.0, 0.2, 0.2, 1.0];
    final animated = <double>[];
    for (var i = 0; i < 4; i++) {
      final x =
          points[i * 3] + math.sin(time + points[i * 3 + 1]) * preset.offset;
      animated.addAll([
        x,
        points[i * 3 + 1] + math.cos(time + x) * preset.offset,
      ]);
    }
    final values = <double>[
      size.width,
      size.height,
      time,
      ...bound,
      0,
      ...points,
      ...animated,
      for (var i = 0; i < 16; i++) a[i] + (b[i] - a[i]) * fraction,
      1,
      1.5,
      1,
      preset.saturation,
      preset.light,
    ];
    for (var i = 0; i < values.length; i++) {
      shader.setFloat(i, values[i]);
    }
    canvas.saveLayer(
      Offset.zero & size,
      Paint()..color = Colors.white.withValues(alpha: opacity),
    );
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BackgroundPainter oldDelegate) =>
      shader != oldDelegate.shader ||
      preset != oldDelegate.preset ||
      opacity != oldDelegate.opacity;
}
