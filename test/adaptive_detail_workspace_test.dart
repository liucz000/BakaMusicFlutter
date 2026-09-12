import 'dart:ui' show DisplayFeature, DisplayFeatureType, DisplayFeatureState;

import 'package:baka_music/ui/adaptive/adaptive_detail_workspace.dart';
import 'package:baka_music/ui/adaptive/adaptive_display_region.dart';
import 'package:baka_music/ui/adaptive/adaptive_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

DisplayFeature hinge(Rect rect) => DisplayFeature(
  bounds: rect,
  type: DisplayFeatureType.hinge,
  state: DisplayFeatureState.unknown,
);

void main() {
  for (final entry in <Size, bool>{
    const Size(999, 800): false,
    const Size(1000, 599): false,
    const Size(1000, 600): true,
    const Size(1280, 800): true,
    const Size(1200, 2000): false,
    const Size(1200, 1200): false,
    const Size(2000, 1200): true,
    const Size(390, 844): false,
    const Size(844, 390): false,
  }.entries) {
    test('split budget ${entry.key}', () {
      final layout = AdaptiveWorkspaceLayout(
        AdaptiveDisplayRegions(MediaQueryData(size: entry.key)),
        TextDirection.ltr,
      );
      expect(layout.split, entry.value);
      if (layout.split) {
        expect(layout.master.overlaps(layout.detail), isFalse);
        expect(layout.detail.width, greaterThanOrEqualTo(480));
      }
    });
  }
  test('RTL and both fold axes have independent non-overlapping regions', () {
    for (final feature in [
      hinge(const Rect.fromLTWH(700, 0, 40, 900)),
      hinge(const Rect.fromLTWH(0, 430, 1440, 40)),
    ]) {
      final layout = AdaptiveWorkspaceLayout(
        AdaptiveDisplayRegions(
          MediaQueryData(
            size: const Size(1440, 900),
            displayFeatures: [feature],
          ),
        ),
        TextDirection.rtl,
      );
      expect(layout.split, isTrue);
      expect(layout.master.overlaps(feature.bounds), isFalse);
      expect(layout.detail.overlaps(feature.bounds), isFalse);
      expect(layout.master.overlaps(layout.detail), isFalse);
      if (feature.bounds.width < feature.bounds.height) {
        expect(layout.master.left, greaterThan(layout.detail.left));
      }
    }
  });

  test('flat master retains navigation policy, not the detail pane cutout', () {
    final display = AdaptiveDisplayRegions(
      const MediaQueryData(
        size: Size(1280, 800),
        viewPadding: EdgeInsets.fromLTRB(32, 24, 40, 20),
        viewInsets: EdgeInsets.only(bottom: 300),
      ),
    );
    for (final direction in TextDirection.values) {
      final layout = AdaptiveWorkspaceLayout(display, direction);
      final pane = layout.navigation.withPaneInsets(
        display.mediaFor(layout.master),
      );
      expect(layout.split, isTrue);
      expect(pane.navigation, AppNavigationLayout.expandedRail);
      expect(pane.isLandscape, isTrue);
      expect(pane.keyboardVisible, isTrue);
      expect(pane.bodyInsets.bottom, 300);
      expect(
        direction == TextDirection.ltr
            ? pane.bodyInsets.right
            : pane.bodyInsets.left,
        0,
      );
      expect(
        direction == TextDirection.ltr
            ? pane.bodyInsets.left
            : pane.bodyInsets.right,
        direction == TextDirection.ltr ? 32 : 40,
      );
    }
  });

  Future<void> mount(
    WidgetTester tester,
    Size size, {
    bool active = true,
    double keyboard = 0,
    List<DisplayFeature> features = const [],
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            displayFeatures: features,
            viewInsets: EdgeInsets.only(bottom: keyboard),
          ),
          child: AdaptiveDetailWorkspace(
            active: active,
            masterBuilder: (_) => const _Master(),
            emptyBuilder: (_) =>
                const Material(child: Center(child: Text('Select item'))),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'wide detail, nested route, compact back retain master reading position',
    (tester) async {
      addTearDown(tester.view.reset);
      await mount(tester, const Size(1280, 800));
      await tester.drag(
        find.byKey(const ValueKey('master-list')),
        const Offset(0, -800),
      );
      await tester.pumpAndSettle();
      final master = tester.state<_MasterState>(find.byType(_Master));
      final offset = master.scroll.offset;
      final item = find.text('Item 20');
      await tester.ensureVisible(item);
      await tester.tap(item);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final detail = tester.state<_DetailState>(find.byType(_Detail));
      await tester.enterText(
        find.byKey(const ValueKey('detail-input')),
        'retained',
      );
      await tester.tap(find.text('Nested'));
      await tester.pumpAndSettle();
      await mount(tester, const Size(390, 844));
      expect(find.text('Nested page'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(_Detail)), same(detail));
      expect(detail.text.text, 'retained');
      expect(find.byType(_Master), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(_Detail), findsNothing);
      expect(tester.state(find.byType(_Master)), same(master));
      expect(master.scroll.offset, greaterThanOrEqualTo(offset));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'rotation, inactive tab and book/tabletop keep one detail state',
    (tester) async {
      addTearDown(tester.view.reset);
      await mount(tester, const Size(1280, 800));
      await tester.tap(find.text('Item 0'));
      await tester.pumpAndSettle();
      final detail = tester.state<_DetailState>(find.byType(_Detail));
      await tester.enterText(
        find.byKey(const ValueKey('detail-input')),
        'draft',
      );
      await mount(tester, const Size(1280, 800), active: false);
      expect(find.byType(_Detail), findsNothing);
      await mount(tester, const Size(1280, 800));
      expect(tester.state(find.byType(_Detail)), same(detail));
      for (final feature in [
        hinge(const Rect.fromLTWH(700, 0, 40, 900)),
        hinge(const Rect.fromLTWH(0, 430, 1440, 40)),
      ]) {
        await mount(tester, const Size(1440, 900), features: [feature]);
        expect(tester.state(find.byType(_Detail)), same(detail));
        expect(detail.text.text, 'draft');
        expect(
          tester.getRect(find.byType(_Detail)).overlaps(feature.bounds),
          isFalse,
        );
        expect(
          tester.getRect(find.byType(_Master)).overlaps(feature.bounds),
          isFalse,
        );
      }
      await mount(tester, const Size(390, 844));
      expect(tester.state(find.byType(_Detail)), same(detail));
      expect(detail.text.text, 'draft');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'same selection is not reopened; changing selection replaces detail',
    (tester) async {
      addTearDown(tester.view.reset);
      await mount(tester, const Size(1280, 800));
      await tester.tap(find.text('Item 0'));
      await tester.pumpAndSettle();
      final state = tester.state(find.byType(_Detail));
      await tester.tap(find.text('Item 0'));
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(_Detail)), same(state));
      await tester.tap(find.text('Item 1'));
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(_Detail)), isNot(same(state)));
      expect(find.text('Detail 1'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Select item'), findsOneWidget);
      expect(find.byType(_Detail), findsNothing);
    },
  );

  testWidgets('tabletop IME preserves whichever pane owns the text editor', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final features = [hinge(const Rect.fromLTWH(0, 430, 900, 40))];
    await mount(tester, const Size(900, 900), features: features);
    await tester.tap(find.text('Item 0'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('master-input')),
      'master draft',
    );
    await mount(
      tester,
      const Size(900, 900),
      features: features,
      keyboard: 300,
    );
    expect(find.byKey(const ValueKey('master-input')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('master-input')))
          .controller!
          .text,
      'master draft',
    );
    await mount(tester, const Size(900, 900), features: features);
    await tester.enterText(
      find.byKey(const ValueKey('detail-input')),
      'detail draft',
    );
    final detail = tester.state<_DetailState>(find.byType(_Detail));
    await mount(
      tester,
      const Size(900, 900),
      features: features,
      keyboard: 300,
    );
    expect(tester.state(find.byType(_Detail)), same(detail));
    expect(detail.text.text, 'detail draft');
    expect(
      tester.getRect(find.byKey(const ValueKey('detail-input'))).bottom,
      lessThan(430),
    );
    expect(tester.takeException(), isNull);
  });
}

