import 'package:baka_music/features/mv/mv_player_surface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget view({
    bool visible = true,
    VoidCallback? fullscreen,
    VoidCallback? quality,
  }) => MaterialApp(
    home: Scaffold(
      backgroundColor: Colors.black,
      body: MvPlayerSurface(
        video: const ColoredBox(key: ValueKey('video'), color: Colors.teal),
        title: 'ハナタバ (花束) / Long music video title that must fit',
        artist: 'Artist name',
        visible: visible,
        playing: false,
        loading: false,
        ready: true,
        fullscreen: false,
        muted: false,
        position: const Duration(seconds: 11),
        duration: const Duration(minutes: 2, seconds: 30),
        buffered: const Duration(minutes: 1),
        speed: 1,
        quality: '1080p HDR',
        onBack: () {},
        onToggleControls: () {},
        onTogglePlay: () {},
        onVolume: () {},
        onFullscreen: fullscreen ?? () {},
        onSpeed: () {},
        onSeek: (_) {},
        onSeekStart: () {},
        onSeekEnd: (_) {},
        onQuality: quality ?? () {},
      ),
    ),
  );

  testWidgets(
    'video occupies full viewport with either visible or hidden chrome',
    (tester) async {
      for (final size in [
        const Size(320, 640),
        const Size(640, 360),
        const Size(900, 360),
      ]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        await tester.pumpWidget(view());
        final before = tester.getRect(find.byKey(const ValueKey('video')));
        expect(before.size, size);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(view(visible: false));
        await tester.pumpAndSettle();
        expect(tester.getRect(find.byKey(const ValueKey('video'))), before);
        expect(
          tester
              .widget<AnimatedOpacity>(
                find.byKey(const ValueKey('mv-controls')),
              )
              .opacity,
          0,
        );
        expect(tester.takeException(), isNull);
      }
      addTearDown(tester.view.reset);
    },
  );

  testWidgets(
    'quality and fullscreen controls remain reachable on narrow screens',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var qualities = 0;
      var fullscreens = 0;
      await tester.pumpWidget(
        view(quality: () => qualities++, fullscreen: () => fullscreens++),
      );
      await tester.tap(find.text('1080P'));
      await tester.tap(find.byTooltip('全屏'));
      expect(qualities, 1);
      expect(fullscreens, 1);
      expect(tester.takeException(), isNull);
      final slider = tester.widget<Slider>(
        find.byKey(const ValueKey('mv-progress')),
      );
      expect(slider.secondaryTrackValue, 60000);
    },
  );
}
