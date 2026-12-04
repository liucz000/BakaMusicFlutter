import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// Tapers the blur radius before its lower boundary without fading foreground
/// controls or introducing a saveLayer between the backdrop and its source.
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

  Widget _filter(double radius, {bool grouped = false}) {
    if (radius <= 0) return ColoredBox(color: tint);
    final filter = ui.ImageFilter.blur(
      sigmaX: radius,
      sigmaY: radius,
      tileMode: TileMode.clamp,
    );
    return ClipRect(
      child: grouped
          ? BackdropFilter.grouped(
              filter: filter,
              child: ColoredBox(color: tint),
            )
          : BackdropFilter(
              filter: filter,
              child: ColoredBox(color: tint),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!feather || sigma <= 0) return _filter(sigma);
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        final tail = math.min(height, sigma * 3);
        const steps = 8;
        final band = tail / steps;
        // All strips read the same original scene. Without a shared backdrop
        // key later strips can sample the earlier blur and darken the boundary.
        return BackdropGroup(
          child: Stack(
            children: [
              if (height > tail)
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: height - tail,
                  child: _filter(sigma, grouped: true),
                ),
              for (var i = 0; i < steps; i++)
                Positioned(
                  left: 0,
                  right: 0,
                  top: height - tail + i * band,
                  height: band,
                  // A Gaussian needs about 3 sigma of input. Bound that reach
                  // by the remaining header height, excluding controls below.
                  child: _filter((steps - i - 1) * band / 3, grouped: true),
                ),
            ],
          ),
        );
      },
    );
  }
}
