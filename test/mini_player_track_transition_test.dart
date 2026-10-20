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

  testWidgets('live handover overlaps songs and keeps controls fixed', (
    tester,
  ) async {
    await mount(tester);
    final control = find.byType(IconButton);
    final origin = tester.getTopLeft(control);
    track.value = 1;
    await tester.pump();
    expect(find.text('Track 0'), findsOneWidget);
    expect(find.text('Track 1'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
    final incoming = tester.widget<Opacity>(
      find
          .ancestor(of: find.text('Track 1'), matching: find.byType(Opacity))
          .first,
    );
    expect(incoming.opacity, inExclusiveRange(0, 1));
    expect(tester.getTopLeft(control), origin);
    final outgoingSemantics = tester.widget<ExcludeSemantics>(
      find
          .ancestor(
            of: find.text('Track 0'),
            matching: find.byType(ExcludeSemantics),
          )
          .first,
    );
    expect(outgoingSemantics.excluding, isTrue);
    await tester.pumpAndSettle();
    expect(find.text('Track 0'), findsNothing);
    expect(find.text('Track 1'), findsOneWidget);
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
      expect(find.text('Track 2'), findsOneWidget);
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

  testWidgets('rapid changes retain at most one outgoing song', (tester) async {
    await mount(tester);
    track.value = 1;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    track.value = 2;
    await tester.pump();
    expect(find.text('Track 0'), findsNothing);
    expect(find.text('Track 1'), findsOneWidget);
    expect(find.text('Track 2'), findsOneWidget);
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
    expect(find.text('Track 1'), findsOneWidget);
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
