import 'package:baka_music/ui/adaptive/adaptive_layout.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final entry in <Size, AppNavigationLayout>{
    const Size(390, 844): AppNavigationLayout.bottom,
    const Size(519, 320): AppNavigationLayout.menu,
    const Size(520, 320): AppNavigationLayout.rail,
    const Size(568, 320): AppNavigationLayout.rail,
    const Size(599, 480): AppNavigationLayout.bottom,
    const Size(600, 480): AppNavigationLayout.rail,
    const Size(667, 375): AppNavigationLayout.rail,
    const Size(844, 390): AppNavigationLayout.rail,
    const Size(600, 1000): AppNavigationLayout.bottom,
    const Size(768, 1024): AppNavigationLayout.bottom,
    const Size(1200, 2000): AppNavigationLayout.bottom,
    const Size(1200, 1200): AppNavigationLayout.bottom,
    const Size(2000, 1200): AppNavigationLayout.expandedRail,
    const Size(1000, 600): AppNavigationLayout.rail,
    const Size(1199, 800): AppNavigationLayout.rail,
    const Size(1200, 599): AppNavigationLayout.rail,
    const Size(1200, 600): AppNavigationLayout.expandedRail,
    const Size(1280, 720): AppNavigationLayout.expandedRail,
  }.entries) {
    test('window ${entry.key} selects ${entry.value}', () {
      final layout = AdaptiveLayout.from(MediaQueryData(size: entry.key));
      expect(layout.navigation, entry.value);
      expect(layout.isLandscape, entry.key.width > entry.key.height);
    });
  }

  test('safe area and keyboard overlap instead of being counted twice', () {
    const media = MediaQueryData(
      size: Size(844, 390),
      viewPadding: EdgeInsets.fromLTRB(44, 0, 44, 21),
      viewInsets: EdgeInsets.only(bottom: 180),
    );
    final layout = AdaptiveLayout.from(media);
    expect(layout.safeSize, const Size(756, 369));
    expect(layout.visibleHeight, 210);
    expect(layout.bodyInsets, const EdgeInsets.fromLTRB(44, 0, 44, 180));
    expect(layout.navigation, AppNavigationLayout.rail);
    expect(layout.isLandscape, isTrue);
    expect(layout.inputFocused, isTrue);
    expect(layout.showRail, isFalse);
    expect(layout.showBottomNavigation, isFalse);
    expect(layout.showNavigationMenu, isTrue);
    final restored = AdaptiveLayout.from(
      media.copyWith(viewInsets: EdgeInsets.zero),
    );
    expect(restored.navigation, layout.navigation);
    expect(restored.showRail, isTrue);
    expect(restored.visibleHeight, 369);
  });

  test('local window constraints win over the physical display', () {
    final layout = AdaptiveLayout.from(
      const MediaQueryData(size: Size(1440, 900)),
      windowSize: const Size(390, 700),
    );
    expect(layout.navigation, AppNavigationLayout.bottom);
    expect(layout.isLandscape, isFalse);
  });

  test(
    'small keyboard viewport stays nonnegative; tall IME retains the dock',
    () {
      final tiny = AdaptiveLayout.from(
        const MediaQueryData(
          size: Size(320, 100),
          viewInsets: EdgeInsets.only(bottom: 240),
        ),
      );
      expect(tiny.visibleHeight, 0);
      final portrait = AdaptiveLayout.from(
        const MediaQueryData(
          size: Size(390, 844),
          viewInsets: EdgeInsets.only(bottom: 260),
        ),
      );
      expect(portrait.inputFocused, isFalse);
      expect(portrait.showBottomNavigation, isTrue);
      expect(portrait.isLandscape, isFalse);
    },
  );

  test('landscape detection uses the safe window, not the IME viewport', () {
    final portrait = AdaptiveLayout.from(
      const MediaQueryData(
        size: Size(600, 640),
        viewInsets: EdgeInsets.only(bottom: 400),
      ),
    );
    expect(portrait.visibleHeight, lessThan(portrait.safeSize.width));
    expect(portrait.isLandscape, isFalse);
    expect(portrait.navigation, AppNavigationLayout.bottom);
    expect(portrait.showRail, isFalse);
    final cutout = AdaptiveLayout.from(
      const MediaQueryData(
        size: Size(640, 600),
        viewPadding: EdgeInsets.symmetric(horizontal: 40),
      ),
    );
    expect(cutout.isLandscape, isFalse);
    expect(cutout.navigation, AppNavigationLayout.bottom);
    final square = AdaptiveLayout.from(
      const MediaQueryData(size: Size(600, 600)),
    );
    expect(square.isLandscape, isFalse);
  });

  test('bounded padding adds gutters without overwriting cutouts', () {
    const safe = EdgeInsets.fromLTRB(44, 56, 22, 80);
    expect(
      boundedContentPadding(844, safe),
      const EdgeInsets.fromLTRB(60, 56, 38, 80),
    );
    final wide = boundedContentPadding(1600, safe);
    expect(1600 - wide.horizontal, 960);
    expect(wide.top, safe.top);
    expect(wide.bottom, safe.bottom);
  });
}
