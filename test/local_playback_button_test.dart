import 'dart:async';

import 'package:baka_music/features/local_music/local_playback_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'follows player state, debounces requests and recovers from failure',
    (tester) async {
      final playing = StreamController<bool>();
      addTearDown(playing.close);
      var calls = 0;
      var pending = Completer<void>();
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: Scaffold(
              body: LocalPlaybackButton(
                playing: playing.stream,
                initialPlaying: false,
                onToggle: () {
                  calls++;
                  return pending.future;
                },
              ),
            ),
          ),
        ),
      );
      expect(calls, 0);
      expect(find.text('播放'), findsOneWidget);
      await tester.tap(find.text('播放'));
      await tester.pump();
      expect(calls, 1);
      expect(
        tester.widget<MiuixTextButton>(find.byType(MiuixTextButton)).onPressed,
        isNull,
      );
      playing.add(true);
      pending.complete();
      await tester.pumpAndSettle();
      expect(find.text('暂停'), findsOneWidget);
      pending = Completer<void>();
      await tester.tap(find.text('暂停'));
      await tester.pump();
      expect(calls, 2);
      pending.completeError(StateError('private/path'));
      await tester.pumpAndSettle();
      expect(find.text('本地播放失败，请检查来源或重新扫描。'), findsOneWidget);
      expect(find.textContaining('private/path'), findsNothing);
      pending = Completer<void>();
      await tester.tap(find.text('暂停'));
      await tester.pump();
      playing.add(false);
      pending.complete();
      await tester.pumpAndSettle();
      expect(calls, 3);
      expect(find.text('播放'), findsOneWidget);
      expect(find.text('本地播放失败，请检查来源或重新扫描。'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('late completion after disposal is harmless', (tester) async {
    final pending = Completer<void>();
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: Scaffold(
            body: LocalPlaybackButton(
              playing: const Stream<bool>.empty(),
              initialPlaying: true,
              onToggle: () => pending.future,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('暂停'));
    await tester.pumpWidget(const SizedBox());
    pending.completeError(StateError('late'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
