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

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, seconds.value)
      ..setFloat(3, pixelRatio)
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