class _Master extends StatefulWidget {
  const _Master();
  @override
  State<_Master> createState() => _MasterState();
}

class _MasterState extends State<_Master> {
  final scroll = ScrollController();
  final text = TextEditingController();
  @override
  void dispose() {
    scroll.dispose();
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
    child: Column(
      children: [
        TextField(key: const ValueKey('master-input'), controller: text),
        Expanded(
          child: ListView.builder(
            key: const ValueKey('master-list'),
            controller: scroll,
            itemExtent: 56,
            itemCount: 100,
            itemBuilder: (_, i) => TextButton(
              onPressed: () =>
                  DetailWorkspaceScope.maybeOf(context)!
                      .open(i, (_) => _Detail(id: i)),
              child: Text('Item $i'),
            ),
          ),
        ),
      ],
    ),
  );
}

class _Detail extends StatefulWidget {
  const _Detail({required this.id});
  final int id;
  @override
  State<_Detail> createState() => _DetailState();
}

class _DetailState extends State<_Detail> {
  final text = TextEditingController();
  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('Detail ${widget.id}')),
    body: ListView(
      children: [
        TextField(key: const ValueKey('detail-input'), controller: text),
        TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  Scaffold(appBar: AppBar(title: const Text('Nested page'))),
            ),
          ),
          child: const Text('Nested'),
        ),
      ],
    ),
  );
}
