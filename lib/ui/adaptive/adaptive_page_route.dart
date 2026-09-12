import 'package:flutter/material.dart';

import 'adaptive_display_region.dart';

/// Ordinary destinations occupy one continuous screen, including their
/// app bars, draggable player and Miuix popup host. The route stays mounted
/// when folding or changing window size.
class AdaptivePageRoute<T> extends MaterialPageRoute<T> {
  AdaptivePageRoute({required WidgetBuilder builder, super.settings})
    : super(builder: (_) => AdaptiveDisplayRegion(builder: builder));
}
