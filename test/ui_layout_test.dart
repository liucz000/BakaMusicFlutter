import 'package:baka_music/player/now_playing_layout.dart';
import 'package:baka_music/widgets/track_artwork.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final size in [
    const Size(320, 320),
    const Size(320, 480),
    const Size(390, 760),
    const Size(568, 320),
    const Size(667, 375),
    const Size(844, 390),
    const Size(900, 600),
  ]) {
    for (final lyrics in [false, true]) {
      testWidgets(
        'player layout $size lyrics=$lyrics keeps controls reachable',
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
          if (size.height < 460) {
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
