import 'package:baka_music/player/player_time_labels.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('hour labels do not wrap minutes or lose hours', (tester) async {
    final position = ValueNotifier(
      const Duration(hours: 1, minutes: 4, seconds: 29),
    );
    addTearDown(position.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerTimeLabels(
          position: position,
          duration: const Duration(hours: 3),
        ),
      ),
    );
    expect(find.text('1:04:29'), findsOneWidget);
    expect(find.text('-1:55:31'), findsOneWidget);
    position.value = const Duration(minutes: 59, seconds: 59);
    await tester.pump();
    expect(find.text('59:59'), findsOneWidget);
    expect(find.text('-2:00:01'), findsOneWidget);
  });

  testWidgets(
    'subsecond ticks retain text widgets until displayed time changes',
    (tester) async {
      final position = ValueNotifier(const Duration(milliseconds: 1100));
      addTearDown(position.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerTimeLabels(
            position: position,
            duration: const Duration(minutes: 3),
          ),
        ),
      );
      final elapsed = tester.widget<Text>(find.text('00:01'));
      final remaining = tester.widget<Text>(find.text('-02:58'));
      for (var ms = 1116; ms < 2000; ms += 16) {
        position.value = Duration(milliseconds: ms);
        await tester.pump();
        expect(tester.widget(find.text('00:01')), same(elapsed));
        expect(tester.widget(find.text('-02:58')), same(remaining));
      }
      position.value = const Duration(seconds: 2);
      await tester.pump();
      expect(find.text('00:02'), findsOneWidget);
      // Remaining seconds follow the old floor semantics, not rounded elapsed.
      position.value = const Duration(milliseconds: 2001);
      await tester.pump();
      expect(find.text('-02:57'), findsOneWidget);
      position.value = const Duration(milliseconds: 500);
      await tester.pump();
      expect(find.text('00:00'), findsOneWidget);
      expect(find.text('-02:59'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'preview, duration changes and source replacement update immediately',
    (tester) async {
      final first = ValueNotifier(const Duration(seconds: 10));
      final second = ValueNotifier(const Duration(seconds: 42));
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      Future<void> show(
        ValueNotifier<Duration> position, {
        double? preview,
        Duration duration = const Duration(minutes: 3),
      }) => tester.pumpWidget(
        MaterialApp(
          home: PlayerTimeLabels(
            position: position,
            duration: duration,
            previewPositionMs: preview,
          ),
        ),
      );
      await show(first, preview: 30500);
      expect(find.text('00:10'), findsOneWidget);
      expect(find.text('00:30'), findsOneWidget);
      expect(find.text('03:00'), findsOneWidget);
      expect(find.text('-02:29'), findsNothing);
      for (final label in tester.widgetList<Text>(find.byType(Text))) {
        expect(label.style?.fontSize, 14);
      }
      final displayed = {
        for (final text in ['00:10', '00:30', '03:00'])
          text: tester.widget<Text>(find.text(text)),
      };
      for (var ms = 10016; ms < 11000; ms += 16) {
        first.value = Duration(milliseconds: ms);
        await tester.pump();
        for (final entry in displayed.entries) {
          expect(tester.widget(find.text(entry.key)), same(entry.value));
        }
      }
      first.value = const Duration(seconds: 20);
      await tester.pump();
      expect(find.text('00:30'), findsOneWidget);
      expect(find.text('00:20'), findsOneWidget);
      await show(first);
      expect(find.text('00:20'), findsOneWidget);
      await show(first, duration: const Duration(seconds: 25));
      expect(find.text('-00:05'), findsOneWidget);
      await show(first, preview: 300000);
      expect(find.text('00:20'), findsOneWidget);
      expect(find.text('03:00'), findsNWidgets(2));
      expect(find.text('-00:00'), findsNothing);
      await show(second);
      expect(find.text('00:42'), findsOneWidget);
      first.value = const Duration(seconds: 60);
      await tester.pump();
      expect(find.text('00:42'), findsOneWidget);
      await show(second, duration: Duration.zero);
      expect(find.text('00:00'), findsOneWidget);
      expect(find.text('-00:00'), findsOneWidget);
      await show(second, preview: -100, duration: Duration.zero);
      expect(find.text('00:00'), findsNWidgets(3));
      expect(find.text('-00:00'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      first.value = const Duration(seconds: 1);
      second.value = const Duration(seconds: 1);
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );
}
