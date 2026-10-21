import 'package:baka_music/widgets/mini_player_track_transition.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late ValueNotifier<int?> track;
  late ValueNotifier<bool> visible;
  late ValueNotifier<bool> animate;
  late ValueNotifier<bool> reducedMotion;

  Future<void> mount(WidgetTester tester, {bool reduced = false}) async {
    track = ValueNotifier(0);
    visible = ValueNotifier(true);
    animate = ValueNotifier(true);
    reducedMotion = ValueNotifier(reduced);
    addTearDown(() {
      track.dispose();
      visible.dispose();
      animate.dispose();
      reducedMotion.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: ListenableBuilder(
              listenable: Listenable.merge([
                track,
                visible,
                animate,
                reducedMotion,
              ]),
              builder: (context, _) => MediaQuery(
                data: MediaQueryData(disableAnimations: reducedMotion.value),
                child: TickerMode(
                  enabled: visible.value,
                  child: SizedBox(
                    width: 320,
                    child: Row(
                      children: [
                        Expanded(
                          child: MiniPlayerTrackTransition(
                            contentKey: track.value,
                            animate: animate.value,
                            child: SizedBox(
                              key: ValueKey('track-content-${track.value}'),
                              height: 56,
                              child: Text('Track ${track.value}'),
                            ),
                          ),
                        ),
                        const IconButton(
                          onPressed: null,
                          icon: Icon(Icons.pause),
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
    );
  }

  testWidgets('natural change slides and fades only the current song', (
    tester,
  ) async {
    await mount(tester);
    final control = find.byType(IconButton);
    final origin = tester.getTopLeft(control);
    final contentOrigin = tester.getTopLeft(
      find.byKey(const ValueKey('track-content-0')),
    );
    track.value = 1;
    await tester.pump();
    expect(find.text('Track 0'), findsNothing);
    expect(find.text('Track 1'), findsOneWidget);
    final content = find.byKey(const ValueKey('track-content-1'));
    expect(tester.getTopLeft(content), contentOrigin - const Offset(64, 0));
    var lastOffset = -65.0;
    var lastOpacity = .59;
    for (final step in [0, 40, 60, 40, 60, 19]) {
      await tester.pump(Duration(milliseconds: step));
      final position = tester.getTopLeft(content);
      final opacity = tester
          .widget<Opacity>(
            find.ancestor(of: content, matching: find.byType(Opacity)).first,
          )
          .opacity;
      final offset = position.dx - contentOrigin.dx;
      expect(offset, greaterThan(lastOffset));
      expect(offset, lessThan(0));
      expect(position.dy, contentOrigin.dy);
      expect(opacity, greaterThan(lastOpacity));
      expect(opacity, lessThan(1));
      expect(find.text('Track 0'), findsNothing);
      expect(tester.getTopLeft(control), origin);
      lastOffset = offset;
      lastOpacity = opacity;
    }
    await tester.pumpAndSettle();
    expect(find.text('Track 0'), findsNothing);
    expect(find.text('Track 1'), findsOneWidget);
    expect(tester.getTopLeft(content), contentOrigin);
    expect(tester.getTopLeft(control), origin);
  });

  testWidgets(
    'hidden updates and first frame back synchronize without motion',
    (tester) async {
      await mount(tester);
      visible.value = false;
      await tester.pump();
      track.value = 1;
      await tester.pump();
      visible.value = true;
      track.value = 2;
      await tester.pump();
      expect(find.text('Track 0'), findsNothing);
      expect(find.text('Track 1'), findsNothing);
      expect(find.text('Track 2'), findsOneWidget);
      expect(tester.hasRunningAnimations, isFalse);
      track.value = 3;
      await tester.pump();
      expect(find.text('Track 2'), findsNothing);
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pumpAndSettle();
    },
  );

  testWidgets('covering route cancels handover and return does not replay it', (
    tester,
  ) async {
    await mount(tester);
    track.value = 1;
    await tester.pump();
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push<void>(MaterialPageRoute(builder: (_) => const Scaffold()));
    await tester.pumpAndSettle();
    track.value = 2;
    await tester.pump();
    navigator.pop();
    await tester.pump();
    expect(find.text('Track 1'), findsNothing);
    expect(find.text('Track 2'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 80));
    expect(
      find.ancestor(of: find.text('Track 2'), matching: find.byType(Opacity)),
      findsNothing,
    );
    await tester.pumpAndSettle();
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('rapid changes resolve to latest song without replaying a tail', (
    tester,
  ) async {
    await mount(tester);
    track.value = 1;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    track.value = 2;
    await tester.pump();
    expect(find.text('Track 0'), findsNothing);
    expect(find.text('Track 1'), findsNothing);
    expect(find.text('Track 2'), findsOneWidget);
    expect(tester.hasRunningAnimations, isFalse);
    await tester.pumpAndSettle();
    expect(find.text('Track 1'), findsNothing);
  });

  testWidgets('swipe handover bypasses natural transition and interrupts it', (
    tester,
  ) async {
    await mount(tester);
    track.value = 1;
    await tester.pump();
    animate.value = false;
    await tester.pump();
    expect(find.text('Track 0'), findsNothing);
    track.value = 2;
    await tester.pump();
    expect(find.text('Track 1'), findsNothing);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('reduced motion skips transitions and stops an active one', (
    tester,
  ) async {
    await mount(tester, reduced: true);
    track.value = 1;
    await tester.pump();
    expect(find.text('Track 0'), findsNothing);
    expect(tester.hasRunningAnimations, isFalse);
    reducedMotion.value = false;
    await tester.pump();
    track.value = 2;
    await tester.pump();
    expect(find.text('Track 1'), findsNothing);
    expect(tester.hasRunningAnimations, isTrue);
    reducedMotion.value = true;
    await tester.pump();
    expect(find.text('Track 1'), findsNothing);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('empty playback and initial selection appear immediately', (
    tester,
  ) async {
    await mount(tester);
    track.value = null;
    await tester.pump();
    expect(find.text('Track 0'), findsNothing);
    track.value = 1;
    await tester.pump();
    expect(find.text('Track null'), findsNothing);
    expect(tester.hasRunningAnimations, isFalse);
    track.value = 2;
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}
