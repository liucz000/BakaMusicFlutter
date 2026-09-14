import 'package:baka_music/features/mv/mv_player_surface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget view({
    bool visible = true,
    double scale = 1,
    EdgeInsets safe = EdgeInsets.zero,
    bool ready = true,
    String? error,
    VoidCallback? play,
    VoidCallback? back,
    VoidCallback? retry,
    VoidCallback? toggle,
    ValueChanged<double>? seek,
    VoidCallback? fullscreen,
    VoidCallback? quality,
  }) => MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(scale),
        padding: safe,
        viewPadding: safe,
      ),
      child: child!,
    ),
    home: Scaffold(
      backgroundColor: Colors.black,
      body: MvPlayerSurface(
        video: const ColoredBox(key: ValueKey('video'), color: Colors.teal),
        title: 'ハナタバ (花束) / Long music video title that must fit',
        artist: 'Artist name',
        visible: visible,
        playing: false,
        loading: false,
        ready: ready,
        fullscreen: false,
        muted: false,
        position: const Duration(seconds: 11),
        duration: const Duration(minutes: 2, seconds: 30),
        buffered: const Duration(minutes: 1),
        speed: 1,
        quality: '1080p HDR',
        error: error,
        onRetry: retry,
        onBack: back ?? () {},
        onToggleControls: toggle ?? () {},
        onTogglePlay: play ?? () {},
        onVolume: () {},
        onFullscreen: fullscreen ?? () {},
        onSpeed: () {},
        onSeek: seek ?? (_) {},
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
      await tester.tap(find.text('1080P HDR'));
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

  for (final size in [
    const Size(320, 320),
    const Size(568, 320),
    const Size(844, 390),
  ]) {
    testWidgets('MV large text controls remain reachable at $size', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var plays = 0, qualities = 0, fullscreens = 0, backs = 0;
      final safe = size.width < 400
          ? const EdgeInsets.only(bottom: 21)
          : const EdgeInsets.fromLTRB(0, 0, 44, 21);
      await tester.pumpWidget(
        view(
          scale: 2,
          safe: safe,
          play: () => plays++,
          back: () => backs++,
          quality: () => qualities++,
          fullscreen: () => fullscreens++,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byKey(const ValueKey('video'))), size);
      for (final label in ['返回', '播放', '全屏']) {
        final control = find.byTooltip(label);
        expect(control.hitTestable(), findsOneWidget);
        final rect = tester.getRect(control);
        expect(rect.width, greaterThanOrEqualTo(48));
        expect(rect.height, greaterThanOrEqualTo(48));
        expect(rect.right, lessThanOrEqualTo(size.width - safe.right));
        expect(rect.bottom, lessThanOrEqualTo(size.height - safe.bottom));
        await tester.tap(control);
      }
      final quality = find.byTooltip('选择清晰度');
      await tester.ensureVisible(quality);
      await tester.pumpAndSettle();
      await tester.tap(quality);
      expect([backs, plays, fullscreens, qualities], [1, 1, 1, 1]);
      expect(
        tester.getSize(find.byKey(const ValueKey('mv-progress'))).height,
        greaterThanOrEqualTo(48),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'MV secondary gestures stay separate and rotation retains video element',
    (tester) async {
      tester.view.physicalSize = const Size(320, 320);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var seeks = 0, toggles = 0;
      await tester.pumpWidget(
        view(scale: 2, seek: (_) => seeks++, toggle: () => toggles++),
      );
      final video = tester.element(find.byKey(const ValueKey('video')));
      final strip = find.byKey(const PageStorageKey('mv-secondary-controls'));
      final scroll = tester.state<ScrollableState>(
        find.descendant(of: strip, matching: find.byType(Scrollable)),
      );
      await tester.drag(strip, const Offset(-180, 0));
      await tester.pumpAndSettle();
      expect(scroll.position.pixels, greaterThan(0));
      expect([seeks, toggles], [0, 0]);
      await tester.drag(
        find.byKey(const ValueKey('mv-progress')),
        const Offset(80, 0),
      );
      await tester.pumpAndSettle();
      expect(seeks, greaterThan(0));
      for (final size in [const Size(390, 844), const Size(568, 320)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(
          tester.element(find.byKey(const ValueKey('video'))),
          same(video),
        );
        expect(tester.getSize(find.byKey(const ValueKey('video'))), size);
        expect(find.byTooltip('全屏').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(
        view(visible: false, scale: 2, toggle: () => toggles++),
      );
      await tester.pumpAndSettle();
      expect(tester.element(find.byKey(const ValueKey('video'))), same(video));
      expect(find.byTooltip('播放').hitTestable(), findsNothing);
      await tester.tap(find.byKey(const ValueKey('mv-video-viewport')));
      expect(toggles, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'long MV startup error scrolls without covering back or fullscreen',
    (tester) async {
      tester.view.physicalSize = const Size(568, 320);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var retries = 0;
      await tester.pumpWidget(
        view(
          scale: 2,
          safe: const EdgeInsets.fromLTRB(44, 0, 0, 21),
          ready: false,
          error: List.filled(12, 'Long error / 加载错误信息').join('\n'),
          retry: () => retries++,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.byTooltip('重新加载 MV'));
      await tester.pumpAndSettle();
      final retry = tester.getRect(find.byTooltip('重新加载 MV'));
      expect(
        retry.top,
        greaterThan(tester.getRect(find.byTooltip('返回')).bottom),
      );
      expect(retry.bottom, lessThan(tester.getRect(find.byTooltip('全屏')).top));
      await tester.tap(find.byTooltip('重新加载 MV'));
      expect(retries, 1);
      expect(find.byTooltip('返回').hitTestable(), findsOneWidget);
      expect(find.byTooltip('全屏').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
