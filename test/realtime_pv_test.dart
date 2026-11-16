import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/player/player_progress.dart';
import 'package:baka_music/player/realtime_pv_model.dart';
import 'package:baka_music/player/realtime_pv_orientation.dart';
import 'package:baka_music/player/realtime_pv_surface.dart';
import 'package:baka_music/player/realtime_pv_painter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _lines = [
  LyricLine(
    startTime: const Duration(seconds: 1),
    text: '夜空に咲く 花 🌸',
    translation: '在夜空中绽放的花',
    romanization: 'yozora ni saku hana',
    lineDuration: const Duration(seconds: 4),
    words: [
      LyricWord(
        startTime: const Duration(seconds: 1),
        duration: const Duration(seconds: 2),
        text: '夜空に咲く',
      ),
      LyricWord(
        startTime: const Duration(seconds: 3),
        duration: const Duration(seconds: 2),
        text: '花 🌸',
      ),
    ],
  ),
  LyricLine(
    startTime: const Duration(seconds: 6),
    text: 'We remember / the dawn',
    lineDuration: const Duration(seconds: 3),
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('cc.baka.music/screen'),
          (_) async => null,
        );
  });

  setUpAll(() async {
    const font = String.fromEnvironment('pv.qaFont');
    if (font.isNotEmpty) {
      await (FontLoader(
        'Roboto',
      )..addFont(File(font).readAsBytes().then(ByteData.sublistView))).load();
    }
    const icons = String.fromEnvironment('pv.qaIcons');
    if (icons.isNotEmpty) {
      await (FontLoader(
        'MaterialIcons',
      )..addFont(File(icons).readAsBytes().then(ByteData.sublistView))).load();
    }
  });

  test('native PV preserves word timing and deterministic seeks over FFI', () {
    final model = RealtimePvModel(
      lines: _lines,
      seed: 'fixture',
      duration: const Duration(seconds: 10),
    );
    final initial = model
        .frame(const Duration(seconds: 2), reduced: false)
        .toList();
    expect(initial[0], 0);
    expect(initial[RealtimePvModel.frameHeaderSize], 1);
    expect(model.cuts.first.glyphs.last.$2, _lines.first.text.length);
    model.frame(const Duration(seconds: 7), reduced: false);
    expect(model.frame(const Duration(seconds: 2), reduced: false), initial);
    expect(
      model.frame(const Duration(milliseconds: 5500), reduced: false).first,
      0,
    );
    for (final time in [4999, 5000, 5001, 5500, 5999]) {
      final frame = model.frame(Duration(milliseconds: time), reduced: false);
      expect(
        frame.first,
        0,
        reason: 'No title/black frame after the last timed word',
      );
      expect(frame[1], 1);
      expect(frame[6], inInclusiveRange(0, 1));
    }
    expect(model.frame(const Duration(seconds: 6), reduced: false).first, 1);
    final borrowed = model.frame(const Duration(seconds: 2), reduced: false);
    expect(
      identical(
        borrowed,
        model.frame(const Duration(seconds: 2), reduced: false),
      ),
      true,
    );
    for (final ms in [-1, 0, 1000, 2000, 5000, 5999, 6000, 9999, 1000]) {
      final at = Duration(milliseconds: ms);
      final primary = model.frame(at, reduced: false).first;
      final snapshot = borrowed.toList();
      expect(model.primaryAt(at), primary);
      expect(
        borrowed,
        snapshot,
        reason: 'Control ink lookup must not overwrite a painted frame',
      );
    }
    model.dispose();
    model.dispose();
    expect(() => model.frame(Duration.zero, reduced: true), throwsStateError);
    expect(() => model.primaryAt(Duration.zero), throwsStateError);
  });

  test(
    'stretch exit trails keep paragraph drawing bounded for a long line',
    () {
      final lines = [
        LyricLine(
          startTime: Duration.zero,
          text: 'ABCDEFGHIJKLMNOPQRSTUVWXYZ abcdefghijklmnopqrstuvwxyz',
          lineDuration: const Duration(seconds: 1),
        ),
        LyricLine(
          startTime: const Duration(seconds: 2),
          text: '1234',
          lineDuration: const Duration(seconds: 2),
        ),
      ];
      RealtimePvModel? selected;
      for (var seed = 0; seed < 1000; seed++) {
        final candidate = RealtimePvModel(
          lines: lines,
          seed: 'stretch-budget-$seed',
          duration: const Duration(seconds: 5),
        );
        if (candidate.cuts.first.exit == 5 && candidate.cuts.first.hold == 0) {
          selected = candidate;
          break;
        }
        candidate.dispose();
      }
      expect(selected, isNotNull);
      final model = selected!;
      addTearDown(model.dispose);
      final position = ValueNotifier(Duration.zero);
      addTearDown(position.dispose);
      final painter = RealtimePvPainter(
        model: model,
        position: position,
        title: 'Stretch regression',
        direction: TextDirection.ltr,
        reduced: false,
        translation: false,
        romanization: false,
      );
      addTearDown(painter.dispose);
      for (final ms in [1999, 2050, 2150, 2280, 2300, 2050]) {
        position.value = Duration(milliseconds: ms);
        final canvas = TestRecordingCanvas();
        painter.paint(canvas, const Size(844, 390));
        if (ms > 2000 && ms < 2300) {
          expect(
            model.frame(position.value, reduced: false)[model.stride + 60],
            1,
          );
        }
        final paragraphs = canvas.invocations
            .where((call) => call.invocation.memberName == #drawParagraph)
            .length;
        expect(paragraphs, greaterThan(0));
        expect(
          paragraphs,
          lessThan(40),
          reason: 'At $ms ms: no per-glyph trail replay',
        );
        expect(canvas.getSaveCount(), 0);
      }
    },
  );

  testWidgets(
    'geometry upload changes masked glyph motion while preserving word timing',
    (tester) async {
      RealtimePvModel? model;
      final lines = [
        LyricLine(
          startTime: Duration.zero,
          text: 'Wi',
          lineDuration: const Duration(seconds: 2),
          words: [
            LyricWord(
              startTime: Duration.zero,
              duration: const Duration(milliseconds: 500),
              text: 'W',
            ),
            LyricWord(
              startTime: const Duration(milliseconds: 500),
              duration: const Duration(milliseconds: 500),
              text: 'i',
            ),
          ],
        ),
      ];
      for (var seed = 0; seed < 1000; seed++) {
        final candidate = RealtimePvModel(
          lines: lines,
          seed: 'geometry-$seed',
          duration: const Duration(seconds: 3),
        );
        if (candidate.cuts.first.entrance == 14 &&
            candidate.cuts.first.hold == 0) {
          model = candidate;
          break;
        }
        candidate.dispose();
      }
      expect(model, isNotNull);
      final pv = model!;
      final geometry = <double>[
        100,
        300,
        120,
        -100,
        0,
        30,
        100,
        0,
        0,
        2,
        1,
        0,
        100,
        0,
        80,
        100,
        0,
        1,
        2,
        1,
        0,
      ];
      pv.setGeometry(0, geometry);
      final before = pv
          .frame(const Duration(milliseconds: 100), reduced: false)
          .toList();
      geometry[5] = 150;
      pv.setGeometry(0, geometry);
      final after = pv
          .frame(const Duration(milliseconds: 100), reduced: false)
          .toList();
      expect(
        after[pv.motionOffset],
        closeTo(before[pv.motionOffset] * 5, 1e-9),
      );
      expect(
        after[RealtimePvModel.frameHeaderSize],
        before[RealtimePvModel.frameHeaderSize],
      );
      final bad = geometry.toList()..[5] = double.nan;
      expect(() => pv.setGeometry(0, bad), throwsStateError);
      expect(
        pv.frame(const Duration(milliseconds: 100), reduced: false),
        after,
      );
      final reduced = pv.frame(
        const Duration(milliseconds: 100),
        reduced: true,
      );
      expect(
        reduced.sublist(
          pv.motionOffset,
          pv.motionOffset + RealtimePvModel.glyphMotionWidth,
        ),
        [0, 0, 1, 1, 0, 1, 0, 0, -1e9, 1e9, -1e9, 1e9, -1, 0],
      );
      pv.dispose();
    },
  );

  testWidgets(
    'shaped geometry handles newlines complex graphemes RTL and long fallback',
    (tester) async {
      for (final text in [
        'W👨‍👩‍👧\n中 e\u0301',
        'مرحبا بالعالم',
        'long text ' * 600,
      ]) {
        final model = RealtimePvModel(
          lines: [
            LyricLine(
              startTime: Duration.zero,
              text: text,
              lineDuration: const Duration(seconds: 3),
            ),
          ],
          seed: 'geometry',
          duration: const Duration(seconds: 4),
        );
        final position = ValueNotifier(const Duration(milliseconds: 110));
        final painter = RealtimePvPainter(
          model: model,
          position: position,
          title: 'geometry',
          direction: text.startsWith('م')
              ? TextDirection.rtl
              : TextDirection.ltr,
          reduced: false,
          translation: true,
          romanization: true,
          fontFamily: 'Roboto',
        );
        await tester.pumpWidget(
          MaterialApp(home: CustomPaint(painter: painter)),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        position.value = const Duration(seconds: 1);
        await tester.pump();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        painter.dispose();
        position.dispose();
        model.dispose();
      }
    },
  );

  testWidgets(
    'all native core recipes paint entry hold and outgoing replacement frames',
    (tester) async {
      final selected = <String, int>{};
      final lines = [
        LyricLine(
          startTime: Duration.zero,
          text: '夜空に咲く花',
          lineDuration: const Duration(seconds: 1),
        ),
        LyricLine(
          startTime: const Duration(seconds: 2),
          text: 'THE DAWN',
          lineDuration: const Duration(seconds: 2),
        ),
      ];
      for (var seed = 0; seed < 10000 && selected.length < 66; seed++) {
        final model = RealtimePvModel(
          lines: lines,
          seed: 'core-$seed',
          duration: const Duration(seconds: 5),
        );
        final cut = model.cuts.first;
        selected.putIfAbsent('enter-${cut.entrance}', () => seed);
        selected.putIfAbsent('hold-${cut.hold}', () => seed);
        selected.putIfAbsent('exit-${cut.exit}', () => seed);
        selected.putIfAbsent('camera-${cut.camera}', () => seed);
        model.dispose();
      }
      expect(selected.length, 66);
      for (final entry in selected.entries) {
        final model = RealtimePvModel(
          lines: lines,
          seed: 'core-${entry.value}',
          duration: const Duration(seconds: 5),
        );
        final position = ValueNotifier(
          Duration(
            milliseconds:
                entry.key.startsWith('enter') || entry.key.startsWith('camera')
                ? 110
                : entry.key.startsWith('hold')
                ? 1100
                : 2210,
          ),
        );
        final painter = RealtimePvPainter(
          model: model,
          position: position,
          title: entry.key,
          fontFamily: 'Roboto',
          direction: TextDirection.ltr,
          reduced: false,
          translation: true,
          romanization: true,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: RepaintBoundary(
              key: const ValueKey('core-qa'),
              child: CustomPaint(painter: painter),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull, reason: entry.key);
        final frame = model.frame(position.value, reduced: false);
        expect(frame.every((v) => v.isFinite), isTrue, reason: entry.key);
        if (entry.key.startsWith('enter-') && model.cuts.first.graphics) {
          expect(model.graphicsSize, greaterThan(0));
          expect(frame[model.graphicsOffset], 1, reason: entry.key);
          expect(
            frame[model.graphicsOffset + 1],
            greaterThan(0),
            reason: entry.key,
          );
        }
        if (entry.key.startsWith('exit') && model.cuts.first.exit != 0) {
          expect(frame[model.stride + 60], 1, reason: entry.key);
          expect(frame[0], 1, reason: 'Incoming content exists during exit');
        }
        const directory = String.fromEnvironment('pv.qaDirectory');
        if (directory.isNotEmpty) {
          await tester.runAsync(() async {
            final boundary = tester.renderObject<RenderRepaintBoundary>(
              find.byKey(const ValueKey('core-qa')),
            );
            final image = await boundary.toImage();
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            image.dispose();
            final file = File('$directory/${entry.key}.png');
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes!.buffer.asUint8List());
          });
        }
        await tester.pumpWidget(const SizedBox());
        painter.dispose();
        model.dispose();
        position.dispose();
      }
    },
  );

  testWidgets(
    'native morph paints shared and unmatched graphemes across seeks',
    (tester) async {
      final model = RealtimePvModel(
        lines: [
          LyricLine(
            startTime: Duration.zero,
            text: '夜空に咲く花',
            lineDuration: const Duration(seconds: 1),
          ),
          LyricLine(
            startTime: const Duration(seconds: 2),
            text: '花は夜空に舞う',
            lineDuration: const Duration(seconds: 2),
          ),
        ],
        seed: 'morph',
        duration: const Duration(seconds: 5),
      );
      final position = ValueNotifier(Duration.zero);
      final painter = RealtimePvPainter(
        model: model,
        position: position,
        title: 'Morph',
        fontFamily: 'Roboto',
        direction: TextDirection.ltr,
        reduced: false,
        translation: true,
        romanization: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: RepaintBoundary(
            key: const ValueKey('morph-qa'),
            child: CustomPaint(painter: painter),
          ),
        ),
      );
      for (final milliseconds in [
        0,
        100,
        700,
        1999,
        2000,
        2100,
        2210,
        2419,
        2420,
        1999,
        2210,
      ]) {
        position.value = Duration(milliseconds: milliseconds);
        await tester.pump();
        expect(tester.takeException(), isNull);
        const directory = String.fromEnvironment('pv.qaDirectory');
        if (directory.isNotEmpty) {
          await tester.runAsync(() async {
            final boundary = tester.renderObject<RenderRepaintBoundary>(
              find.byKey(const ValueKey('morph-qa')),
            );
            final image = await boundary.toImage();
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            image.dispose();
            final file = File('$directory/morph-$milliseconds.png');
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes!.buffer.asUint8List());
          });
        }
      }
      await tester.pumpWidget(const SizedBox());
      painter.dispose();
      model.dispose();
      position.dispose();
    },
  );

  testWidgets(
    'landscape scope orders rapid enter/leave and restores on dispose',
    (tester) async {
      final originalPlatform = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = originalPlatform);
      final calls = <List<dynamic>>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'SystemChrome.setPreferredOrientations') {
            calls.add(call.arguments as List<dynamic>);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.pumpWidget(const RealtimePvOrientation(child: SizedBox()));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(calls.first, [
        'DeviceOrientation.landscapeLeft',
        'DeviceOrientation.landscapeRight',
      ]);
      expect(calls.last, isEmpty);
      debugDefaultTargetPlatformOverride = originalPlatform;
    },
  );

  testWidgets(
    'PV controls, idle, pause and popup completion use the same session',
    (tester) async {
      tester.view.physicalSize = const Size(844, 390);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final position = ValueNotifier(const Duration(seconds: 2));
      addTearDown(position.dispose);
      final popup = Completer<void>();
      final screenRequests = <bool>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('cc.baka.music/screen'),
        (call) async {
          if (call.method == 'setKeepScreenOn') {
            screenRequests.add(call.arguments as bool);
          }
          return null;
        },
      );
      var plays = 0, next = 0, previous = 0, queues = 0;
      var playing = true;
      var showTranslation = true;
      Future<void> mount() => tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: RealtimePvSurface(
            lines: _lines,
            position: position,
            seed: 'fixture',
            title: 'Live PV',
            duration: const Duration(seconds: 10),
            playing: playing,
            translation: showTranslation,
            progressBuilder: (foreground) => PlayerProgress(
              labelColor: foreground.withValues(alpha: .65),
              position: position,
              duration: const Duration(seconds: 10),
              onSeek: (p) => position.value = p,
            ),
            onTogglePlay: () => plays++,
            onNext: () => next++,
            onPrevious: () => previous++,
            onSettings: () => popup.future,
            onQueue: () async {
              queues++;
            },
            onExit: () {},
            onRetryLyrics: () {},
          ),
        ),
      );
      await mount();
      RealtimePvPainter currentPainter() =>
          tester
                  .widget<CustomPaint>(
                    find.byKey(const ValueKey('realtime-pv-canvas')),
                  )
                  .painter!
              as RealtimePvPainter;
      final retainedPainter = currentPainter();
      expect(screenRequests.last, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(screenRequests.last, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(screenRequests.last, isTrue);
      await tester.tap(find.byTooltip('暂停'));
      await tester.tap(find.byTooltip('下一首'));
      await tester.tap(find.byTooltip('上一首'));
      await tester.tap(find.byTooltip('播放队列'));
      expect([plays, next, previous, queues], [1, 1, 1, 1]);
      await tester.tap(find.byTooltip('播放页设置'));
      await tester.pump(const Duration(seconds: 6));
      expect(
        tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
        1,
      );
      popup.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 6));
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
        0,
      );
      playing = false;
      await mount();
      await tester.pump();
      expect(screenRequests.last, isFalse);
      expect(
        tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
        1,
      );
      expect(
        identical(currentPainter(), retainedPainter),
        true,
        reason: 'Control and playback rebuilds must preserve shaped scenes',
      );
      showTranslation = false;
      await mount();
      expect(
        identical(currentPainter(), retainedPainter),
        false,
        reason: 'Actual rendering settings must update the painter',
      );
      position.value = const Duration(seconds: 7);
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final touchExploration in [false, true, null]) {
    testWidgets(
      'PV idle controls use Android touch exploration $touchExploration',
      (tester) async {
        final originalPlatform = debugDefaultTargetPlatformOverride;
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(
          () => debugDefaultTargetPlatformOverride = originalPlatform,
        );
        tester.view.physicalSize = const Size(844, 390);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final position = ValueNotifier(const Duration(seconds: 2));
        addTearDown(position.dispose);
        final popup = Completer<void>();
        MockStreamHandlerEventSink? events;
        var cancellations = 0;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel(
            'cc.baka.music/player_controls_accessibility_state',
          ),
          (call) async => call.method == 'isTouchExplorationEnabled'
              ? touchExploration
              : null,
        );
        tester.binding.defaultBinaryMessenger.setMockStreamHandler(
          const EventChannel('cc.baka.music/player_controls_accessibility'),
          MockStreamHandler.inline(
            onListen: (_, sink) {
              events = sink;
              sink.success(touchExploration);
            },
            onCancel: (_) => cancellations++,
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(844, 390),
                accessibleNavigation: true,
              ),
              child: RealtimePvSurface(
                lines: _lines,
                position: position,
                seed: 'accessibility-fixture',
                title: 'Live PV',
                duration: const Duration(seconds: 10),
                playing: true,
                progressBuilder: (_) => const SizedBox(height: 24),
                onTogglePlay: () {},
                onPrevious: () {},
                onNext: () {},
                onSettings: () => popup.future,
                onQueue: () async {},
                onExit: () {},
                onRetryLyrics: () {},
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        double opacity() => tester
            .widget<AnimatedOpacity>(find.byType(AnimatedOpacity))
            .opacity;
        for (var second = 1; second <= 4; second++) {
          position.value = Duration(seconds: second);
          await tester.pump(const Duration(seconds: 1));
          expect(opacity(), 1);
        }
        await tester.pump(const Duration(milliseconds: 1200));
        await tester.pump(const Duration(milliseconds: 200));
        expect(opacity(), touchExploration == false ? 0 : 1);
        if (touchExploration == false) {
          expect(
            find.byIcon(Icons.queue_music_rounded).hitTestable(),
            findsNothing,
          );
          events!.success(true);
          await tester.pump();
          await tester.pump(const Duration(seconds: 6));
          expect(opacity(), 1);
          await tester.tap(find.byIcon(Icons.tune_rounded));
          events!.success(false);
          await tester.pump();
          await tester.pump(const Duration(seconds: 6));
          expect(
            opacity(),
            1,
            reason: 'Native updates must not override a popup',
          );
          popup.complete();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 5200));
          await tester.pump(const Duration(milliseconds: 200));
          expect(opacity(), 0);
          await tester.tapAt(const Offset(420, 190));
          await tester.pump();
          expect(opacity(), 1, reason: 'A touch restores both control bars');
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        expect(cancellations, touchExploration == null ? 0 : 1);
        expect(tester.takeException(), isNull);
        debugDefaultTargetPlatformOverride = originalPlatform;
      },
    );
  }

  for (final size in [
    const Size(844, 390),
    const Size(390, 844),
    const Size(640, 240),
  ]) {
    testWidgets(
      'PV complete frame fits $size with large text and reduced motion',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final position = ValueNotifier(const Duration(seconds: 2));
        addTearDown(position.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: MediaQuery(
              data: MediaQueryData(
                size: size,
                disableAnimations: true,
                textScaler: const TextScaler.linear(2),
              ),
              child: RepaintBoundary(
                key: const ValueKey('pv-qa'),
                child: RealtimePvSurface(
                  lines: _lines,
                  position: position,
                  seed: 'fixture',
                  title: '夜空に咲く花 / LIVE PV',
                  duration: const Duration(seconds: 10),
                  playing: false,
                  progressBuilder: (foreground) => PlayerProgress(
                    labelColor: foreground.withValues(alpha: .65),
                    position: position,
                    duration: const Duration(seconds: 10),
                    onSeek: (value) => position.value = value,
                  ),
                  onTogglePlay: () {},
                  onNext: () {},
                  onPrevious: () {},
                  onSettings: () async {},
                  onQueue: () async {},
                  onExit: () {},
                  onRetryLyrics: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('realtime-pv-canvas')),
          findsOneWidget,
        );
        expect(find.text('歌词加载失败，点击重试'), findsNothing);
        expect(tester.takeException(), isNull);
        const directory = String.fromEnvironment('pv.qaDirectory');
        if (directory.isNotEmpty && size.width > size.height) {
          await tester.runAsync(() async {
            final boundary = tester.renderObject<RenderRepaintBoundary>(
              find.byKey(const ValueKey('pv-qa')),
            );
            final image = await boundary.toImage();
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            image.dispose();
            final file = File('$directory/pv-${size.width.toInt()}.png');
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes!.buffer.asUint8List());
          });
        }
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
