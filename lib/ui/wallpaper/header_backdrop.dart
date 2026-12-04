import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// Blurs the header's own backdrop, continuously revealing the original
/// scene at its lower edge. Foreground controls stay outside this widget.
class HeaderBackdrop extends StatelessWidget {
  const HeaderBackdrop({
    super.key,
    required this.sigma,
    this.tint = const Color(0x00000000),
    this.feather = true,
    this.featherExtent = 8,
  }) : assert(featherExtent >= 0);

  final double sigma;
  final Color tint;
  final bool feather;

  /// Blank space below the foreground. Never fade behind title rows.
  final double featherExtent;

  @override
  Widget build(BuildContext context) => _blur(sigma);

  Widget _blur(double radius) {
    final surface = ColoredBox(color: tint);
    if (radius <= 0) return surface;
    if (!feather) {
      return ClipRect(
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(
            sigmaX: radius,
            sigmaY: radius,
            tileMode: TileMode.clamp,
          ),
          child: surface,
        ),
      );
    }
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: BackdropFilter(
              // Capture only the header vertically before the second stage,
              // so lower content cannot bleed in on Skia either. Split the X
              // variance across both stages to preserve the configured sigma;
              // the second X pass also normalizes Impeller's bounded Y blur.
              filterConfig: ImageFilterConfig.blur(
                sigmaX: radius / math.sqrt2,
                sigmaY: 0,
                tileMode: TileMode.clamp,
                bounded: true,
              ),
              child: CustomPaint(
                // Mask AFTER both stages, inside the outer private layer. An
                // inner-only mask would reveal the horizontal blur underneath.
                foregroundPainter: _BackdropFeather(featherExtent),
                child: BackdropFilter(
                  filterConfig: ImageFilterConfig.blur(
                    sigmaX: radius / math.sqrt2,
                    sigmaY: radius,
                    tileMode: TileMode.clamp,
                    bounded: true,
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
          // Tint is independent of the blur feather, as before.
          surface,
        ],
      ),
    );
  }
}

class _BackdropFeather extends CustomPainter {
  const _BackdropFeather(this.extent);

  final double extent;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || extent <= 0) return;
    final tail = math.min(size.height, extent);
    // This paints INSIDE the outer BackdropFilter's existing private layer.
    // dstIn fades only the completed Gaussian; restoring that layer reveals the
    // original scene beneath it. A sibling paints the normal tint afterwards.
    // Cover the complete clip, including partially covered physical edge pixels.
    // An antialiased drawRect can leave a fringe of unmasked blur at fractional
    // DPR even though the gradient itself has already reached zero there.
    canvas.drawPaint(
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = ui.Gradient.linear(
          Offset(0, size.height - tail),
          Offset(0, size.height),
          const [Color(0xffffffff), Color(0x00ffffff)],
        ),
    );
  }

  @override
  bool shouldRepaint(_BackdropFeather oldDelegate) =>
      extent != oldDelegate.extent;
}
