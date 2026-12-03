import 'package:baka_music/player/now_playing_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const artworkKey = ValueKey('immersive-artwork');

  for (final brightness in Brightness.values) {
    testWidgets('portrait cover follows swipe and reversal: $brightness', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var shown = false;
      late StateSetter update;
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return NowPlayingLayout(
                  coverBuilder: (_) => const SizedBox(),
                  immersiveCover: const ColoredBox(
                    key: artworkKey,
                    color: Colors.red,
                  ),
                  songInfo: const Text('song'),
                  transport: const SizedBox(height: 60),
                  actions: const SizedBox(height: 40),
                  lyrics: ListView.builder(
                    controller: scroll,
                    itemExtent: 50,
                    itemCount: 100,
                    itemBuilder: (_, i) => Text('line $i'),
                  ),
                  showLyrics: shown,
                  onPageChanged: (value) => setState(() => shown = value),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final artwork = tester.element(find.byKey(artworkKey));
      final pager = find.byType(PageView);
      final pages = tester.widget<PageView>(pager).controller!;
      double opacity() => tester
          .widget<Opacity>(
            find.ancestor(
              of: find.byKey(artworkKey, skipOffstage: false),
              matching: find.byType(Opacity, skipOffstage: false),
            ),
          )
          .opacity;

      expect(opacity(), 1);
      final gesture = await tester.startGesture(const Offset(300, 200));
      await gesture.moveBy(const Offset(-100, 0));
      await tester.pump();
      expect(pages.page, inExclusiveRange(0, .5));
      final faded = opacity();
      expect(faded, closeTo(1 - pages.page!, .001));
      expect(faded, inExclusiveRange(0, 1));
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump();
      expect(opacity(), greaterThan(faded));
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(pages.page, 0);
      expect(opacity(), 1);

      update(() => shown = true);
      await tester.pump();
      expect(opacity(), 1);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 100));
      expect(opacity(), inExclusiveRange(0, 1));
      expect(opacity(), closeTo(1 - pages.page!, .001));
      await tester.pumpAndSettle();
      expect(opacity(), 0);
      scroll.jumpTo(500);
      await tester.pump();

      update(() => shown = false);
      await tester.pump();
      expect(opacity(), 0);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 100));
      expect(opacity(), inExclusiveRange(0, 1));
      // Reverse before the return animation finishes.
      update(() => shown = true);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(opacity(), 0);
      expect(scroll.offset, 500);
      update(() => shown = false);
      await tester.pumpAndSettle();
      expect(opacity(), 1);
      expect(tester.element(find.byKey(artworkKey)), same(artwork));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('narrow landscape artwork keeps its opacity while paging', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(540, 390);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NowPlayingLayout(
            coverBuilder: (_) => const SizedBox(),
            immersiveCover: const ColoredBox(
              key: artworkKey,
              color: Colors.red,
            ),
            songInfo: const Text('song'),
            transport: const SizedBox(height: 60),
            actions: const SizedBox(height: 40),
            lyrics: const Text('lyrics'),
            showLyrics: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final pages = tester.widget<PageView>(find.byType(PageView)).controller!;
    pages.jumpTo(pages.position.viewportDimension * .4);
    await tester.pump();
    final opacity = tester.widget<Opacity>(
      find.ancestor(of: find.byKey(artworkKey), matching: find.byType(Opacity)),
    );
    expect(opacity.opacity, 1);
    expect(tester.takeException(), isNull);
  });
}
