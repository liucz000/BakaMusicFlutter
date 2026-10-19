import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

class FlowingArtworkSurface extends StatefulWidget {
  const FlowingArtworkSurface({
    super.key,
    required this.image,
    required this.seconds,
    this.flowing = true,
  });

  final ui.Image image;
  final Animation<double> seconds;
  final bool flowing;
  static Future<ui.FragmentProgram>? _program;

  static Future<ui.FragmentProgram> loadProgram() async {
    try {
      return await (_program ??= ui.FragmentProgram.fromAsset(
        'shaders/player_flowing.frag',
      ));
    } catch (_) {
      _program = null;
      rethrow;
    }
  }

  @override
  State<FlowingArtworkSurface> createState() => _FlowingArtworkSurfaceState();
}

class _FlowingArtworkSurfaceState extends State<FlowingArtworkSurface> {
  ui.FragmentShader? _shader;
  late ui.Image _image;

  @override
  void initState() {
    super.initState();
    _image = widget.image.clone();
    if (widget.flowing) _load();
  }

  @override
  void didUpdateWidget(FlowingArtworkSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.flowing && !oldWidget.flowing && _shader == null) _load();
    if (oldWidget.image != widget.image) {
      final old = _image;
      _image = widget.image.clone();
      old.dispose();
    }
  }

  Future<void> _load() async {
    try {
      final program = await FlowingArtworkSurface.loadProgram();
      if (mounted) setState(() => _shader = program.fragmentShader());
    } catch (error) {
      debugPrint('[FlowingArtworkSurface] shader unavailable: $error');
    }
  }

  @override
  void dispose() {
    _shader?.dispose();
    _image.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shader = _shader;
    if (!widget.flowing || shader == null) {
      return SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.cover,
          child: RawImage(image: _image, fit: BoxFit.cover),
        ),
      );
    }
    return RepaintBoundary(
      child: CustomPaint(
        painter: FlowingArtworkPainter(
          shader,
          _image,
          widget.seconds,
          pixelRatio: MediaQuery.devicePixelRatioOf(context),
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class FlowingArtworkPainter extends CustomPainter {
  FlowingArtworkPainter(
    this.shader,
    this.image,
    this.seconds, {
    this.pixelRatio = 1,
  }) : super(repaint: seconds);

  final ui.FragmentShader shader;
  final ui.Image image;
  final Animation<double> seconds;
  final double pixelRatio;
  static final _phaseFactors = Float32List.fromList([
    .075,
    .055,
    2.1,
    .13,
    .11,
  ]);
  // Time, primary/secondary angles and the two slide phases; reused each paint.
  final _phases = Float32List(5);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    // Rotation and slide are shared by every pixel in the frame. Keep only
    // spatially varying trigonometry in the full-resolution fragment shader.
    // Match the original GLSL float precision before evaluating sin/cos. Using
    // double-precision phases can drift from uTime after hours of playback.
    _phases[0] = seconds.value;
    final time = _phases[0];
    _phases[1] = time * _phaseFactors[0];
    _phases[2] = -time * _phaseFactors[1];
    _phases[2] += _phaseFactors[2];
    _phases[3] = time * _phaseFactors[3];
    _phases[4] = time * _phaseFactors[4];
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, time)
      ..setFloat(3, pixelRatio)
      ..setFloat(4, math.cos(_phases[1]))
      ..setFloat(5, math.sin(_phases[1]))
      ..setFloat(6, math.cos(_phases[2]))
      ..setFloat(7, math.sin(_phases[2]))
      ..setFloat(8, math.sin(_phases[3]))
      ..setFloat(9, math.cos(_phases[4]))
      ..setImageSampler(0, image);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(FlowingArtworkPainter oldDelegate) =>
      oldDelegate.shader != shader ||
      oldDelegate.image != image ||
      oldDelegate.seconds != seconds ||
      oldDelegate.pixelRatio != pixelRatio;
}
