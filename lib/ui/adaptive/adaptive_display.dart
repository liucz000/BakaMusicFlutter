import 'dart:math' as math;
import 'dart:ui' show DisplayFeature;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../appearance.dart';

/// Presentation coordinates shared by routes, overlays and workspace navigation.
class AppDisplayScope extends InheritedWidget {
  const AppDisplayScope({
    super.key,
    required this.car,
    required this.scale,
    required super.child,
  });

  final bool car;
  final double scale;

  static bool carOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppDisplayScope>()?.car ??
      false;

  static double scaleOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppDisplayScope>()?.scale ?? 1;

  @override
  bool updateShouldNotify(AppDisplayScope oldWidget) =>
      car != oldWidget.car || scale != oldWidget.scale;
}

/// Fits one logical scene into the window without changing Navigator ancestry.
class AdaptiveDisplay extends StatelessWidget {
  const AdaptiveDisplay({super.key, required this.child});

  final Widget child;

  @override
  Widget build(
    BuildContext context,
  ) => ValueListenableBuilder<AppearanceOptions>(
    valueListenable: AppearanceSettings.instance,
    child: child,
    builder: (context, options, child) => LayoutBuilder(
      builder: (context, constraints) {
        final media = MediaQuery.of(context);
        final size = constraints.biggest;
        final landscape = size.isFinite && size.width > size.height;
        final car = switch (options.displayMode) {
          AppDisplayMode.standard => false,
          AppDisplayMode.car =>
            landscape && size.width >= 800 && size.height >= 480,
          AppDisplayMode.automatic =>
            !kIsWeb &&
                defaultTargetPlatform == TargetPlatform.android &&
                landscape &&
                size.width >= 2000 &&
                size.height >= 1000 &&
                media.devicePixelRatio <= 1.25,
        };
        final scale = car
            ? math.min(
                2.0,
                math.max(1.0, math.min(size.width / 1280, size.height / 720)),
              )
            : 1.0;
        final scene = size / scale;
        final sceneMedia = scale == 1
            ? media
            : media
                  .copyWith(
                    size: media.size / scale,
                    devicePixelRatio: media.devicePixelRatio * scale,
                    padding: media.padding / scale,
                    viewPadding: media.viewPadding / scale,
                    viewInsets: media.viewInsets / scale,
                    systemGestureInsets: media.systemGestureInsets / scale,
                    displayFeatures: [
                      for (final feature in media.displayFeatures)
                        DisplayFeature(
                          bounds: Rect.fromLTWH(
                            feature.bounds.left / scale,
                            feature.bounds.top / scale,
                            feature.bounds.width / scale,
                            feature.bounds.height / scale,
                          ),
                          type: feature.type,
                          state: feature.state,
                        ),
                    ],
                  )
                  .applyDisplayCornerRadii(
                    media.displayCornerRadii == null
                        ? null
                        : media.displayCornerRadii! / scale,
                  );
        // Keep every wrapper present even at scale 1 so preference changes and
        // rotation retain the same route, popup and scroll state elements.
        return SizedBox.expand(
          child: FittedBox(
            fit: BoxFit.fill,
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: scene.width,
              height: scene.height,
              child: MediaQuery(
                data: sceneMedia,
                child: AppDisplayScope(car: car, scale: scale, child: child!),
              ),
            ),
          ),
        );
      },
    ),
  );
}
