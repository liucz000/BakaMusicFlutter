import 'package:baka_music/lyric/lyric_group_view.dart';
import 'package:baka_music/lyric/native_lyric_timeline.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'background layout retains rows, footprint, taps and entry motion: $brightness',
      (tester) async {
        var taps = 0;
        const group = NativeLyricGroup(0, [
          NativeLyricBackground(1, true),
          NativeLyricBackground(2, false),
        ]);
        Future<void> show(
          bool active, {
          int revision = 0,
          bool reduced = false,
        }) => tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduced),
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 300,
                  child: LyricGroupView(
                    group: group,
                    heights: const [80, 40, 50],
                    active: active,
                    playing: true,
                    parameters: const NativeLyricSpringParameters(),
                    resumeRevision: revision,
                    motionEnabled: !reduced,
                    lineBuilder: (index) => GestureDetector(
                      onTap: () => taps++,
                      behavior: HitTestBehavior.opaque,
                      child: ColoredBox(
                        key: ValueKey('line-$index'),
                        color: Colors.blue,
                        child: Center(child: Text('row $index')),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await show(false);
        for (final index in [1, 2]) {
          final alpha = tester.widget<Opacity>(
            find
                .ancestor(
                  of: find.byKey(ValueKey('line-$index')),
                  matching: find.byType(Opacity),
                )
                .first,
          );
          expect(alpha.opacity, .4);
        }
        final main = tester.element(find.byKey(const ValueKey('line-0')));
        final background = tester.element(find.byKey(const ValueKey('line-1')));
        expect(tester.getSize(find.byType(LyricGroupView)).height, 80);
        await tester.tap(find.byKey(const ValueKey('line-0')));
        expect(taps, 1);
        await show(true);
        expect(tester.getSize(find.byType(LyricGroupView)).height, 130);
        expect(
          tester.element(find.byKey(const ValueKey('line-1'))),
          same(background),
        );
        expect(
          tester.element(find.byKey(const ValueKey('line-0'))),
          same(main),
        );
        await tester.pump(const Duration(milliseconds: 80));
        expect(
          tester.getSize(find.byType(LyricGroupView)).height,
          inExclusiveRange(130, 170),
        );
        final translating = find.descendant(
          of: find.byType(LyricBackgroundMotion).first,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Transform &&
                widget.transform.storage[0] == 1 &&
                widget.transform.storage[13] != 0,
          ),
        );
        expect(translating, findsOneWidget);
        expect(
          tester.widget<Transform>(translating).transform.storage[13],
          inExclusiveRange(0, 32),
        );
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('line-0'))).dy,
          closeTo(40, .5),
        );
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('line-2'))).dy,
          closeTo(120, .5),
        );
        await tester.tap(find.byKey(const ValueKey('line-2')));
        expect(taps, 2);
        await show(false);
        expect(
          tester.getSize(find.byType(LyricGroupView)).height,
          closeTo(120, .5),
        );
        expect(
          tester.element(find.byKey(const ValueKey('line-1'))),
          same(background),
        );
        await tester.pumpAndSettle();
        expect(tester.getSize(find.byType(LyricGroupView)).height, 80);
        final ignoring = find.descendant(
          of: find.byType(LyricBackgroundMotion),
          matching: find.byType(IgnorePointer),
        );
        expect(
          tester
              .widgetList<IgnorePointer>(ignoring)
              .every((widget) => widget.ignoring),
          isTrue,
        );
        await show(true, revision: 1);
        await tester.pump();
        final fades = find.descendant(
          of: find.byType(LyricBackgroundMotion),
          matching: find.byType(FadeTransition),
        );
        expect(
          tester
              .widgetList<FadeTransition>(fades)
              .every((fade) => fade.opacity.value == 1),
          isTrue,
        );
        await show(false);
        await show(true, revision: 2, reduced: true);
        expect(tester.getSize(find.byType(LyricGroupView)).height, 170);
        final transforms = find.descendant(
          of: find.byType(LyricBackgroundMotion),
          matching: find.byType(Transform),
        );
        expect(
          tester
              .widgetList<Transform>(transforms)
              .every((widget) => widget.transform.storage[13] == 0),
          isTrue,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets(
    'pause, reflow and hidden resume settle background geometry without replacing ink',
    (tester) async {
      Future<void> show(
        bool active, {
        bool playing = true,
        int revision = 0,
        List<double> heights = const [80, 40],
        double width = 300,
      }) => tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: LyricGroupView(
                group: const NativeLyricGroup(0, [
                  NativeLyricBackground(1, true),
                ]),
                heights: heights,
                active: active,
                playing: playing,
                parameters: const NativeLyricSpringParameters(),
                resumeRevision: revision,
                alignment: TextAlign.right,
                lineBuilder: (index) =>
                    ColoredBox(key: ValueKey('ink-$index'), color: Colors.blue),
              ),
            ),
          ),
        ),
      );
      await show(false);
      final ink = tester.element(find.byKey(const ValueKey('ink-0')));
      await show(true);
      await tester.pump(const Duration(milliseconds: 64));
      final entering = tester.getSize(find.byType(LyricGroupView)).height;
      expect(entering, inExclusiveRange(80, 120));
      await show(false);
      expect(
        tester.getSize(find.byType(LyricGroupView)).height,
        closeTo(entering, .01),
      );
      await tester.pump(const Duration(milliseconds: 16));
      await show(false, playing: false);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(LyricGroupView)).height,
        closeTo(120, .01),
      );
      expect(tester.element(find.byKey(const ValueKey('ink-0'))), same(ink));
      await show(true, heights: const [110, 60], width: 220);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(LyricGroupView)).height,
        closeTo(170, .01),
      );
      expect(tester.element(find.byKey(const ValueKey('ink-0'))), same(ink));
      await show(false, heights: const [110, 60], width: 220, revision: 1);
      await tester.pump();
      expect(tester.getSize(find.byType(LyricGroupView)).height, 110);
      final wrapper = tester
          .widgetList<Transform>(
            find.descendant(
              of: find.byType(LyricBackgroundMotion),
              matching: find.byType(Transform),
            ),
          )
          .firstWhere(
            (transform) => transform.alignment == Alignment.bottomRight,
          );
      expect(wrapper.transform.storage[0], closeTo(.8, .0001));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
