import 'package:baka_music/data/lyric/lyric_line.dart';
// Requires cargo build -p baka-ffi --features native-lyric-renderer.
import 'package:baka_music/lyric/native_lyric_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('replacement retains visible pixels until its first frame', (
    tester,
  ) async {
    final position = ValueNotifier(Duration.zero);
    Widget view(String text) => MaterialApp(
      home: SizedBox(
        width: 320,
        child: NativeLyricText(
          line: LyricLine(startTime: Duration.zero, text: text),
          position: position,
          style: const TextStyle(fontSize: 28),
          dimColor: Colors.white,
          brightColor: Colors.white,
        ),
      ),
    );
    Future<void> decode() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump();
    }

    await tester.pumpWidget(view('First track'));
    await decode();
    final first = tester.widget<RawImage>(find.byType(RawImage)).image;
    expect(first, isNotNull);
    await tester.pumpWidget(view('Second track with different dimensions'));
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
    await decode();
    final second = tester.widget<RawImage>(find.byType(RawImage)).image;
    expect(second, isNotNull);
    expect(second, isNot(same(first)));

    // A superseded asynchronous decode must never replace the newest scene.
    for (var i = 0; i < 10; i++) {
      await tester.pumpWidget(view('Rapid track $i'));
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
    }
    await decode();
    await decode();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await decode();
    position.dispose();
    expect(tester.takeException(), isNull);
  });
}
