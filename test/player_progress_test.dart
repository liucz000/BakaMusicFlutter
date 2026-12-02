import 'package:baka_music/player/player_progress.dart';
import 'package:baka_music/player/player_seek_slider.dart';
import 'package:baka_music/player/player_time_labels.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final retirement in ['duration', 'source', 'identity']) {
    testWidgets('held seek retires when $retirement changes', (tester) async {
      final first = ValueNotifier(const Duration(seconds: 10));
      final second = ValueNotifier(const Duration(seconds: 40));
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      var current = first;
      var identity = 'first';
      var duration = const Duration(seconds: 100);
      late StateSetter rebuild;
      final seeks = <Duration>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                rebuild = setState;
                return PlayerProgress(
                  position: current,
                  identity: identity,
                  duration: duration,
                  onSeek: seeks.add,
                );
              },
            ),
          ),
        ),
      );
      final rect = tester.getRect(find.byType(PlayerSeekSlider));
      final gesture = await tester.startGesture(rect.center);
      await gesture.moveTo(Offset(rect.left + rect.width * .8, rect.center.dy));
      await tester.pump();
      expect(
        tester
            .widget<PlayerTimeLabels>(find.byType(PlayerTimeLabels))
            .previewPositionMs,
        isNotNull,
      );
      rebuild(() {
        if (retirement == 'identity') {
          identity = 'second';
        } else if (retirement == 'source') {
          current = second;
        } else {
          duration = Duration.zero;
        }
      });
      await tester.pump();
      expect(
        tester
            .widget<PlayerTimeLabels>(find.byType(PlayerTimeLabels))
            .previewPositionMs,
        isNull,
      );
      expect(
        tester.widget<PlayerSeekSlider>(find.byType(PlayerSeekSlider)).value,
        retirement == 'source'
            ? .4
            : retirement == 'identity'
            ? .1
            : 0,
      );
      await gesture.up();
      await tester.pump();
      expect(seeks, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('drag previews stay local and seek only on release', (
    tester,
  ) async {
    final position = ValueNotifier(const Duration(seconds: 10));
    addTearDown(position.dispose);
    final seeks = <Duration>[];
    var parentBuilds = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              parentBuilds++;
              return PlayerProgress(
                position: position,
                duration: const Duration(seconds: 100),
                onSeek: seeks.add,
              );
            },
          ),
        ),
      ),
    );
    final initialBuilds = parentBuilds;
    final slider = find.byType(PlayerSeekSlider);
    final rect = tester.getRect(slider);
    final gesture = await tester.startGesture(
      Offset(rect.left + rect.width * .25, rect.center.dy),
    );
    await tester.pump();
    for (var i = 3; i <= 7; i++) {
      await gesture.moveTo(
        Offset(rect.left + rect.width * i / 10, rect.center.dy),
      );
      await tester.pump();
      expect(seeks, isEmpty);
      expect(parentBuilds, initialBuilds);
    }
    final preview = tester
        .widget<PlayerTimeLabels>(find.byType(PlayerTimeLabels))
        .previewPositionMs!;
    expect(preview, greaterThan(60000));
    position.value = const Duration(seconds: 11);
    await tester.pump();
    expect(
      tester.widget<PlayerSeekSlider>(slider).value,
      closeTo(preview / 100000, .001),
    );
    await gesture.up();
    await tester.pump();
    expect(seeks, [Duration(milliseconds: preview.round())]);
    expect(parentBuilds, initialBuilds);
    expect(tester.widget<PlayerSeekSlider>(slider).value, .11);
    expect(find.text('00:11'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    position.value = const Duration(seconds: 12);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'position ticks retain time labels and zero duration disables seek',
    (tester) async {
      final position = ValueNotifier(const Duration(milliseconds: 1100));
      addTearDown(position.dispose);
      final seeks = <Duration>[];
      Future<void> show(Duration duration) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerProgress(
              position: position,
              duration: duration,
              onSeek: seeks.add,
            ),
          ),
        ),
      );
      await show(const Duration(seconds: 100));
      final elapsed = tester.widget<Text>(find.text('00:01'));
      for (var ms = 1116; ms < 1500; ms += 16) {
        position.value = Duration(milliseconds: ms);
        await tester.pump();
        expect(tester.widget(find.text('00:01')), same(elapsed));
        expect(
          tester.widget<PlayerSeekSlider>(find.byType(PlayerSeekSlider)).value,
          closeTo(ms / 100000, .00001),
        );
      }
      await show(Duration.zero);
      final slider = tester.widget<PlayerSeekSlider>(
        find.byType(PlayerSeekSlider),
      );
      expect(slider.value, 0);
      expect(slider.onChanged, isNull);
      expect(slider.onChangeEnd, isNull);
      expect(find.text('00:00'), findsOneWidget);
      expect(seeks, isEmpty);
    },
  );
  testWidgets(
    'cancelled seek restores authoritative position without seeking',
    (tester) async {
      final position = ValueNotifier(const Duration(seconds: 10));
      addTearDown(position.dispose);
      final seeks = <Duration>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerProgress(
              position: position,
              duration: const Duration(seconds: 100),
              onSeek: seeks.add,
            ),
          ),
        ),
      );
      final slider = find.byType(PlayerSeekSlider);
      final rect = tester.getRect(slider);
      final gesture = await tester.startGesture(rect.center);
      await gesture.moveTo(Offset(rect.left + rect.width * .8, rect.center.dy));
      await tester.pump();
      expect(
        tester
            .widget<PlayerTimeLabels>(find.byType(PlayerTimeLabels))
            .previewPositionMs,
        isNotNull,
      );
      expect(find.text('00:10'), findsOneWidget);
      expect(find.text('01:40'), findsOneWidget);
      await gesture.cancel();
      await tester.pump();
      expect(seeks, isEmpty);
      expect(
        tester
            .widget<PlayerTimeLabels>(find.byType(PlayerTimeLabels))
            .previewPositionMs,
        isNull,
      );
      expect(tester.widget<PlayerSeekSlider>(slider).value, .1);
      expect(find.text('-01:30'), findsOneWidget);
    },
  );
}
