import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/player/now_playing_layout.dart';
import 'package:baka_music/player/player_page.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;

class _PlayingAudioPlayer extends ControlledAudioPlayer {
  @override
  bool get playing => true;
  @override
  Stream<bool> get playingStream => Stream.value(true);
  @override
  Duration? get duration => const Duration(minutes: 3);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _PlayingAudioPlayer audio;
  final track = Track(
    platform: 'Player landscape fixture',
    id: 1,
    title: 'Long track title / 横屏测试歌曲标题',
    artists: ['Long artist / 演唱者'],
    album: 'A long album title / 横屏测试专辑',
  );

  setUpAll(() async {
    const font = String.fromEnvironment('player.qaFont');
    const icons = String.fromEnvironment('player.qaIcons');
    for (final entry in {
      'sans-serif': font,
      'Roboto': font,
      'Segoe UI': font,
      'MaterialIcons': icons,
    }.entries) {
      if (entry.value.isEmpty) continue;
      await (FontLoader(entry.key)..addFont(
            File(entry.value).readAsBytes().then(ByteData.sublistView),
          ))
          .load();
    }
    activeLanguage = 'zh-Hans';
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp(
      'baka-player-wide-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final bridge = await RustBridge.ensure({});
    await bridge.importPlugin('player-landscape-fixture.js', r'''
module.exports={platform:'Player landscape fixture',
getLyric:async()=>({rawLrc:Array.from({length:60},(_,i)=>
'[00:'+String(i).padStart(2,'0')+'.00]Line '+i+' — landscape lyrics').join('\n')})};
''');
    audio = _PlayingAudioPlayer();
    audio.loaded.complete(const Duration(minutes: 3));
    PlayerService.init(BakaAudioHandler(audioPlayer: audio), bridge);
    PlayerService.instance.currentTrack.value = track;
    expect((await bridge.getLyric(track)).parsedLines, hasLength(60));
  });

  tearDownAll(() async {
    await audio.dispose();
    await (await LibraryDb.open()).database.close();
  });

  Future<void> mount(
    WidgetTester tester,
    Size size, {
    EdgeInsets safe = EdgeInsets.zero,
    double scale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              viewPadding: safe,
              padding: safe,
              textScaler: TextScaler.linear(scale),
              disableAnimations: true,
            ),
            child: const RepaintBoundary(
              key: ValueKey('player-qa'),
              child: PlayerPage(),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    // The real player clock intentionally keeps ticking while playing.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    for (
      var attempt = 0;
      attempt < 20 &&
          find
              .byType(CircularProgressIndicator, skipOffstage: false)
              .evaluate()
              .isNotEmpty;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
  }

  Future<void> screenshot(WidgetTester tester, String name) async {
    const directory = String.fromEnvironment('player.qaDirectory');
    if (directory.isEmpty) return;
    await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('player-qa')),
      );
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      final file = File('$directory/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
    });
  }

  for (final size in [const Size(600, 1000), const Size(1200, 2000)]) {
    testWidgets('real portrait tablet $size defaults to cover and can page', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      await mount(tester, size);
      expect(find.byType(PageView), findsOneWidget);
      expect(
        tester.widget<PageView>(find.byType(PageView)).controller!.page,
        0,
      );
      expect(
        tester
            .widget<NowPlayingLayout>(find.byType(NowPlayingLayout))
            .showLyrics,
        isFalse,
      );
      await tester.drag(find.byType(PageView), Offset(-size.width * .8, 0));
      // The playback clock never settles; advance just the pager's spring.
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        tester.widget<PageView>(find.byType(PageView)).controller!.page,
        1,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final size in [
    const Size(568, 320),
    const Size(667, 375),
    const Size(844, 390),
  ]) {
    testWidgets(
      'real player primary controls are directly reachable at $size',
      (tester) async {
        addTearDown(tester.view.reset);
        await mount(tester, size);
        expect(find.byType(PageView), findsNothing);
        expect(tester.takeException(), isNull);
        for (final label in ['暂停', '上一首', '下一首', '收起播放器']) {
          final button = find.byTooltip(label).hitTestable();
          expect(button, findsOneWidget, reason: label);
          final target = find.ancestor(
            of: button,
            matching: find.byType(IconButton),
          );
          final rect = tester.getRect(target);
          expect(rect.width, greaterThanOrEqualTo(48), reason: label);
          expect(rect.height, greaterThanOrEqualTo(48), reason: label);
          expect(rect.top, greaterThanOrEqualTo(0));
          expect(rect.bottom, lessThanOrEqualTo(size.height));
        }
        final lyrics = tester.getRect(find.byType(ListView));
        final more = tester.getRect(find.byTooltip('歌曲选项'));
        final tools = tester.getRect(find.byTooltip('播放队列'));
        final transport = tester.getRect(find.byTooltip('暂停'));
        expect(lyrics.top, 0);
        expect(lyrics.bottom, size.height);
        expect(more.right, lessThan(lyrics.left));
        expect(tools.top, greaterThanOrEqualTo(transport.bottom));
        expect(tools.bottom, closeTo(size.height - 4, 1));
        for (final label in ['随机播放', '歌曲评论', '播放队列']) {
          expect(find.byTooltip(label).hitTestable(), findsOneWidget);
        }
        expect(find.byIcon(Icons.lyrics_outlined), findsNothing);
        final title = find.widgetWithText(InkWell, '正在播放').hitTestable();
        expect(title, findsOneWidget);
        expect(tester.getSize(title).height, greaterThanOrEqualTo(48));
        await tester.tap(title);
        await tester.pump();
        expect(find.text('歌词显示'), findsOneWidget);
        expect(find.text('显示歌词'), findsNothing);
        Navigator.of(tester.element(find.text('歌词显示'))).pop();
        await tester.pump();
        await screenshot(tester, 'landscape-${size.width.toInt()}');
        final before = audio.pauses;
        await tester.tap(find.byTooltip('暂停'));
        await tester.pump();
        expect(audio.pauses, before + 1);
        await tester.pump(const Duration(seconds: 6));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byTooltip('歌曲选项').hitTestable(), findsNothing);
        await screenshot(tester, 'immersed-${size.width.toInt()}');
        await tester.tapAt(Offset(size.width / 4, size.height / 2));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byTooltip('歌曲选项').hitTestable(), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'safe area, large type and rotation keep playback and view choice',
    (tester) async {
      addTearDown(tester.view.reset);
      const safe = EdgeInsets.fromLTRB(44, 0, 44, 21);
      await mount(tester, const Size(844, 390), safe: safe, scale: 1.6);
      final state = tester.state(find.byType(PlayerPage));
      final pause = tester.getRect(find.byTooltip('暂停'));
      expect(pause.left, greaterThanOrEqualTo(44));
      expect(pause.bottom, lessThanOrEqualTo(369));
      await tester.tap(find.text('正在播放'));
      await tester.pump();
      expect(find.text('歌词显示'), findsOneWidget);
      expect(find.text('显示歌词'), findsNothing);
      expect(find.byIcon(Icons.lyrics_outlined), findsNothing);
      final fontSize = find.byType(Slider).last;
      tester.widget<Slider>(fontSize).onChanged!(32);
      await tester.pump();
      expect(find.text('32'), findsOneWidget);
      Navigator.of(tester.element(find.text('歌词显示'))).pop();
      await tester.pump();
      await mount(tester, const Size(390, 844), scale: 1.6);
      expect(tester.state(find.byType(PlayerPage)), same(state));
      expect(find.byIcon(Icons.lyrics_outlined), findsNothing);
      expect(
        tester
            .widget<NowPlayingLayout>(find.byType(NowPlayingLayout))
            .showLyrics,
        isFalse,
      );
      await mount(tester, const Size(844, 390), safe: safe, scale: 1.6);
      expect(tester.state(find.byType(PlayerPage)), same(state));
      expect(find.byIcon(Icons.lyrics_outlined), findsNothing);
      expect(find.byType(ListView).hitTestable(), findsOneWidget);
      await tester.tap(find.text('正在播放'));
      await tester.pump();
      expect(find.text('32'), findsOneWidget);
      expect(find.text('显示歌词'), findsNothing);
      Navigator.of(tester.element(find.text('歌词显示'))).pop();
      await tester.pump();
      expect(PlayerService.instance.currentTrack.value, same(track));
      expect(audio.stops, 0);
      expect(audio.source, isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'manual lyric browsing keeps its line when rotation rewraps text',
    (tester) async {
      addTearDown(tester.view.reset);
      await mount(tester, const Size(390, 844));
      expect(find.byIcon(Icons.lyrics_outlined), findsNothing);
      expect(find.byTooltip('收起播放器'), findsOneWidget);
      expect(find.byTooltip('歌曲选项'), findsOneWidget);
      await tester.drag(find.byType(PageView), const Offset(-330, 0));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      final list = find.byType(ListView);
      expect(
        tester
            .widget<NowPlayingLayout>(find.byType(NowPlayingLayout))
            .showLyrics,
        isTrue,
      );
      expect(
        tester.widget<PageView>(find.byType(PageView)).controller!.page,
        1,
      );
      expect(list, findsOneWidget, reason: 'loaded lyrics are visible');
      await tester.drag(list, const Offset(0, -680));
      await tester.pump(const Duration(milliseconds: 200));
      final scroll = tester.widget<ListView>(list).controller!;
      scroll.jumpTo(scroll.offset); // Stop the test gesture's ballistic tail.
      await tester.pump();
      String anchorLine() {
        final viewport = tester.getRect(list);
        final y = viewport.top + viewport.height * 7 / 16;
        final tile = find.byType(LyricLineTile).evaluate().singleWhere((
          element,
        ) {
          final rect = tester.getRect(find.byWidget(element.widget));
          return rect.top <= y && rect.bottom > y;
        });
        return (tile.widget as LyricLineTile).line.text;
      }

      final line = anchorLine();
      final oldOffset = tester.widget<ListView>(list).controller!.offset;
      await mount(tester, const Size(667, 375), scale: 1.6);
      expect(anchorLine(), line);
      expect(
        tester.widget<ListView>(list).controller!.offset,
        isNot(closeTo(oldOffset, 1)),
        reason: 'line anchoring, rather than restoring stale pixel coordinates',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
