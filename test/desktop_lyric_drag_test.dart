import 'package:baka_music/desktop_lyrics/desktop_lyric_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final expanded in [false, true]) {
    testWidgets(
      'slow drag moves ${expanded ? "expanded" : "compact"} overlay',
      (tester) async {
        tester.view.physicalSize = const Size(300, 60);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        const channel = MethodChannel('cc.baka.music/desktop_lyrics');
        final calls = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async {
            calls.add(call.method);
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );
        await tester.pumpWidget(const DesktopLyricOverlay());
        await tester.pump();
        if (expanded) {
          await tester.tap(find.text('BakaMusic'));
          await tester.pump();
          tester.view.physicalSize = const Size(300, 600);
          await tester.pump();
        }
        for (final delta in [
          const Offset(0, 1),
          const Offset(1, 0),
          const Offset(.4, 1),
        ]) {
          calls.clear();
          final gesture = await tester.startGesture(
            Offset(150, expanded ? 110 : 25),
          );
          for (var i = 0; i < 60; i++) {
            await gesture.moveBy(delta);
            await tester.pump(const Duration(milliseconds: 8));
          }
          await gesture.up();
          await tester.pump();
          expect(calls, contains('beginDrag'), reason: '$delta');
          expect(calls, contains('drag'), reason: '$delta');
          expect(calls.where((call) => call == 'endDrag'), hasLength(1));
        }
        calls.clear();
        final cancelled = await tester.startGesture(
          Offset(150, expanded ? 110 : 25),
        );
        await cancelled.moveBy(const Offset(0, 25));
        await tester.pump();
        expect(calls, contains('beginDrag'));
        await cancelled.cancel();
        await tester.pump();
        expect(calls.where((call) => call == 'endDrag'), hasLength(1));
        calls.clear();
        await tester.tapAt(Offset(150, expanded ? 110 : 25));
        await tester.pump();
        expect(calls, isNot(contains('beginDrag')));
        expect(calls, isNot(contains('endDrag')));
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
