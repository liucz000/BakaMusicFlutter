import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:baka_music/ui/adaptive/adaptive_display_region.dart';
import 'package:baka_music/ui/adaptive/adaptive_layout.dart';
import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

DisplayFeature hinge(Rect bounds) => DisplayFeature(
  bounds: bounds,
  type: DisplayFeatureType.hinge,
  state: DisplayFeatureState.unknown,
);

void main() {
  test('vertical hinge creates separate physical regions and pane metrics', () {
    final display = AdaptiveDisplayRegions(
      MediaQueryData(
        size: const Size(1440, 900),
        padding: const EdgeInsets.fromLTRB(24, 28, 44, 21),
        viewPadding: const EdgeInsets.fromLTRB(24, 28, 44, 21),
        systemGestureInsets: const EdgeInsets.fromLTRB(12, 0, 12, 21),
        displayFeatures: [hinge(const Rect.fromLTWH(700, 0, 40, 900))],
      ),
    );
    expect(display.regions, [
      const Rect.fromLTWH(0, 0, 700, 900),
      const Rect.fromLTWH(740, 0, 700, 900),
    ]);
    final right = display.mediaFor(display.regions.last);
    expect(right.size, const Size(700, 900));
    expect(right.padding, const EdgeInsets.fromLTRB(0, 28, 44, 21));
    expect(right.systemGestureInsets, const EdgeInsets.fromLTRB(0, 0, 12, 21));
    expect(right.displayFeatures, isEmpty);
    expect(AdaptiveLayout.from(right).navigation, AppNavigationLayout.bottom);
  });

  for (final state in [
    DisplayFeatureState.postureFlat,
    DisplayFeatureState.postureHalfOpened,
  ]) {
    test('zero-width fold separates only when half-open: $state', () {
      final display = AdaptiveDisplayRegions(
        MediaQueryData(
          size: const Size(900, 840),
          displayFeatures: [
            DisplayFeature(
              bounds: const Rect.fromLTWH(0, 420, 900, 0),
              type: DisplayFeatureType.fold,
              state: state,
            ),
          ],
        ),
      );
      expect(
        display.regions.length,
        state == DisplayFeatureState.postureFlat ? 1 : 2,
      );
      expect(display.primary(TextDirection.ltr).top, 0);
    });
  }

  test(
    'multiple hinges never expand a region across an earlier obstruction',
    () {
      final display = AdaptiveDisplayRegions(
        MediaQueryData(
          size: const Size(1200, 800),
          displayFeatures: [
            hinge(const Rect.fromLTWH(390, 0, 20, 800)),
            hinge(const Rect.fromLTWH(790, 0, 20, 800)),
            hinge(const Rect.fromLTWH(1300, 0, 20, 800)),
          ],
        ),
      );
      expect(display.regions, [
        const Rect.fromLTWH(0, 0, 390, 800),
        const Rect.fromLTWH(410, 0, 380, 800),
        const Rect.fromLTWH(810, 0, 390, 800),
      ]);
      expect(display.primary(TextDirection.ltr), display.regions.first);
      expect(display.primary(TextDirection.rtl), display.regions.last);
    },
  );

  test('tabletop keyboard belongs only to its intersecting pane', () {
    final display = AdaptiveDisplayRegions(
      MediaQueryData(
        size: const Size(900, 900),
        viewPadding: const EdgeInsets.only(top: 24, bottom: 21),
        viewInsets: const EdgeInsets.only(bottom: 300),
        displayFeatures: [hinge(const Rect.fromLTWH(0, 420, 900, 30))],
      ),
    );
    final top = display.mediaFor(display.regions.first);
    final bottom = display.mediaFor(display.regions.last);
    expect(top.viewInsets.bottom, 0);
    expect(top.viewPadding, const EdgeInsets.only(top: 24));
    expect(bottom.viewInsets.bottom, 300);
    expect(bottom.viewPadding, const EdgeInsets.only(bottom: 21));
    expect(display.usableSize(display.regions.last).height, 150);
    expect(display.primary(TextDirection.ltr), display.regions.first);
  });

  test(
    'local constraint excludes display features outside a nested viewport',
    () {
      final display = AdaptiveDisplayRegions(
        MediaQueryData(
          size: const Size(1440, 900),
          displayFeatures: [hinge(const Rect.fromLTWH(700, 0, 40, 900))],
        ),
        size: const Size(400, 600),
      );
      expect(display.regions, [const Rect.fromLTWH(0, 0, 400, 600)]);
    },
  );

  testWidgets('a folded route keeps its state, draft and scroll controller', (
    tester,
  ) async {
    final media = ValueNotifier(const MediaQueryData(size: Size(1440, 840)));
    addTearDown(media.dispose);
    tester.view.physicalSize = const Size(1440, 840);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => ValueListenableBuilder(
          valueListenable: media,
          builder: (_, value, _) => MediaQuery(data: value, child: child!),
        ),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              AdaptivePageRoute<void>(builder: (_) => const _RetainedFixture()),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final state = tester.state<_RetainedFixtureState>(
      find.byType(_RetainedFixture),
    );
    await tester.enterText(find.byType(TextField), 'kept draft');
    await tester.drag(find.byType(ListView), const Offset(0, -360));
    await tester.pumpAndSettle();
    final offset = state.scroll.offset;
    for (final features in <List<DisplayFeature>>[
      [hinge(const Rect.fromLTWH(700, 0, 40, 840))],
      [hinge(const Rect.fromLTWH(0, 400, 1440, 40))],
      [],
    ]) {
      media.value = media.value.copyWith(displayFeatures: features);
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(_RetainedFixture)), same(state));
      expect(state.text.text, 'kept draft');
      expect(state.scroll.offset, closeTo(offset, .1));
      for (final feature in features) {
        expect(
          tester.getRect(find.byType(TextField)).overlaps(feature.bounds),
          isFalse,
        );
        expect(
          tester.getRect(find.byType(ListView)).overlaps(feature.bounds),
          isFalse,
        );
      }
      expect(tester.takeException(), isNull);
    }
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Open'), findsOneWidget);
  });
}

class _RetainedFixture extends StatefulWidget {
  const _RetainedFixture();
  @override
  State<_RetainedFixture> createState() => _RetainedFixtureState();
}

class _RetainedFixtureState extends State<_RetainedFixture> {
  final text = TextEditingController();
  final scroll = ScrollController();
  @override
  void dispose() {
    text.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Details')),
    body: Column(
      children: [
        TextField(controller: text),
        Expanded(
          child: ListView.builder(
            controller: scroll,
            itemCount: 100,
            itemExtent: 56,
            itemBuilder: (_, i) => Text('Row $i'),
          ),
        ),
      ],
    ),
  );
}
