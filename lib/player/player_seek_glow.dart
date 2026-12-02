// Adapted from Halcyon's GlowGlowProgressBar (Apache-2.0).
// Modified for Flutter shader ownership, asset caching and SDR rendering.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Paints the player's progress track; input and seeking belong to its parent.
class PlayerSeekGlow extends StatefulWidget {
  const PlayerSeekGlow({
    super.key,
    required this.value,
    required this.trackHeight,
    required this.color,
    this.enabled = true,
  });

  final double value;
  final double trackHeight;
  final Color color;
  final bool enabled;

  static Future<_SeekGlowAssets?>? _assets;
  static bool _licenseRegistered = false;

  static Future<_SeekGlowAssets?> _loadAssets() => _assets ??= _load();

  static Future<_SeekGlowAssets?> _load() async {
    if (!_licenseRegistered) {
      _licenseRegistered = true;
      LicenseRegistry.addLicense(() async* {
        yield LicenseEntryWithLineBreaks(
          const ['Player seek glow'],
          await rootBundle.loadString(
            'third_party/licenses/Player-seek-Apache-2.0.txt',
          ),
        );
      });
    }
    try {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/player_seek_glow.frag',
      );
      final bytes = await rootBundle.load('assets/player/seek_glow_head.png');
      final codec = await ui.instantiateImageCodec(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      );
      try {
        final frame = await codec.getNextFrame();
        return _SeekGlowAssets(program, frame.image);
      } finally {
        codec.dispose();
      }
    } catch (error) {
      debugPrint('[PlayerSeekGlow] shader unavailable: $error');
      return null;
    }
  }

  @override
  State<PlayerSeekGlow> createState() => _PlayerSeekGlowState();
}

class _SeekGlowAssets {
  const _SeekGlowAssets(this.program, this.image);

  final ui.FragmentProgram program;
  // One application-lifetime image, retained alongside its shared program.
  final ui.Image image;
}

class _PlayerSeekGlowState extends State<PlayerSeekGlow> {
  ui.FragmentShader? _shader;
  ui.Image? _image;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final assets = await PlayerSeekGlow._loadAssets();
    if (!mounted || assets == null) return;
    ui.FragmentShader? shader;
    try {
      shader = assets.program.fragmentShader();
      shader.setImageSampler(0, assets.image);
      setState(() {
        _shader = shader;
        _image = assets.image;
      });
    } catch (error) {
      shader?.dispose();
      debugPrint('[PlayerSeekGlow] shader unavailable: $error');
    }
  }

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      painter: _SeekGlowPainter(
        shader: _shader,
        image: _image,
        value: widget.value.isFinite ? widget.value.clamp(0.0, 1.0) : 0,
        trackHeight: widget.trackHeight.isFinite
            ? math.max(1, widget.trackHeight)
            : 4.5,
        color: widget.color,
        enabled: widget.enabled,
        pixelRatio: MediaQuery.devicePixelRatioOf(context),
        rtl: Directionality.of(context) == TextDirection.rtl,
      ),
      child: const SizedBox.expand(),
    ),
  );
}

class _SeekGlowPainter extends CustomPainter {
  const _SeekGlowPainter({
    required this.shader,
    required this.image,
    required this.value,
    required this.trackHeight,
    required this.color,
    required this.enabled,
    required this.pixelRatio,
    required this.rtl,
  });

  final ui.FragmentShader? shader;
  final ui.Image? image;
  final double value;
  final double trackHeight;
  final Color color;
  final bool enabled;
  final double pixelRatio;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || !size.isFinite) return;
    final height = math.min(trackHeight, size.height);
    final opacity = color.a * (enabled ? 1.0 : 0.38);
    final shader = this.shader;
    if (shader != null && image != null) {
      shader
        ..setFloat(0, size.width * pixelRatio)
        ..setFloat(1, size.height * pixelRatio)
        ..setFloat(2, pixelRatio)
        ..setFloat(3, value)
        ..setFloat(4, height * pixelRatio)
        ..setFloat(5, rtl ? 1 : 0)
        ..setFloat(6, color.r)
        ..setFloat(7, color.g)
        ..setFloat(8, color.b)
        ..setFloat(9, opacity);
      canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
      return;
    }
    final rect = Rect.fromLTWH(
      0,
      (size.height - height) / 2,
      size.width,
      height,
    );
    final radius = Radius.circular(height / 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, radius),
      Paint()..color = color.withValues(alpha: opacity * 0.2),
    );
    final width = ui.lerpDouble(
      math.min(size.width, height),
      size.width,
      value,
    )!;
    final progress = Rect.fromLTWH(
      rtl ? size.width - width : 0,
      rect.top,
      width,
      height,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(progress, radius),
      Paint()..color = color.withValues(alpha: opacity * 0.6),
    );
  }

  @override
  bool shouldRepaint(_SeekGlowPainter oldDelegate) =>
      shader != oldDelegate.shader ||
      image != oldDelegate.image ||
      value != oldDelegate.value ||
      trackHeight != oldDelegate.trackHeight ||
      color != oldDelegate.color ||
      enabled != oldDelegate.enabled ||
      pixelRatio != oldDelegate.pixelRatio ||
      rtl != oldDelegate.rtl;
}
