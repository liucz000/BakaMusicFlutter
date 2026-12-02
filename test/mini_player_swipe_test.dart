import 'package:baka_music/widgets/mini_player_bar.dart';
import 'package:baka_music/widgets/mini_player_track_transition.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  var previous = 0;
  var next = 0;
  var taps = 0;
  var controlTaps = 0;
  late ValueNotifier<int> selection;
  late ValueNotifier<bool> availability;

  Future<void> mount(
    WidgetTester tester, {
    bool enabled = true,
    bool reducedMotion = false,
    bool changeTrack = false,
    bool naturalTransitions = false,
  }) async {
    previous = 0;
    next = 0;
    taps = 0;
    controlTaps = 0;
    selection = ValueNotifier(0);
    addTearDown(selection.dispose);
    availability = ValueNotifier(enabled);
    addTearDown(availability.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reducedMotion),
          child: Scaffold(
            body: Center(
              child: ListenableBuilder(
                listenable: Listenable.merge([selection, availability]),
                builder: (context, _) => PlayerTrackSwipeSurface(
                  key: const Key('player'),
                  enabled: availability.value,
                  contentKey: selection.value,
                  onPrevious: () {
                    previous++;
                    if (changeTrack) selection.value--;
                  },
                  onNext: () {
                    next++;
                    if (changeTrack) selection.value++;
                  },
                  builder: (context, offset, swipeTransition) => InkWell(
                    onTap: () => taps++,
                    child: SizedBox(
                      width: 320,
                      height: 72,
                      child: Row(
                        children: [
                          Expanded(
                            child: PlayerTrackSwipeContent(
                              offset: offset,
                              child: MiniPlayerTrackTransition(
                                contentKey: selection.value,
                                animate: naturalTransitions && !swipeTransition,
                                child: ColoredBox(
                                  key: const Key('moving-content'),
                                  color: Colors.blue,
                                  child: Row(
                                    children: [
                                      const SizedBox(
                                        key: Key('artwork'),
                                        width: 48,
                                        height: 48,
                                      ),
                                      Expanded(
                                        child: Center(
                                          child: Text(
                                            'Track ${selection.value}',
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Playback control',
                            onPressed: () => controlTaps++,
                            icon: const Icon(Icons.play_arrow),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('left goes next and right goes previous once per swipe', (
    tester,
  ) async {
    await mount(tester);
    await tester.drag(find.byKey(const Key('player')), const Offset(-100, 0));
    expect(previous, 0);
    expect(next, 1);
    await tester.drag(find.byKey(const Key('player')), const Offset(100, 0));
    expect(previous, 1);
    expect(next, 1);
    expect(taps, 0);
  });

  testWidgets('short horizontal and vertical drags do not change tracks', (
    tester,
  ) async {
    await mount(tester);
    for (final offset in [
      const Offset(-35, 0),
      const Offset(35, 0),
      const Offset(0, -100),
      const Offset(0, 100),
    ]) {
      await tester.drag(find.byKey(const Key('player')), offset);
    }
    expect(previous, 0);
    expect(next, 0);
    expect(taps, 0);
  });

  testWidgets('empty player does not change tracks', (tester) async {
    await mount(tester, enabled: false);
    await tester.drag(find.byKey(const Key('player')), const Offset(-100, 0));
    await tester.drag(find.byKey(const Key('player')), const Offset(100, 0));
    expect(previous, 0);
    expect(next, 0);
  });

  testWidgets('player tap and playback control keep their own actions', (
    tester,
  ) async {
    await mount(tester);
    await tester.tap(find.byKey(const Key('player')));
    await tester.tap(find.byTooltip('Playback control'));
    expect(taps, 1);
    expect(controlTaps, 1);
    expect(previous, 0);
    expect(next, 0);
  });

  testWidgets('cancelled swipe does not leak into the next gesture', (
    tester,
  ) async {
    await mount(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('player'))),
    );
    await gesture.moveBy(const Offset(-100, 0));
    await gesture.cancel();
    await tester.drag(find.byKey(const Key('player')), const Offset(35, 0));
    expect(previous, 0);
    expect(next, 0);
    expect(taps, 0);
  });

  testWidgets('swiping from playback control changes track without tapping', (
    tester,
  ) async {
    await mount(tester);
    await tester.drag(
      find.byTooltip('Playback control'),
      const Offset(-100, 0),
    );
    expect(previous, 0);
    expect(next, 1);
    expect(controlTaps, 0);
    expect(taps, 0);
  });

  testWidgets(
    'content follows finger while controls stay fixed then rebounds',
    (tester) async {
      await mount(tester);
      final content = find.byKey(const Key('moving-content'));
      final control = find.byTooltip('Playback control');
      final origin = tester.getTopLeft(content);
      final controlOrigin = tester.getTopLeft(control);
      final gesture = await tester.startGesture(tester.getCenter(content));
      await gesture.moveBy(const Offset(20, 0));
      await gesture.moveBy(const Offset(30, 0));
      await tester.pump();
      final dragged = tester.getTopLeft(content).dx;
      expect(dragged, greaterThan(origin.dx));
      expect(tester.getTopLeft(control), controlOrigin);
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final intermediate = tester.getTopLeft(content).dx;
      expect(intermediate, greaterThan(origin.dx));
      expect(intermediate, lessThan(dragged));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(content), origin);
      expect(previous + next, 0);
    },
  );

  for (final direction in [-1.0, 1.0]) {
    testWidgets(
      'artwork can leave the clip completely with a $direction drag',
      (tester) async {
        await mount(tester);
        final content = find.byKey(const Key('moving-content'));
        final artwork = find.byKey(const Key('artwork'));
        final origin = tester.getRect(content);
        final control = find.byTooltip('Playback control');
        final controlOrigin = tester.getTopLeft(control);
        final gesture = await tester.startGesture(tester.getCenter(content));
        await gesture.moveBy(Offset(direction * 20, 0));
        await gesture.moveBy(Offset(direction * 90, 0));
        await tester.pump();
        final first = tester.getTopLeft(content).dx;
        expect(first - origin.left, closeTo(direction * 90, .01));
        double opacity() => tester
            .widget<Opacity>(
              find
                  .descendant(
                    of: find.byType(PlayerTrackSwipeContent),
                    matching: find.byType(Opacity),
                  )
                  .first,
            )
            .opacity;
        expect(opacity(), closeTo(1 - 90 / 160, .001));
        await gesture.moveBy(Offset(direction * 80, 0));
        await tester.pump();
        expect(
          tester.getTopLeft(content).dx - first,
          closeTo(direction * 80, .01),
        );
        await gesture.moveBy(Offset(direction * 130, 0));
        await tester.pump();
        final cover = tester.getRect(artwork);
        expect(opacity(), 0);
        if (direction < 0) {
          expect(cover.right, lessThanOrEqualTo(origin.left));
        } else {
          expect(cover.left, greaterThanOrEqualTo(origin.right));
        }
        expect(tester.getTopLeft(control), controlOrigin);
        await gesture.cancel();
        await tester.pumpAndSettle();
        expect(tester.getRect(content), origin);
        expect(opacity(), 1);
        expect(previous + next, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('new track enters opposite the $direction swipe and settles', (
      tester,
    ) async {
      await mount(tester, changeTrack: true);
      final content = find.byKey(const Key('moving-content'));
      final origin = tester.getTopLeft(content);
      final controlOrigin = tester.getTopLeft(
        find.byTooltip('Playback control'),
      );
      await tester.drag(
        find.byKey(const Key('player')),
        Offset(direction * 100, 0),
      );
      await tester.pump();
      expect(find.text('Track ${-direction.toInt()}'), findsOneWidget);
      final initial = tester.getTopLeft(content).dx - origin.dx;
      expect(initial * direction, lessThan(0));
      expect(initial.abs(), lessThanOrEqualTo(64));
      final fade = find
          .descendant(
            of: find.byType(PlayerTrackSwipeContent),
            matching: find.byType(Opacity),
          )
          .first;
      final initialOpacity = tester.widget<Opacity>(fade).opacity;
      expect(initialOpacity, closeTo(.6, .001));
      await tester.pump(const Duration(milliseconds: 80));
      final intermediate = tester.getTopLeft(content).dx - origin.dx;
      expect(intermediate.abs(), greaterThan(0));
      expect(intermediate.abs(), lessThan(initial.abs()));
      expect(tester.widget<Opacity>(fade).opacity, greaterThan(initialOpacity));
      expect(
        tester.getTopLeft(find.byTooltip('Playback control')),
        controlOrigin,
      );
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(content), origin);
      expect(tester.widget<Opacity>(fade).opacity, 1);
      expect(previous + next, 1);
      expect(taps, 0);
    });
  }

  testWidgets('reduced motion keeps content still but still changes tracks', (
    tester,
  ) async {
    await mount(tester, reducedMotion: true, changeTrack: true);
    final content = find.byKey(const Key('moving-content'));
    final origin = tester.getTopLeft(content);
    final gesture = await tester.startGesture(tester.getCenter(content));
    await gesture.moveBy(const Offset(20, 0));
    await gesture.moveBy(const Offset(100, 0));
    await tester.pump();
    expect(tester.getTopLeft(content), origin);
    await gesture.up();
    await tester.pump();
    expect(previous, 1);
    expect(next, 0);
    expect(find.text('Track -1'), findsOneWidget);
    expect(tester.getTopLeft(content), origin);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('cancel returns to rest and disposal stops active animations', (
    tester,
  ) async {
    await mount(tester);
    final content = find.byKey(const Key('moving-content'));
    final origin = tester.getTopLeft(content);
    final gesture = await tester.startGesture(tester.getCenter(content));
    await gesture.moveBy(const Offset(-20, 0));
    await gesture.moveBy(const Offset(-100, 0));
    await tester.pump();
    expect(tester.getTopLeft(content).dx, lessThan(origin.dx));
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(content), origin);
    expect(previous + next, 0);
    await tester.drag(find.byKey(const Key('player')), const Offset(100, 0));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('rapid opposite swipes settle on the actual selected track', (
    tester,
  ) async {
    await mount(tester, changeTrack: true);
    final content = find.byKey(const Key('moving-content'));
    final origin = tester.getTopLeft(content);
    await tester.drag(find.byKey(const Key('player')), const Offset(100, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.drag(find.byKey(const Key('player')), const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(previous, 1);
    expect(next, 1);
    expect(find.text('Track 0'), findsOneWidget);
    expect(tester.getTopLeft(content), origin);
    expect(tester.takeException(), isNull);
  });

  testWidgets('delayed selection enters only when the actual track changes', (
    tester,
  ) async {
    await mount(tester);
    final content = find.byKey(const Key('moving-content'));
    final origin = tester.getTopLeft(content);
    await tester.drag(find.byKey(const Key('player')), const Offset(100, 0));
    await tester.pumpAndSettle();
    expect(find.text('Track 0'), findsOneWidget);
    expect(tester.getTopLeft(content), origin);
    selection.value = -1;
    await tester.pump();
    expect(find.text('Track -1'), findsOneWidget);
    expect(tester.getTopLeft(content).dx, lessThan(origin.dx));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(content), origin);
    expect(previous, 1);
    expect(next, 0);
  });

  testWidgets('external track changes stay still, including after a swipe', (
    tester,
  ) async {
    await mount(tester, changeTrack: true);
    final content = find.byKey(const Key('moving-content'));
    final origin = tester.getTopLeft(content);
    selection.value = 1;
    await tester.pump();
    expect(tester.getTopLeft(content), origin);
    expect(tester.hasRunningAnimations, isFalse);
    await tester.drag(find.byKey(const Key('player')), const Offset(100, 0));
    await tester.pumpAndSettle();
    selection.value = 3;
    await tester.pump();
    expect(tester.getTopLeft(content), origin);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('natural handover resumes after a directional swipe', (
    tester,
  ) async {
    await mount(tester, changeTrack: true, naturalTransitions: true);
    final control = find.byTooltip('Playback control');
    final origin = tester.getTopLeft(control);
    await tester.drag(find.byKey(const Key('player')), const Offset(100, 0));
    await tester.pump();
    expect(find.text('Track 0'), findsNothing);
    expect(find.text('Track -1'), findsOneWidget);
    await tester.pumpAndSettle();
    selection.value = 2;
    await tester.pump();
    expect(find.text('Track -1'), findsNothing);
    expect(find.text('Track 2'), findsOneWidget);
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getTopLeft(control), origin);
    await tester.pumpAndSettle();
    expect(find.text('Track -1'), findsNothing);
    expect(find.text('Track 2'), findsOneWidget);
  });

  testWidgets('unfulfilled swipe cannot animate an unrelated later selection', (
    tester,
  ) async {
    await mount(tester);
    final content = find.byKey(const Key('moving-content'));
    final origin = tester.getTopLeft(content);
    await tester.drag(find.byKey(const Key('player')), const Offset(100, 0));
    await tester.pump(const Duration(seconds: 3));
    selection.value = 1;
    await tester.pump();
    expect(tester.getTopLeft(content), origin);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets(
    'returning from a page without a minibar shows current track at rest',
    (tester) async {
      await mount(tester, naturalTransitions: true);
      final content = find.byKey(const Key('moving-content'));
      final origin = tester.getTopLeft(content);
      // Also cover a swipe whose request has not produced a new snapshot yet.
      await tester.drag(find.byKey(const Key('player')), const Offset(100, 0));
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      navigator.push<void>(
        MaterialPageRoute(
          builder: (_) =>
              const Scaffold(body: Text('Collection without minibar')),
        ),
      );
      await tester.pumpAndSettle();
      selection.value = 1;
      await tester.pump();
      navigator.pop();
      await tester.pump();
      final translation = find
          .ancestor(of: content, matching: find.byType(Transform))
          .first;
      expect(tester.widget<Transform>(translation).transform.storage[12], 0);
      await tester.pump(const Duration(milliseconds: 80));
      // The route itself can move during pop; the minibar's own transform must
      // remain at rest even in the intermediate route frames.
      expect(tester.widget<Transform>(translation).transform.storage[12], 0);
      await tester.pumpAndSettle();
      expect(find.text('Track 1'), findsOneWidget);
      expect(tester.getTopLeft(content), origin);
      expect(tester.hasRunningAnimations, isFalse);
    },
  );

  testWidgets(
    'clearing playback during a drag resets motion and skips action',
    (tester) async {
      await mount(tester);
      final content = find.byKey(const Key('moving-content'));
      final origin = tester.getTopLeft(content);
      final gesture = await tester.startGesture(tester.getCenter(content));
      await gesture.moveBy(const Offset(20, 0));
      await gesture.moveBy(const Offset(100, 0));
      await tester.pump();
      expect(tester.getTopLeft(content).dx, greaterThan(origin.dx));
      availability.value = false;
      await tester.pump();
      expect(tester.getTopLeft(content), origin);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(previous + next, 0);
      expect(tester.hasRunningAnimations, isFalse);
    },
  );
}
