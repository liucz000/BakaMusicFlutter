import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:baka_music/player/now_playing_layout.dart';
import 'package:baka_music/data/lyric/lyric_parser.dart';
import 'package:baka_music/lyric/lyric_clock.dart';

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'only fully hidden lyrics sleep through cancelled swipes: $platform $brightness',
        (tester) async {
          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final clock = LyricClock();
          addTearDown(clock.dispose);
          var shown = false;
          late StateSetter update;
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(platform: platform, brightness: brightness),
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (context, setState) {
                    update = setState;
                    return NowPlayingLayout(
                      coverBuilder: (_) => const Text('cover'),
                      songInfo: const Text('song'),
                      transport: const SizedBox(height: 20),
                      actions: const SizedBox.shrink(),
                      showLyrics: shown,
                      onPageChanged: (v) => setState(() => shown = v),
                      onLyricsVisibilityChanged: clock.setLyricsVisible,
                      lyrics: _TickingLyricsProbe(clock: clock),
                    );
                  },
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final probe = find.byType(_TickingLyricsProbe, skipOffstage: false);
          final state = tester.state<_TickingLyricsProbeState>(probe);
          expect(clock.lyricsVisible, isFalse);
          final sleepingTicks = state.ticks;
          clock.position.value = const Duration(seconds: 20);
          await tester.pump(const Duration(seconds: 1));
          expect(state.ticks, sleepingTicks);
          expect(clock.lyricPosition.value, Duration.zero);

          final pager = find.byType(PageView);
          final controller = tester.widget<PageView>(pager).controller!;
          final gesture = await tester.startGesture(tester.getCenter(pager));
          await gesture.moveBy(const Offset(-25, 0));
          await gesture.moveBy(const Offset(-30, 0));
          await tester.pump(const Duration(milliseconds: 16));
          expect(controller.page, inExclusiveRange(0, .5));
          expect(shown, isFalse);
          expect(clock.lyricsVisible, isTrue);
          expect(clock.lyricPosition.value, const Duration(seconds: 20));
          expect(state.paintedPositions.last, const Duration(seconds: 20));
          await tester.pump(const Duration(milliseconds: 16));
          expect(state.ticks, greaterThan(sleepingTicks));
          // Cancel back to the cover. No halfway/onPageChanged-based early mute.
          await gesture.moveBy(const Offset(20, 0));
          await tester.pump(const Duration(milliseconds: 16));
          expect(clock.lyricsVisible, isTrue);
          await gesture.up();
          for (var i = 0; i < 30; i++) {
            await tester.pump(const Duration(milliseconds: 50));
            if (controller.page! > 0) expect(clock.lyricsVisible, isTrue);
          }
          expect(controller.page, 0);
          expect(clock.lyricsVisible, isFalse);
          final cancelledTicks = state.ticks;
          await tester.pump(const Duration(seconds: 1));
          expect(state.ticks, cancelledTicks);

          // Programmatic reveal also synchronizes before the first exposed pixels.
          clock.position.value = const Duration(seconds: 35);
          update(() => shown = true);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 16));
          await tester.pump(const Duration(milliseconds: 16));
          expect(controller.page, greaterThan(0));
          expect(clock.lyricsVisible, isTrue);
          expect(state.paintedPositions.last, const Duration(seconds: 35));
          await tester.pump(const Duration(milliseconds: 400));
          expect(controller.page, 1);
          update(() => shown = false);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 16));
          await tester.pump(const Duration(milliseconds: 240));
          if (controller.page! > 0) expect(clock.lyricsVisible, isTrue);
          await tester.pump(const Duration(milliseconds: 200));
          expect(clock.lyricsVisible, isFalse);
          expect(tester.state(probe), same(state));
          await tester.pumpWidget(const SizedBox());
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  test('mixed formats, repeated tags, parentheses and offsets retain text', () {
    final lines = LyricParser.parseAuto(
      '[00:00.00][00:01.00]intro\n'
      '[2000,1000](2000,1000,0)hello (world)\n'
      '[3000,1000]plain timed line\n'
      '[4000,1000]Q(4000,1000,0)\n'
      '[5000,1000]<0,1000,0>K',
    );
    expect(lines.map((l) => l.text), [
      'intro',
      'intro',
      'hello (world)',
      'plain timed line',
      'Q',
      'K',
    ]);
    expect(lines[4].words!.single.startTime.inMilliseconds, 4000);
    final offset = LyricParser.parseAuto(
      '[offset:1000]\n[00:02.00]line',
      translation: '[00:02.00]translated',
    );
    expect(offset.single.translation, 'translated');
    expect(offset.single.startTime.inMilliseconds, 1000);
  });
  testWidgets('external page selection switches from cover without a swipe', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var shown = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                IconButton(
                  key: const ValueKey('lyrics-toggle'),
                  icon: const Icon(Icons.swap_horiz),
                  onPressed: () => setState(() => shown = !shown),
                ),
                Expanded(
                  child: NowPlayingLayout(
                    coverBuilder: (_) => const Text('cover'),
                    songInfo: const Text('song'),
                    transport: const SizedBox(height: 20),
                    actions: const SizedBox.shrink(),
                    showLyrics: shown,
                    onPageChanged: (v) => setState(() => shown = v),
                    lyrics: const Center(child: Text('lyrics')),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('cover'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('lyrics-toggle')));
    await tester.pump();
    expect(shown, isTrue);
    await tester.pumpAndSettle();
    expect(find.text('lyrics'), findsOneWidget);
    expect(tester.widget<PageView>(find.byType(PageView)).controller!.page, 1);
    await tester.tap(find.byKey(const ValueKey('lyrics-toggle')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(find.byKey(const ValueKey('lyrics-toggle')));
    await tester.pumpAndSettle();
    expect(tester.widget<PageView>(find.byType(PageView)).controller!.page, 1);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'horizontal swipe and button retain mounted lyrics and scroll offset',
    (tester) async {
      tester.view.physicalSize = const Size(390, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final scroll = ScrollController();
      var shown = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => NowPlayingLayout(
                coverBuilder: (_) => const Text('cover'),
                songInfo: const Text('song'),
                transport: const SizedBox(height: 30),
                actions: TextButton(
                  onPressed: () => setState(() => shown = !shown),
                  child: const Text('toggle'),
                ),
                showLyrics: shown,
                onPageChanged: (value) => setState(() => shown = value),
                lyrics: ListView.builder(
                  controller: scroll,
                  itemExtent: 50,
                  itemCount: 100,
                  itemBuilder: (_, i) => Text('line $i'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.drag(find.byType(PageView), const Offset(-330, 0));
      await tester.pumpAndSettle();
      expect(shown, isTrue);
      scroll.jumpTo(1200);
      await tester.pump();
      await tester.tap(find.text('toggle'));
      await tester.pumpAndSettle();
      expect(shown, isFalse);
      expect(scroll.hasClients, isTrue);
      expect(scroll.offset, 1200);
      await tester.drag(find.byType(PageView), const Offset(-330, 0));
      await tester.pumpAndSettle();
      expect(scroll.offset, 1200);
      await tester.pumpWidget(const SizedBox());
      scroll.dispose();
    },
  );

  testWidgets(
    'rotation retains lyric state and split mode ignores narrow page choice',
    (tester) async {
      addTearDown(tester.view.reset);
      Future<void> mount(Size size, bool shown) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: NowPlayingLayout(
                coverBuilder: (size) => SizedBox.square(dimension: size),
                songInfo: const Text('song'),
                transport: const SizedBox(height: 100),
                actions: const SizedBox(height: 48),
                showLyrics: shown,
                lyrics: const _RetainedLyricsProbe(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await mount(const Size(390, 844), true);
      final probe = find.byType(_RetainedLyricsProbe, skipOffstage: false);
      final state = tester.state<_RetainedLyricsProbeState>(probe);
      state.scroll.jumpTo(1200);
      await tester.pump();
      for (var i = 0; i < 3; i++) {
        for (final entry in [
          (const Size(667, 375), true),
          (const Size(844, 390), false),
          (const Size(390, 320), false),
          (const Size(390, 844), true),
          (const Size(1200, 2000), false),
          (const Size(2000, 1200), false),
          (const Size(1200, 2000), true),
          (const Size(1200, 1200), true),
        ]) {
          await mount(entry.$1, entry.$2);
          expect(tester.state(probe), same(state));
          expect(state.scroll.hasClients, isTrue);
          expect(state.scroll.offset, 1200);
          if (entry.$1.width > entry.$1.height &&
              entry.$1.width >= NowPlayingLayout.splitMinWidth) {
            expect(find.byType(PageView), findsNothing);
            expect(find.byType(ListView).hitTestable(), findsOneWidget);
          } else {
            expect(find.byType(PageView), findsOneWidget);
            expect(
              tester.widget<PageView>(find.byType(PageView)).controller!.page,
              entry.$2 ? 1 : 0,
            );
          }
        }
      }
      await tester.pumpWidget(const SizedBox());
    },
  );
}

class _TickingLyricsProbe extends StatefulWidget {
  const _TickingLyricsProbe({required this.clock});
  final LyricClock clock;

  @override
  State<_TickingLyricsProbe> createState() => _TickingLyricsProbeState();
}

class _TickingLyricsProbeState extends State<_TickingLyricsProbe>
    with SingleTickerProviderStateMixin {
  late final ticker = createTicker((_) => ticks++)..start();
  int ticks = 0;
  final paintedPositions = <Duration>[];

  @override
  void initState() {
    super.initState();
    ticker;
  }

  @override
  void dispose() {
    ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _PositionPainter(widget.clock, paintedPositions),
    child: const SizedBox.expand(),
  );
}

class _PositionPainter extends CustomPainter {
  _PositionPainter(this.clock, this.positions)
    : super(repaint: clock.lyricPosition);
  final LyricClock clock;
  final List<Duration> positions;
  @override
  void paint(Canvas canvas, Size size) {
    positions.add(clock.lyricPosition.value);
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.blue);
  }

  @override
  bool shouldRepaint(covariant _PositionPainter oldDelegate) => true;
}

class _RetainedLyricsProbe extends StatefulWidget {
  const _RetainedLyricsProbe();

  @override
  State<_RetainedLyricsProbe> createState() => _RetainedLyricsProbeState();
}

class _RetainedLyricsProbeState extends State<_RetainedLyricsProbe> {
  final scroll = ScrollController();

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListView.builder(
    controller: scroll,
    itemExtent: 50,
    itemCount: 100,
    itemBuilder: (_, i) => Text('line $i'),
  );
}
