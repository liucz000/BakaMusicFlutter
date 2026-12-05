import 'package:baka_music/player/now_playing_layout.dart';
import 'package:baka_music/widgets/track_artwork.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('player split uses pre-IME safe window and local width budget', () {
    const portrait = MediaQueryData(
      size: Size(1200, 2000),
      viewInsets: EdgeInsets.only(bottom: 1000),
    );
    expect(NowPlayingLayout.usesSplit(portrait), isFalse);
    const landscape = MediaQueryData(size: Size(2000, 1200));
    expect(NowPlayingLayout.usesSplit(landscape), isTrue);
    expect(NowPlayingLayout.usesSplit(landscape, availableWidth: 500), isFalse);
    expect(
      NowPlayingLayout.usesSplit(
        const MediaQueryData(
          size: Size(640, 600),
          viewPadding: EdgeInsets.symmetric(horizontal: 40),
        ),
      ),
      isFalse,
    );
  });

  for (final ratio in [1.0, 1.5, 2.0]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        '1200x2000 tablet DPR=$ratio $brightness keeps portrait pager',
        (tester) async {
          tester.view.physicalSize = const Size(1200, 2000);
          tester.view.devicePixelRatio = ratio;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(brightness: brightness),
              home: Scaffold(
                body: NowPlayingLayout(
                  coverBuilder: (_) => const Text('cover'),
                  songInfo: const Text('song'),
                  transport: const SizedBox(height: 100),
                  actions: const SizedBox(height: 48),
                  lyrics: const Text('lyrics'),
                  showLyrics: false,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byType(PageView), findsOneWidget);
          expect(
            tester.widget<PageView>(find.byType(PageView)).controller!.page,
            0,
          );
          // Keyboard resizing must not turn a portrait window into split mode.
          tester.view.viewInsets = FakeViewPadding(bottom: 1000);
          await tester.pumpAndSettle();
          expect(find.byType(PageView), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final size in [
    const Size(320, 320),
    const Size(320, 480),
    const Size(390, 760),
    const Size(568, 320),
    const Size(667, 375),
    const Size(844, 390),
    const Size(900, 600),
    const Size(1280, 720),
    const Size(600, 1000),
    const Size(800, 1280),
    const Size(1200, 2000),
    const Size(2000, 1200),
    const Size(1200, 1200),
  ]) {
    for (final immersive in [false, true]) {
      for (final lyrics in [false, true]) {
        testWidgets(
          'player layout $size lyrics=$lyrics immersive=$immersive keeps controls reachable',
          (tester) async {
            tester.view.reset();
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            var played = false;
            await tester.pumpWidget(
              MaterialApp(
                home: Scaffold(
                  body: NowPlayingLayout(
                    immersiveCover: immersive
                        ? const ColoredBox(color: Colors.blue)
                        : null,
                    coverPreview: const SizedBox(height: 72),
                    coverBuilder: (size) => SizedBox.square(
                      dimension: size,
                      child: const ColoredBox(color: Colors.blue),
                    ),
                    songInfo: const SizedBox(
                      height: 64,
                      child: Text('A long track title / 歌曲标题', maxLines: 2),
                    ),
                    transport: SizedBox(
                      height: 170,
                      child: Center(
                        child: TextButton(
                          onPressed: () => played = true,
                          child: const Text('Play'),
                        ),
                      ),
                    ),
                    actions: const SizedBox(height: 48),
                    lyrics: ListView(children: const [Text('Lyrics')]),
                    showLyrics: lyrics,
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(
              find.byType(PageView),
              size.width > size.height && size.width >= 560
                  ? findsNothing
                  : findsOneWidget,
            );
            if (immersive &&
                lyrics &&
                !(size.width > size.height && size.width >= 560)) {
              expect(find.text('Play').hitTestable(), findsNothing);
              await tester.drag(
                find.byType(PageView),
                Offset(size.width * .8, 0),
              );
              await tester.pumpAndSettle();
            }
            if (size.height < 460 && !immersive) {
              expect(find.text('Play').hitTestable(), findsOneWidget);
            }
            await tester.ensureVisible(find.text('Play'));
            await tester.pumpAndSettle();
            await tester.tap(find.text('Play'));
            expect(played, isTrue);
          },
        );
      }
    }
  }

  testWidgets('artwork has a bounded placeholder without a URL', (
    tester,
  ) async {
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: Scaffold(body: Center(child: TrackArtwork(size: 56))),
        ),
      ),
    );
    expect(tester.getSize(find.byType(TrackArtwork)), const Size(56, 56));
    expect(find.byIcon(Icons.music_note_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
