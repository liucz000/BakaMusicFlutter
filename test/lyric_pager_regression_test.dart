import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:baka_music/player/now_playing_layout.dart';
import 'package:baka_music/data/lyric/lyric_parser.dart';

void main() {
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
