import 'dart:async';

import 'package:baka_music/desktop_lyrics/desktop_lyric_overlay.dart';
import 'package:baka_music/desktop_lyrics/desktop_lyric_settings.dart';
import 'package:baka_music/lyric/karaoke_text.dart';
import 'package:baka_music/lyric/lyric_interlude_dots.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('cc.baka.music/desktop_lyrics');
const _document = {
  'title': 'Waiting song',
  'status': '',
  'lines': [
    {'time': 5.0, 'duration': 1.0, 'lrc': 'First'},
    {'time': 5.0, 'duration': 1.0, 'lrc': 'Background', 'isBG': true},
    {'time': 14.0, 'duration': 1.0, 'lrc': 'Second', 'isDuet': true},
  ],
};

Future<void> _send(
  WidgetTester tester,
  String method,
  Map<String, dynamic> data,
) async {
  final done = Completer<void>();
  tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    _channel.name,
    const StandardMethodCodec().encodeMethodCall(MethodCall(method, data)),
    (_) => done.complete(),
  );
  await done.future;
  await tester.pump();
  await tester.pump();
}

Future<void> _snapshot(
  WidgetTester tester,
  double milliseconds, {
  double speed = 0,
  int offset = 0,
}) => _send(tester, 'snapshot', {
  'position': milliseconds,
  'duration': 30000.0,
  'speed': speed,
  'playing': speed > 0,
  'lyricOffsetMs': offset,
});

Finder _window() => find
    .byWidgetPredicate(
      (widget) => widget is Container && widget.decoration is BoxDecoration,
    )
    .first;

Finder _lyric(String text) => find.byWidgetPredicate(
  (widget) => widget is KaraokeText && widget.line.text == text,
);

