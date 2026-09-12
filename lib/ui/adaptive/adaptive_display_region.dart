import 'dart:math' as math;
import 'dart:ui' show DisplayFeature;

import 'package:flutter/widgets.dart';

import 'adaptive_layout.dart';

/// Continuous physical viewports, before a page consumes its safe area/IME.
/// Use at a route or window boundary, not below arbitrary content padding.
@immutable
class AdaptiveDisplayRegions {
  AdaptiveDisplayRegions(MediaQueryData data, {Size? size})
    : media = data.copyWith(size: size ?? data.size) {
    final window = Offset.zero & media.size;
    final obstacles = DisplayFeatureSubScreen.avoidBounds(media).where(
      (rect) =>
          rect.right > window.left &&
          rect.left < window.right &&
          rect.bottom > window.top &&
          rect.top < window.bottom,
    );
    var available = [window];
    for (final obstacle in obstacles) {
      available = [for (final region in available) ..._split(region, obstacle)];
    }
    regions = List.unmodifiable(available.where((rect) => !rect.isEmpty));
  }

  // Test intersection for each existing pane. A later hinge outside a pane
  // must never expand that pane back across an earlier hinge.
  static Iterable<Rect> _split(Rect region, Rect obstacle) sync* {
    if (!region.overlaps(obstacle)) {
      yield region;
    } else if (obstacle.top <= region.top && obstacle.bottom >= region.bottom) {
      if (obstacle.left > region.left) {
        yield Rect.fromLTRB(
          region.left,
          region.top,
          obstacle.left,
          region.bottom,
        );
      }
      if (obstacle.right < region.right) {
        yield Rect.fromLTRB(
          obstacle.right,
          region.top,
          region.right,
          region.bottom,
        );
      }
    } else if (obstacle.left <= region.left && obstacle.right >= region.right) {
      if (obstacle.top > region.top) {
        yield Rect.fromLTRB(
          region.left,
          region.top,
          region.right,
          obstacle.top,
        );
      }
      if (obstacle.bottom < region.bottom) {
        yield Rect.fromLTRB(
          region.left,
          obstacle.bottom,
          region.right,
          region.bottom,
        );
      }
    } else {
      yield region;
    }
  }

  final MediaQueryData media;
  late final List<Rect> regions;

  /// Insets outside this pane are consumed; remaining features use pane-local
  /// coordinates. Flutter's removeDisplayFeatures alone retains window size.
  MediaQueryData mediaFor(Rect region) {
    final local = media.removeDisplayFeatures(region);
    final gestures = media.systemGestureInsets;
    return local.copyWith(
      size: region.size,
      systemGestureInsets: EdgeInsets.fromLTRB(
        math.max(0, gestures.left - region.left),
        math.max(0, gestures.top - region.top),
        math.max(0, gestures.right - (media.size.width - region.right)),
        math.max(0, gestures.bottom - (media.size.height - region.bottom)),
      ),
      displayFeatures: [
        for (final feature in local.displayFeatures)
          DisplayFeature(
            bounds: feature.bounds.intersect(region).shift(-region.topLeft),
            type: feature.type,
            state: feature.state,
          ),
      ],
    );
  }

  Size usableSize(Rect region) {
    final local = mediaFor(region);
    final safe = local.viewPadding;
    final ime = local.viewInsets;
    return Size(
      math.max(
        0,
        region.width -
            math.max(safe.left, ime.left) -
            math.max(safe.right, ime.right),
      ),
      math.max(
        0,
        region.height -
            math.max(safe.top, ime.top) -
            math.max(safe.bottom, ime.bottom),
      ),
    );
  }

  Rect primary(TextDirection direction) {
    if (regions.isEmpty) return Rect.zero;
    final sorted = regions.toList()
      ..sort((a, b) {
        final sa = usableSize(a), sb = usableSize(b);
        final area = (sb.width * sb.height).compareTo(sa.width * sa.height);
        if (area != 0) return area;
        final top = a.top.compareTo(b.top);
        if (top != 0) return top;
        return direction == TextDirection.ltr
            ? a.left.compareTo(b.left)
            : b.right.compareTo(a.right);
      });
    return sorted.first;
  }
}

/// A pane's media and layout scope travel together, including popup hosts.
class AdaptivePane extends StatelessWidget {
  const AdaptivePane({
    super.key,
    required this.display,
    required this.region,
    required this.builder,
  });

  final AdaptiveDisplayRegions display;
  final Rect region;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    final media = display.mediaFor(region);
    return MediaQuery(
      data: media,
      child: AdaptiveLayoutScope(
        layout: AdaptiveLayout.from(media),
        child: ClipRect(child: Builder(builder: builder)),
      ),
    );
  }
}

/// Same widget ancestry in single-screen, book and tabletop postures.
class AdaptiveDisplayRegion extends StatelessWidget {
  const AdaptiveDisplayRegion({super.key, required this.builder});

  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final display = AdaptiveDisplayRegions(
        MediaQuery.of(context),
        size: bounds.biggest,
      );
      return Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fromRect(
            rect: display.primary(Directionality.of(context)),
            child: AdaptivePane(
              display: display,
              region: display.primary(Directionality.of(context)),
              builder: builder,
            ),
          ),
        ],
      );
    },
  );
}
