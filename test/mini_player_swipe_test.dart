import 'package:baka_music/widgets/mini_player_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  var previous = 0;
  var next = 0;
  var taps = 0;
  var controlTaps = 0;

  Future<void> mount(WidgetTester tester, {bool enabled = true}) async {
    previous = 0;
    next = 0;
    taps = 0;
    controlTaps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: PlayerTrackSwipeSurface(
              key: const Key('player'),
              enabled: enabled,
              onPrevious: () => previous++,
              onNext: () => next++,
              child: InkWell(
                onTap: () => taps++,
                child: SizedBox(
                  width: 320,
                  height: 72,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: IconButton(
                      tooltip: 'Playback control',
                      onPressed: () => controlTaps++,
                      icon: const Icon(Icons.play_arrow),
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

  testWidgets('left goes previous and right goes next once per swipe', (
    tester,
  ) async {
    await mount(tester);
    await tester.drag(find.byKey(const Key('player')), const Offset(-100, 0));
    expect(previous, 1);
    expect(next, 0);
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
    expect(previous, 1);
    expect(next, 0);
    expect(controlTaps, 0);
    expect(taps, 0);
  });
}
