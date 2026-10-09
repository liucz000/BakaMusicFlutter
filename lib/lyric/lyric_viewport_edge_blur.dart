import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'native_lyric_timeline.dart';

class LyricViewportEdgeBlur extends StatefulWidget {
  const LyricViewportEdgeBlur({
    super.key,
    required this.child,
    this.enabled = true,
  });
  final Widget child;
  final bool enabled;

  @override
  State<LyricViewportEdgeBlur> createState() => _LyricViewportEdgeBlurState();
}

class _LyricViewportEdgeBlurState extends State<LyricViewportEdgeBlur> {
  static Future<ui.FragmentProgram>? _program;
  ui.FragmentShader? _shader;
  bool _loadRequested = false;

  @override
  void initState() {
    super.initState();
    _ensureShader();
  }

  @override
  void didUpdateWidget(covariant LyricViewportEdgeBlur oldWidget) {
    super.didUpdateWidget(oldWidget);
    _ensureShader();
  }

  void _ensureShader() {
    if (widget.enabled &&
        !_loadRequested &&
        ui.ImageFilter.isShaderFilterSupported) {
      _loadRequested = true;
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final program = await (_program ??= ui.FragmentProgram.fromAsset(
        'shaders/lyric_edge_blur.frag',
      ));
      if (!mounted) return;
      setState(() => _shader = program.fragmentShader());
    } catch (error) {
      debugPrint('Lyric edge shader unavailable: $error');
    }
  }

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final shader = _shader;
      final enabled =
          widget.enabled &&
          !MediaQuery.highContrastOf(context) &&
          shader != null &&
          constraints.maxHeight.isFinite &&
          constraints.maxHeight > 0;
      if (enabled) {
        final ratio = MediaQuery.devicePixelRatioOf(context);
        shader
          ..setFloat(
            2,
            NativeLyricMath.edgeBlur(0, constraints.maxHeight, 1) * ratio,
          )
          ..setFloat(
            3,
            NativeLyricMath.edgeBlur(0, constraints.maxHeight, 0) * ratio,
          );
      }
      return ImageFiltered(
        enabled: enabled,
        imageFilter: enabled
          ? ui.ImageFilter.shader(shader)
            : ui.ImageFilter.blur(sigmaX: 0, sigmaY: 0),
        child: widget.child,
      );
    },
  );
}
