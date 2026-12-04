import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// Blurs the header's own backdrop once, continuously revealing the original
/// scene at its lower edge. Foreground controls stay outside this widget.
class HeaderBackdrop extends StatelessWidget {
  const HeaderBackdrop({
    super.key,
    required this.sigma,
    this.tint = const Color(0x00000000),
    this.feather = true,
  });

  final double sigma;
  final Color tint;
  final bool feather;

  @override
  Widget build(BuildContext context) {
    if (!feather || sigma <= 0) return _blur(sigma);
    return LayoutBuilder(
      // Short headers must not retain a kernel larger than their feather area,
      // including on raster backends that ignore bounded Gaussian sampling.
      builder: (context, constraints) =>
          _blur(math.min(sigma, constraints.maxHeight / 3)),
    );
  }

  Widget _blur(double radius) {
    final surface = ColoredBox(color: tint);
    if (radius <= 0) return surface;
    return ClipRect(
      child: BackdropFilter(
        // Bound kernel sampling on supported renderers. The feather also
        // suppresses edge bleed on renderers that ignore Gaussian bounds.
        // Keep this ungrouped: its mask requires a private backdrop layer.
        filterConfig: ImageFilterConfig.blur(
          sigmaX: radius,
          sigmaY: radius,
          tileMode: TileMode.clamp,
          bounded: feather,
        ),
        child: feather
            ? CustomPaint(painter: _BackdropFeather(radius * 3), child: surface)
            : surface,
      ),
    );
  }
}

class _BackdropFeather extends CustomPainter {
  const _BackdropFeather(this.extent);

  final double extent;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final tail = math.min(size.height, extent);
    // This paints INSIDE BackdropFilter's existing backdrop layer. An ancestor
    // ShaderMask/Opacity would introduce an empty layer before capture and lose
    // the source. dstIn fades only the filtered result; srcOver then reveals the
    // original scene beneath it. The child paints the normal tint afterwards.
    // Cover the complete clip, including partially covered physical edge pixels.
    // An antialiased drawRect can leave a fringe of unmasked blur at fractional
    // DPR even though the gradient itself has already reached zero there.
    canvas.drawPaint(
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = ui.Gradient.linear(
          Offset(0, size.height - tail),
          Offset(0, size.height),
          // A quartic fade suppresses the kernel's distant lower-edge samples
          // even on raster backends that do not honor bounded blur. These are
          // interpolation stops in ONE gradient, never separate filter passes.
          const [
            Color(0xffffffff),
            Color(0x95ffffff),
            Color(0x51ffffff),
            Color(0x27ffffff),
            Color(0x10ffffff),
            Color(0x05ffffff),
            Color(0x01ffffff),
            Color(0x00ffffff),
            Color(0x00ffffff),
          ],
          const [0, .125, .25, .375, .5, .625, .75, .875, 1],
        ),
    );
  }

  @override
  bool shouldRepaint(_BackdropFeather oldDelegate) =>
      extent != oldDelegate.extent;
}
