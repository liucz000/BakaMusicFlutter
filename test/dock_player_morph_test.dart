import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/ui/shell/scroll_navigation.dart';
import 'package:baka_music/widgets/glass_dock.dart';
import 'package:baka_music/widgets/mini_player_bar.dart';
import 'package:baka_music/widgets/playback_progress.dart';
import 'package:baka_music/widgets/track_artwork.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    const font = String.fromEnvironment('player.qaFont');
    if (font.isNotEmpty) {
      for (final family in ['Roboto', 'sans-serif', 'Segoe UI']) {
        await (FontLoader(family)..addFont(
              File(font).readAsBytes().then(ByteData.sublistView),
            ))
            .load();
      }
    }
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp('baka-dock-morph-');
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final db = await LibraryDb.open();
    final handler = BakaAudioHandler();
    PlayerService.init(handler, await RustBridge.ensureCore());
    PlayerService.instance.currentTrack.value = Track(
      providerId: Track.localProviderId,
      id: 'morph',
      title: 'A long song title which must follow the glass width',
      artists: ['Artist'],
      durationMs: 180000,
    );
    addTearDown(() async {
      await handler.player.dispose();
      await db.database.close();
      await directory.delete(recursive: true);
    });
  });

  for (final (width, compact, scale) in [
    (280.0, false, 1.0),
    (360.0, false, 1.0),
    (280.0, true, 1.0),
    (360.0, true, 1.0),
    (280.0, false, 1.1),
    (360.0, false, 1.1),
    (280.0, true, 1.1),
    (360.0, true, 1.1),
    (280.0, false, 1.5),
    (360.0, false, 1.5),
    (280.0, true, 1.5),
    (360.0, true, 1.5),
    (360.0, false, 2.0),
    (360.0, true, 2.0),
  ]) {
    for (final dark in [false, true]) {
      testWidgets(
        'real player retains progress and centered cover through morph '
        'width=$width dark=$dark compact=$compact scale=$scale',
        (tester) async {
          final controller = ScrollNavigationController();
          addTearDown(controller.dispose);
          await tester.pumpWidget(
            MiuixTheme(
              data: dark ? MiuixThemeData.dark() : MiuixThemeData.light(),
              child: MaterialApp(
                theme: ThemeData(platform: TargetPlatform.android),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: child!,
                ),
                home: Scaffold(
                  body: Align(
                    alignment: Alignment.bottomCenter,
                    child: SizedBox(
                      width: width,
                      child: ScrollNavigationDock(
                        controller: controller,
                        hasPlayer: true,
                        icon: Icons.home_rounded,
                        label: 'Home',
                        navigation: GlassNavigationBar(
                          index: 0,
                          onSelected: (_) {},
                        ),
                        player: MiniPlayerBar(
                          localWorkspace: true,
                          compact: compact,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          double progressWidth() => tester
              .getSize(
                find.descendant(
                  of: find.byKey(const ValueKey('expanded-player-inset')),
                  matching: find.byType(PlaybackProgress),
                ),
              )
              .width;
          final originalWidth = progressWidth();
          controller.value = false;
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 60));
          expect(
            progressWidth(),
            allOf(greaterThan(0), lessThan(originalWidth)),
          );
          expect(tester.takeException(), isNull);
          await tester.pumpAndSettle();
          expect(find.byType(PlaybackProgress), findsOneWidget);
          final capsule = tester.getRect(find.byType(MiniPlayerBar));
          final cover = tester.getRect(find.byType(TrackArtwork));
          expect(cover.center.dy, closeTo(capsule.center.dy, .01));
          expect(
            cover.center.dx,
            closeTo(capsule.left + capsule.height / 2, .01),
          );
          expect(
            tester.getSize(find.byType(PlaybackProgress)).width,
            greaterThan(0),
          );
          final progress = tester.getRect(find.byType(PlaybackProgress));
          expect(progress.top, greaterThanOrEqualTo(capsule.top));
          expect(progress.bottom, lessThanOrEqualTo(capsule.bottom));
          expect(cover.top, greaterThanOrEqualTo(capsule.top));
          expect(cover.bottom, lessThanOrEqualTo(capsule.bottom));
          controller.reveal();
          await tester.pump();
          final enteringWidth = progressWidth();
          await tester.pump(const Duration(milliseconds: 60));
          expect(progressWidth(), greaterThan(enteringWidth));
          await tester.pumpAndSettle();
          expect(progressWidth(), originalWidth);
          expect(find.byType(PlaybackProgress), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
}
