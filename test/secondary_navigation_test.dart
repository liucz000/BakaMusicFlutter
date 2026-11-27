import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageByteFormat;

import 'package:baka_music/core/app_log.dart';

import 'package:flutter/rendering.dart';
import 'package:baka_music/ui/app.dart';
import 'package:baka_music/features/settings/about_page.dart';
import 'package:baka_music/features/settings/log_page.dart';
import 'package:baka_music/ui/adaptive/app_page_transitions.dart';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late ControlledAudioPlayer audio;

  setUpAll(() async {
    activeLanguage = 'zh-Hans';
    directory = await Directory.systemTemp.createTemp('baka-shell-top-bar-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => directory.path,
        );
    SharedPreferences.setMockInitialValues({
      'download.directory': '${directory.path}/downloads',
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final bridge = await RustBridge.ensure({});
    audio = ControlledAudioPlayer()
      ..loaded.complete(const Duration(minutes: 3));
    PlayerService.init(BakaAudioHandler(audioPlayer: audio), bridge);
    await DownloadService.open(QualityResolver(bridge), bridge);
    await nativeLogCommand({
      'op': 'append',
      'entries': [
        {
          'level': 'INFO',
          'category': 'app',
          'tag': 'NavigationTest',
          'message': 'navigation detail fixture',
          'detail': 'sheet back fixture',
        },
      ],
    });
  });

  tearDownAll(() async {
    await DownloadService.instance.closeForTesting();
    await audio.dispose();
    await (await LibraryDb.open()).database.close();
    await directory.delete(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    // Tab mounting schedules database work across several frame callbacks.
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    if (find.byType(AboutPage).evaluate().isNotEmpty) {
      // The upstream OS3 background intentionally animates continuously.
      await tester.pump(const Duration(seconds: 1));
    } else {
      await tester.pumpAndSettle();
    }
  }

  testWidgets(
    'production shell uses retained transitions for secondary entries',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const capture = ValueKey('production-route-frame');
      await tester.pumpWidget(
        const RepaintBoundary(key: capture, child: BakaApp()),
      );
      await settle(tester);
      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.theme!.pageTransitionsTheme, appPageTransitionsTheme);

      Future<List<int>> sample() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(capture),
        );
        return (await tester.runAsync(() async {
          final image = await boundary.toImage();
          final bytes = (await image.toByteData(
            format: ImageByteFormat.rawRgba,
          ))!;
          final result = <int>[];
          // Exclude toolbar taps, ripples and scrollbars; sample actual content.
          for (final y in [300, 420, 550]) {
            for (final x in [2, 190, 380]) {
              final offset = (y * image.width + x) * 4;
              result.addAll(
                List.generate(4, (i) => bytes.getUint8(offset + i)),
              );
            }
          }
          image.dispose();
          return result;
        }))!;
      }

      for (final (tab, entry) in [
        ('设置', find.byKey(const ValueKey('appearance-customization-entry'))),
        ('设置', find.text('插件管理')),
        ('设置', find.text('下载管理')),
        ('设置', find.text('BakaMusic')),
        ('设置', find.text('日志')),
        ('音乐库', find.byTooltip('导入歌单')),
        ('音乐库', find.byTooltip('通过 ID 播放')),
      ]) {
        if (find.byTooltip(tab).hitTestable().evaluate().isEmpty) {
          await tester.drag(find.byType(ListView).first, const Offset(0, 80));
          await settle(tester);
        }
        await tester.tap(find.byTooltip(tab));
        await settle(tester);
        if (tab == '设置') {
          // Settings uses a lazy ListView: ensureVisible needs an already
          // mounted element. Scroll first to build off-screen section entries.
          await tester.scrollUntilVisible(
            entry,
            300,
            scrollable: find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .first,
            maxScrolls: 30,
          );
        }
        await Scrollable.ensureVisible(tester.element(entry), alignment: 0.5);
        await settle(tester);
        final origin = tester.element(entry);
        final before = await sample();
        await tester.tap(entry);
        await tester.pump();
        expect(
          await sample(),
          before,
          reason: '$tab entry first frame retains origin',
        );
        final navigator = Navigator.of(origin);
        expect(navigator.canPop(), isTrue);
        await settle(tester);
        // Hold the real database read after pop. A settled-only assertion can
        // miss the empty library being unmounted during its refresh.
        Completer<void>? release;
        Future<void>? held;
        if (tab == '音乐库') {
          await tester.runAsync(() async {
            release = Completer<void>();
            final started = Completer<void>();
            final database = (await LibraryDb.open()).database;
            held = database.transaction((_) async {
              started.complete();
              await release!.future;
            });
            await started.future;
          });
        }
        try {
          if (find.byType(LogPage).evaluate().isNotEmpty) {
            await tester.scrollUntilVisible(
              find.text('navigation detail fixture'),
              180,
              scrollable: find
                  .descendant(
                    of: find.byType(LogPage),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            );
            await Scrollable.ensureVisible(
              tester.element(find.text('navigation detail fixture')),
              alignment: .5,
            );
            await settle(tester);
            await tester.tap(find.text('navigation detail fixture'));
            await settle(tester);
            expect(find.text('日志详情'), findsOneWidget);
            await tester.binding.handlePopRoute();
            await settle(tester);
            expect(find.text('日志详情'), findsNothing);
            expect(find.byType(LogPage), findsOneWidget);
            await tester.tap(find.byTooltip('清空记录'));
            await settle(tester);
            await tester.binding.handlePopRoute();
            await settle(tester);
            expect(
              find.byType(LogPage),
              findsOneWidget,
              reason: 'back dismisses the popup before leaving logs',
            );
            await tester.binding.handlePopRoute();
          } else {
            navigator.pop();
          }
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          if (tab == '音乐库') {
            // Inspect while _reload is still pending, before it can restore
            // the toolbar and conceal a loading-frame regression.
            expect(entry, findsOneWidget);
            expect(tester.element(entry), same(origin));
          }
        } finally {
          release?.complete();
          if (held != null) await tester.runAsync(() async => await held);
        }
        await settle(tester);
        expect(tester.element(entry), same(origin));
        expect(tester.takeException(), isNull);
      }
    },
  );
}