void main() {
  Future<List<MethodCall>> mount(
    WidgetTester tester, {
    bool reduced = false,
    double scale = 1,
    double width = 400,
  }) async {
    tester.view.physicalSize = Size(width, 650);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _channel,
        null,
      ),
    );
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(
          size: Size(width, 650),
          textScaler: TextScaler.linear(scale),
          disableAnimations: reduced,
        ),
        child: const DesktopLyricOverlay(),
      ),
    );
    await tester.pump();
    await _send(tester, 'viewport', {'width': width});
    await _send(tester, 'settings', const DesktopLyricSettings().toMap());
    await _send(tester, 'document', _document);
    return calls;
  }

  testWidgets(
    'waiting replaces old vocals without resizing or losing concurrent voices',
    (tester) async {
      final calls = await mount(tester);
      final dots = find.byType(LyricInterludeDots);
      expect(dots, findsOneWidget);
      await _snapshot(tester, 2000);
      final window = tester.getRect(_window());
      final resizeCount = calls.where((call) => call.method == 'resize').length;
      expect(
        tester.widget<LyricInterludeDots>(dots).alignment,
        TextAlign.center,
      );
      expect(
        tester.widget<LyricInterludeDots>(dots).color,
        const Color(0xFF8CE9FF),
      );
      expect(find.byType(KaraokeText), findsNothing);
      await _snapshot(tester, 5300);
      expect(dots, findsNothing);
      expect(_lyric('First'), findsOneWidget);
      expect(_lyric('Background'), findsOneWidget);
      await _snapshot(tester, 7000);
      expect(dots, findsOneWidget);
      expect(find.byType(KaraokeText), findsNothing);
      expect(tester.widget<LyricInterludeDots>(dots).interval.nextLine, 2);
      await _snapshot(tester, 13760);
      expect(dots, findsNothing);
      expect(_lyric('First'), findsNothing);
      expect(_lyric('Background'), findsNothing);
      expect(_lyric('Second'), findsOneWidget);
      await _snapshot(tester, 14000);
      expect(dots, findsNothing);
      expect(_lyric('Second'), findsOneWidget);
      await _snapshot(tester, 16000);
      expect(dots, findsNothing);
      expect(_lyric('Second'), findsOneWidget);
      await _snapshot(tester, 7000);
      expect(dots, findsOneWidget);
      await _snapshot(tester, 5000);
      expect(dots, findsNothing);
      expect(_lyric('First'), findsOneWidget);
      expect(tester.getRect(_window()), window);
      expect(
        calls.where((call) => call.method == 'resize').length,
        resizeCount,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('waiting hands off to the next voices on every exit frame', (
    tester,
  ) async {
    await mount(tester);
    await _send(tester, 'document', {
      'lines': [
        {'time': 0.0, 'duration': 1.0, 'lrc': 'A'},
        {'time': 8.0, 'duration': 1.0, 'lrc': 'B'},
        {'time': 8.0, 'duration': 1.0, 'lrc': 'B backing', 'isBG': true},
      ],
    });
    await _snapshot(tester, 500);
    expect(_lyric('A'), findsOneWidget);
    await _snapshot(tester, 2000);
    expect(find.byType(LyricInterludeDots), findsOneWidget);
    for (var position = 7700; position <= 8050; position += 10) {
      await _snapshot(tester, position.toDouble());
      expect(_lyric('A'), findsNothing, reason: 'position=$position');
      if (position < 7730) {
        expect(find.byType(LyricInterludeDots), findsOneWidget);
      } else {
        expect(find.byType(LyricInterludeDots), findsNothing);
        expect(_lyric('B'), findsOneWidget);
        expect(_lyric('B backing'), findsOneWidget);
      }
    }
    // Re-entering the gap and seeking back must not retain the preview.
    await _snapshot(tester, 2000);
    expect(find.byType(LyricInterludeDots), findsOneWidget);
    await _snapshot(tester, 7800);
    expect(_lyric('B'), findsOneWidget);
    await _snapshot(tester, 500);
    expect(_lyric('A'), findsOneWidget);
    expect(_lyric('B'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'paused waiting freezes and normal snapshots retain the native phase',
    (tester) async {
      await mount(tester);
      await _snapshot(tester, 2000);
      final interval = tester
          .widget<LyricInterludeDots>(find.byType(LyricInterludeDots))
          .interval;
      await _snapshot(tester, 3000);
      final dot = find.byKey(const ValueKey('interlude-dot-2'));
      final opacity = tester.widget<Opacity>(dot).opacity;
      final rect = tester.getRect(dot);
      expect(
        tester
            .widget<LyricInterludeDots>(find.byType(LyricInterludeDots))
            .interval,
        interval,
      );
      await tester.pump(const Duration(seconds: 2));
      expect(tester.widget<Opacity>(dot).opacity, opacity);
      expect(tester.getRect(dot), rect);
      expect(tester.binding.transientCallbackCount, 0);
      await _snapshot(tester, 3750);
      expect(tester.widget<Opacity>(dot).opacity, isNot(opacity));
      await _snapshot(tester, 3800, speed: 1);
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      await _snapshot(tester, 3900);
      expect(tester.binding.transientCallbackCount, 0);
      final pausedOpacity = tester.widget<Opacity>(dot).opacity;
      await tester.pump(const Duration(seconds: 1));
      expect(tester.widget<Opacity>(dot).opacity, pausedOpacity);
      await _snapshot(tester, 5000);
      expect(find.byType(LyricInterludeDots), findsNothing);
      await _snapshot(tester, 4000, offset: 1500);
      expect(find.byType(LyricInterludeDots), findsNothing);
      expect(_lyric('First'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'waiting keeps color updates, expanded controls and drag gestures',
    (tester) async {
      final calls = await mount(tester);
      await _snapshot(tester, 2000);
      await _send(
        tester,
        'settings',
        const DesktopLyricSettings(
          color: 0xFFFFAA33,
          wordByWord: false,
        ).toMap(),
      );
      final dots = find.byType(LyricInterludeDots);
      expect(
        tester.widget<LyricInterludeDots>(dots).color,
        const Color(0xFFFFAA33),
      );
      await tester.tapAt(tester.getCenter(dots));
      await tester.pump();
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
      expect(dots, findsOneWidget);
      await tester.tap(find.byIcon(Icons.play_arrow_rounded));
      await tester.pump();
      expect(calls.any((call) => call.method == 'playPause'), isTrue);
      final gesture = await tester.startGesture(tester.getCenter(dots));
      await gesture.moveBy(const Offset(30, 0));
      await tester.pump();
      await gesture.up();
      expect(calls.any((call) => call.method == 'beginDrag'), isTrue);
      expect(calls.any((call) => call.method == 'endDrag'), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'short gaps and active overlapping background vocals never become waiting',
    (tester) async {
      await mount(tester);
      await _send(tester, 'document', {
        'lines': [
          {'time': 0.0, 'duration': 1.0, 'lrc': 'Short first'},
          {'time': 4.0, 'duration': 1.0, 'lrc': 'Short next'},
        ],
      });
      await _snapshot(tester, 2000);
      expect(find.byType(LyricInterludeDots), findsNothing);
      expect(_lyric('Short first'), findsOneWidget);
      await _send(tester, 'document', {
        'lines': [
          {'time': 0.0, 'duration': 10.0, 'lrc': 'Long lead'},
          {'time': 0.0, 'duration': 12.0, 'lrc': 'Long backing', 'isBG': true},
          {'time': 2.0, 'duration': 1.0, 'lrc': 'Short duet', 'isDuet': true},
          {'time': 20.0, 'duration': 1.0, 'lrc': 'Next lead'},
        ],
      });
      for (final position in [5000.0, 11000.0]) {
        await _snapshot(tester, position);
        expect(find.byType(LyricInterludeDots), findsNothing);
        expect(_lyric('Long backing'), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('replacement and empty documents drop old waiting state', (
    tester,
  ) async {
    await mount(tester);
    await _snapshot(tester, 2000);
    expect(find.byType(LyricInterludeDots), findsOneWidget);
    await _send(tester, 'document', {
      'lines': [
        {'time': 0.0, 'duration': 10.0, 'lrc': 'Replacement'},
      ],
    });
    expect(find.byType(LyricInterludeDots), findsNothing);
    expect(_lyric('Replacement'), findsOneWidget);
    await _send(tester, 'document', {
      'title': 'Empty song',
      'status': 'No lyrics',
      'lines': [],
    });
    expect(find.byType(LyricInterludeDots), findsNothing);
    expect(find.text('Empty song'), findsOneWidget);
    expect(find.text('No lyrics'), findsOneWidget);
    expect(find.byType(KaraokeText), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final fontSize in [8.0, 44.0]) {
    testWidgets(
      'centered reduced-motion dots fit narrow scaled window font=$fontSize',
      (tester) async {
        await mount(tester, reduced: true, scale: 2, width: 150);
        await _send(
          tester,
          'settings',
          DesktopLyricSettings(fontSize: fontSize).toMap(),
        );
        await _snapshot(tester, 2000);
        final dots = find.byType(LyricInterludeDots);
        expect(MediaQuery.disableAnimationsOf(tester.element(dots)), isTrue);
        final window = tester.getRect(_window());
        for (var index = 0; index < 3; index++) {
          final rect = tester.getRect(
            find.byKey(ValueKey('interlude-dot-$index')),
          );
          expect(window.contains(rect.topLeft), isTrue);
          expect(window.contains(rect.bottomRight), isTrue);
        }
        final first = tester.getCenter(
          find.byKey(const ValueKey('interlude-dot-0')),
        );
        final last = tester.getCenter(
          find.byKey(const ValueKey('interlude-dot-2')),
        );
        expect((first.dx + last.dx) / 2, closeTo(window.center.dx, .01));
        expect(tester.binding.transientCallbackCount, 0);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
