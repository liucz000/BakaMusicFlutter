import 'dart:async';

import 'package:baka_music/lyric/lyric_clock.dart';
import 'package:baka_music/lyric/native_lyric_timeline.dart';
import 'package:baka_music/widgets/lyric_offset_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'native offset preserves negative lyric time and reverses audio seeks',
    () {
      expect(NativeLyricMath.offsetPosition(1000000, 600, false), 1600000);
      expect(NativeLyricMath.offsetPosition(100000, -600, false), -500000);
      expect(NativeLyricMath.offsetPosition(1000000, 600, true), 400000);
      expect(NativeLyricMath.offsetPosition(100000, 600, true), 0);
      expect(NativeLyricMath.offsetPosition(1000000, -600, true), 1600000);
    },
  );

  test(
    'offset updates paused lyrics without altering audio clock or accumulating',
    () {
      final offset = ValueNotifier(0);
      final clock = LyricClock();
      clock.bind(
        positionStream: const Stream.empty(),
        playingStream: const Stream.empty(),
        initialPosition: const Duration(seconds: 10),
        offsetMs: offset,
      );
      offset.value = 600;
      expect(clock.position.value, const Duration(seconds: 10));
      expect(clock.lyricPosition.value, const Duration(milliseconds: 10600));
      offset.value = -400;
      expect(clock.lyricPosition.value, const Duration(milliseconds: 9600));
      expect(
        clock.audioPositionForLyric(const Duration(seconds: 10)),
        const Duration(milliseconds: 10400),
      );
      offset.value = 0;
      expect(clock.lyricPosition.value, clock.position.value);
      clock.dispose();
      offset.dispose();
    },
  );

  for (final size in [const Size(320, 640), const Size(900, 400)]) {
    testWidgets('offset panel steps, resets, confirms and cancels at $size', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      int? result;
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    result = await showLyricOffsetSheet(
                      context,
                      initialOffsetMs: 0,
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('提前 0.2 秒'));
      await tester.pump();
      expect(find.text('提前 0.2 秒'), findsNWidgets(2));
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(result, 200);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('延后 0.2 秒'));
      await tester.pump();
      await tester.tap(find.byTooltip('重置'));
      await tester.pump();
      expect(find.text('正常'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(result, isNull);
      expect(tester.takeException(), isNull);
    });
  }
}
