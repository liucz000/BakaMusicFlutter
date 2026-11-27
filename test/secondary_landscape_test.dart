import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/features/downloads/downloads_page.dart';
import 'package:baka_music/features/queue/player_queue_page.dart';
import 'package:baka_music/features/queue/queue_swipe_tile.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/ui/adaptive/adaptive_page_body.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:baka_music/widgets/track_artwork.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DownloadService downloads;
  late ControlledAudioPlayer audio;
  late Directory directory;
  late List<DownloadTask> tasks;
  setUpAll(() async {
    activeLanguage = 'zh-Hans';
    directory = await Directory.systemTemp.createTemp('baka-secondary-layout-');
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    tasks = List.generate(
      3000,
      (i) => DownloadTask(
        id: 'task-$i',
        track: Track(
          providerId: 'test.fixture',
          id: i,
          title: 'Download $i',
          artists: ['Long artist / 很长的作者名'],
        ),
        url: '',
        quality: 'flac',
        filePath: '${directory.path}/Track $i.mp3',
        state: DownloadTaskState.failed,
        receivedBytes: 0,
        totalBytes: 0,
        error: List.filled(8, 'Long failure details / 下载错误信息').join('\n'),
      ),
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => directory.path,
        );
    SharedPreferences.setMockInitialValues({
      'download.directory': directory.path,
      'download.tasks.v1': jsonEncode(
        tasks.map((task) => task.toJson()).toList(),
      ),
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    final bridge = await RustBridge.ensure({});
    downloads = await DownloadService.open(QualityResolver(bridge), bridge);
    tasks = downloads.tasksNotifier.value
        .map(
          (task) => task.copyWith(
            error: List.filled(8, 'Long failure details / 下载错误信息').join('\n'),
          ),
        )
        .toList();
    audio = ControlledAudioPlayer();
    audio.loaded.complete(const Duration(minutes: 3));
    PlayerService.init(BakaAudioHandler(audioPlayer: audio), bridge);
  });
  tearDownAll(() async {
    await DownloadService.instance.closeForTesting();
    await audio.dispose();
    await (await LibraryDb.open()).database.close();
    await directory.delete(recursive: true);
  });

  Future<void> queue(WidgetTester tester, int count) async {
    await tester.runAsync(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'player.state.v1',
        jsonEncode({
          'index': 0,
          'queue': List.generate(
            count,
            (i) => {
              'platform': 'fixture',
              'raw': {'id': i, 'title': 'Queue $i', 'artist': 'Fixture artist'},
            },
          ),
        }),
      );
      await PlayerService.instance.restoreFromPrefs();
    });
  }

  Future<void> mount(
    WidgetTester tester,
    Widget page,
    Size size, {
    double keyboard = 0,
    double scale = 1.6,
    EdgeInsets safe = const EdgeInsets.fromLTRB(44, 0, 0, 21),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: TextScaler.linear(scale),
              padding: safe.copyWith(bottom: keyboard > 0 ? 0 : safe.bottom),
              viewPadding: safe,
              viewInsets: EdgeInsets.only(bottom: keyboard),
            ),
            child: child!,
          ),
          home: page,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Miuix body consumes IME once without shrinking its popup host', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    Widget page() => MiuixScaffold(
      topBar: const MiuixSmallTopAppBar(title: 'Form'),
      content: (padding) => AdaptivePageBody(
        padding: padding,
        builder: (context, padding) => Material(
          child: ListView(
            key: const ValueKey('form-scroll'),
            padding: padding,
            children: const [
              Text('Form'),
              SizedBox(height: 500),
              Text('Confirm'),
            ],
          ),
        ),
      ),
    );
    for (final keyboard in [0.0, 160.0]) {
      await mount(tester, page(), const Size(568, 320), keyboard: keyboard);
      final body = find.byKey(const ValueKey('form-scroll'));
      expect(tester.getRect(body).top, 50);
      expect(
        tester.getRect(body).bottom,
        closeTo(keyboard == 0 ? 299 : 160, 1),
      );
      expect(tester.getSize(find.byType(MiuixPopupHost)).height, 320);
      expect(
        tester.widget<ListView>(body).padding!.resolve(TextDirection.ltr).left,
        60,
      );
      await tester.scrollUntilVisible(find.text('Confirm'), 200);
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(find.text('Confirm')).dy,
        lessThanOrEqualTo(keyboard == 0 ? 299 : 160),
        reason:
            'body ${tester.getRect(body)} label ${tester.getRect(find.text('Confirm'))} '
            'bar ${tester.getSize(find.byType(MiuixSmallTopAppBar))} '
            'scroll ${tester.state<ScrollableState>(find.byType(Scrollable).first).position}',
      );
      expect(tester.takeException(), isNull);
    }
    await mount(tester, page(), const Size(1280, 800));
    final body = find.byKey(const ValueKey('form-scroll'));
    final padding = tester
        .widget<ListView>(body)
        .padding!
        .resolve(TextDirection.ltr);
    expect(tester.getSize(body).width - padding.horizontal, 960);
  });

  for (final page in [const DownloadsPage(), const PlayerQueuePage()]) {
    testWidgets(
      '${page.runtimeType} empty state scrolls with short IME and large text',
      (tester) async {
        addTearDown(tester.view.reset);
        downloads.tasksNotifier.value = const [];
        await queue(tester, 0);
        await mount(
          tester,
          page,
          const Size(568, 320),
          keyboard: 160,
          scale: 2,
        );
        final message = find.text(
          page is DownloadsPage ? '在搜索结果的更多菜单中选择“下载”' : '从搜索结果或音乐库选择歌曲开始播放',
        );
        await tester.ensureVisible(message);
        await tester.pumpAndSettle();
        expect(message.hitTestable(), findsOneWidget);
        expect(tester.getBottomLeft(message).dy, lessThanOrEqualTo(160));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'download list stays lazy and exposes full details above the keyboard',
    (tester) async {
      addTearDown(tester.view.reset);
      downloads.tasksNotifier.value = tasks;
      await mount(tester, const DownloadsPage(), const Size(568, 320));
      expect(find.byType(BakaCard).evaluate().length, lessThan(12));
      expect(
        tester.getRect(find.byType(BakaCard).first).left,
        greaterThanOrEqualTo(60),
      );
      await tester.tap(find.byTooltip('更多操作').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('详情'));
      await tester.pumpAndSettle();
      await mount(
        tester,
        const DownloadsPage(),
        const Size(844, 390),
        keyboard: 160,
      );
      expect(
        find.widgetWithText(SelectableText, tasks.first.error!),
        findsOneWidget,
      );
      await tester.ensureVisible(find.text('关闭'));
      expect(tester.getBottomLeft(find.text('关闭')).dy, lessThanOrEqualTo(230));
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('更多操作').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('移除记录'));
      for (
        var i = 0;
        i < 200 &&
            downloads.tasksNotifier.value.any((t) => t.id == tasks.first.id);
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(
        downloads.tasksNotifier.value.any((t) => t.id == tasks.first.id),
        isFalse,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'queue controls scroll away, locate and clear remain accessible',
    (tester) async {
      addTearDown(tester.view.reset);
      await queue(tester, 3000);
      await mount(tester, const PlayerQueuePage(), const Size(568, 320));
      final state = tester.state(find.byType(PlayerQueuePage));
      final scroll = find.byKey(const PageStorageKey('queue-scroll'));
      final controller = tester.widget<CustomScrollView>(scroll).controller!;
      expect(find.byType(TrackArtwork).evaluate().length, lessThan(20));
      expect(
        tester.getRect(find.byType(BakaCard).first).left,
        greaterThanOrEqualTo(60),
      );
      await tester.drag(scroll, const Offset(0, -750));
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(0));
      expect(find.byTooltip('随机播放').hitTestable(), findsNothing);
      await tester.tap(find.byTooltip('定位当前播放歌曲'));
      await tester.pumpAndSettle();
      expect(find.text('Queue 0').hitTestable(), findsOneWidget);
      await mount(
        tester,
        const PlayerQueuePage(),
        const Size(844, 390),
        scale: 2,
      );
      expect(tester.state(find.byType(PlayerQueuePage)), same(state));
      expect(
        tester.widget<CustomScrollView>(scroll).controller,
        same(controller),
      );
      expect(PlayerService.instance.queueLength, 3000);
      await tester.tap(find.byTooltip('清空播放队列'));
      await tester.pumpAndSettle();
      await mount(
        tester,
        const PlayerQueuePage(),
        const Size(568, 320),
        keyboard: 160,
        scale: 2,
      );
      await tester.ensureVisible(find.text('清空'));
      expect(tester.getBottomLeft(find.text('清空')).dy, lessThanOrEqualTo(160));
      await tester.tap(find.text('清空'));
      await tester.pumpAndSettle();
      expect(PlayerService.instance.queueLength, 0);
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in [const Size(568, 320), const Size(844, 390)]) {
    testWidgets('landscape queue keeps drag and swipe actions at $size', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      await queue(tester, 20);
      await mount(
        tester,
        const PlayerQueuePage(),
        size,
        scale: 1,
        safe: const EdgeInsets.fromLTRB(0, 0, 44, 21),
      );
      final player = PlayerService.instance;
      final scroll = find.byKey(const PageStorageKey('queue-scroll'));
      final controller = tester.widget<CustomScrollView>(scroll).controller!;
      final first = find.ancestor(
        of: find.text('Queue 0'),
        matching: find.byType(QueueSwipeTile),
      );
      // Put the first song at the viewport start, with the summary scrolled away.
      controller.jumpTo(
        tester.getTopLeft(first).dy - tester.getTopLeft(scroll).dy,
      );
      await tester.pumpAndSettle();
      final locator = find.byTooltip('定位当前播放歌曲');
      expect(locator.hitTestable(), findsOneWidget);
      expect(tester.getRect(locator).right, lessThanOrEqualTo(size.width - 44));
      final handle = find.descendant(
        of: first,
        matching: find.byType(ReorderableDragStartListener),
      );
      expect(tester.getSize(handle).shortestSide, greaterThanOrEqualTo(48));
      final rowHeight = tester.getSize(first).height;
      expect(handle.hitTestable(), findsOneWidget);
      final from = tester.getCenter(handle);
      final gesture = await tester.startGesture(from);
      await tester.pump(const Duration(milliseconds: 600));
      // Cross the reorder gap gradually, as a real drag does.
      for (var step = 1; step <= 8; step++) {
        await gesture.moveTo(from + Offset(0, (rowHeight + 24) * step / 8));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(
        player.queueNotifier.value.tracks.take(3).map((track) => track.id),
        [1, 0, 2],
      );
      expect(player.currentTrack.value?.id, 0);
      expect(player.queueLength, 20);
      // The sliver must use this same viewport for edge auto-scroll.
      final edgeFrom = tester.getCenter(
        find.descendant(
          of: first,
          matching: find.byType(ReorderableDragStartListener),
        ),
      );
      final edgeTo = Offset(edgeFrom.dx, tester.getRect(scroll).bottom - 20);
      final beforeEdgeDrag = controller.offset;
      final edgeDrag = await tester.startGesture(edgeFrom);
      for (var step = 1; step <= 10; step++) {
        await edgeDrag.moveTo(Offset.lerp(edgeFrom, edgeTo, step / 10)!);
        await tester.pump(const Duration(milliseconds: 100));
      }
      for (var step = 0; step < 5; step++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(controller.offset, greaterThan(beforeEdgeDrag));
      await edgeDrag.up();
      await tester.pumpAndSettle();
      expect(player.queueLength, 20);
      expect(player.currentTrack.value?.id, 0);
      controller.jumpTo(0);
      await tester.pumpAndSettle();
      final target = find.ancestor(
        of: find.text('Queue 1'),
        matching: find.byType(QueueSwipeTile),
      );
      await tester.drag(target, Offset(-size.width * .7, 0));
      await tester.pumpAndSettle();
      expect(player.queueLength, 19);
      expect(
        player.queueNotifier.value.tracks.any((track) => track.id == 1),
        isFalse,
      );
      expect(player.currentTrack.value?.id, 0);
      await queue(tester, 1);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Queue 0'));
      await tester.pumpAndSettle();
      await tester.drag(
        find.byType(QueueSwipeTile),
        Offset(-size.width * .7, 0),
      );
      await tester.pumpAndSettle();
      expect(player.queueLength, 0);
      expect(find.text('播放队列为空'), findsOneWidget);
      final clear = find.descendant(
        of: find.byTooltip('清空播放队列'),
        matching: find.byType(MiuixIconButton),
      );
      expect(tester.widget<MiuixIconButton>(clear).onPressed, isNull);
      expect(tester.takeException(), isNull);
    });
  }
}
