import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:baka_music/widgets/baka_menu.dart';
import 'package:baka_music/player/player_seek_slider.dart';

void main() {
  for (final size in [const Size(320, 640), const Size(900, 500)]) {
    testWidgets('compact action row fits $size and returns chosen action', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      String? chosen;
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    chosen = await showBakaChoices<String>(
                      context,
                      title: 'Song',
                      quickActions: const [
                        BakaMenuItem('favorite', '取消收藏', icon: Icons.favorite),
                        BakaMenuItem(
                          'playlist',
                          '加入歌单',
                          icon: Icons.playlist_add,
                        ),
                        BakaMenuItem(
                          'next',
                          '下一首播放',
                          icon: Icons.playlist_play,
                        ),
                        BakaMenuItem('download', '下载', icon: Icons.download),
                      ],
                      items: [
                        for (var i = 0; i < 12; i++)
                          BakaMenuItem('$i', 'Option $i'),
                      ],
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
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('下一首播放'));
      await tester.pumpAndSettle();
      expect(chosen, 'next');
    });
  }
  testWidgets(
    'Miuix menu works outside Miuix scaffold and respects disabled items',
    (tester) async {
      String? chosen;
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: Scaffold(
              body: BakaMenu<String>(
                tooltip: 'Options',
                selected: 'a',
                items: const [
                  BakaMenuItem('a', 'Selected'),
                  BakaMenuItem('b', 'Disabled', enabled: false),
                  BakaMenuItem('c', 'Next'),
                ],
                onSelected: (value) => chosen = value,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('Options'));
      await tester.pumpAndSettle();
      expect(find.byType(PopupMenuItem<String>), findsNothing);
      await tester.tap(find.text('Disabled'));
      await tester.pumpAndSettle();
      expect(chosen, isNull);
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(chosen, 'c');
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('choice sheet returns selection and dismisses on back', (
    tester,
  ) async {
    String? chosen;
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  chosen = await showBakaChoices(
                    context,
                    title: 'Choose',
                    items: const [
                      BakaMenuItem('a', 'Alpha'),
                      BakaMenuItem('b', 'Beta'),
                    ],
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
    await tester.tap(find.text('Beta'));
    await tester.pumpAndSettle();
    expect(chosen, 'b');
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(chosen, isNull);
  });
  for (final value in [0.0, 1.0]) {
    testWidgets('seek slider reserves endpoint painting space at $value', (
      tester,
    ) async {
      double? ended;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ClipRect(
                child: SizedBox(
                  width: 240,
                  child: PlayerSeekSlider(
                    value: value,
                    onChanged: (_) {},
                    onChangeEnd: (v) => ended = v,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final slider = tester.widget<Slider>(find.byType(Slider));
      expect(slider.padding, const EdgeInsets.symmetric(horizontal: 12));
      final box = tester.getRect(find.byType(Slider));
      final gesture = await tester.startGesture(box.center);
      await gesture.moveTo(
        Offset(value == 0 ? box.left + 12 : box.right - 12, box.center.dy),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(ended, closeTo(value, .001));
      expect(tester.takeException(), isNull);
    });
  }
}
