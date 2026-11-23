import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/features/local_music/local_albums_page.dart';
import 'package:baka_music/features/local_music/local_artists_page.dart';
import 'package:baka_music/features/local_music/local_browse_page.dart';
import 'package:baka_music/features/local_music/local_folders_page.dart';
import 'package:baka_music/features/local_music/local_playlists_page.dart';
import 'package:baka_music/features/local_music/local_source_management_page.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
import 'package:baka_music/ui/adaptive/app_page_transitions.dart';
import 'package:baka_music/ui/wallpaper/theme_wallpaper.dart';
import 'package:baka_music/ui/wallpaper/wallpaper_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'local_browse_page_test.dart' show BrowseLibrary;
import 'local_playlists_page_test.dart' show Playlists;
import 'local_source_management_page_test.dart' show Session;

class _Categories extends BrowseLibrary {
  @override
  Future<List<LocalAlbumGroup>> albumGroupsPage(
    String source, {
    String? afterKey,
    int limit = 50,
  }) async => [];
  @override
  Future<List<LocalArtist>> artistsPage(
    String source, {
    String? afterName,
    int limit = 50,
  }) async => [];
  @override
  Future<List<LocalFolder>> foldersPage(
    String source, {
    String? afterId,
    int limit = 50,
  }) async => [];
}

void main() {
  for (final dark in [false, true]) {
    for (final size in [const Size(390, 844), const Size(844, 390)]) {
      testWidgets('local secondary pages cover their underlay $dark $size', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final previous = WallpaperSettings.instance.value;
        WallpaperSettings.instance.value = WallpaperState(
          options: const WallpaperOptions(enabled: true, blur: 0),
          imagePath: File('assets/branding/logo.png').absolute.path,
        );
        addTearDown(() => WallpaperSettings.instance.value = previous);
        final library = _Categories();
        final session = Session();
        addTearDown(session.dispose);
        final pages = <String, Widget>{
          'sources': LocalSourceManagementPage(
            session: session,
            onChooseDirectory: () async {},
            onSelect: (_) async {},
          ),
          for (final kind in LocalBrowseKind.values)
            'browse-${kind.name}': LocalBrowsePage(
              library: library,
              kind: kind,
              onPlay: (_) async {},
            ),
          'albums': LocalAlbumsPage(
            library: library,
            source: 's',
            onPlay: (_) async {},
          ),
          'artists': LocalArtistsPage(
            library: library,
            source: 's',
            onPlay: (_) async {},
          ),
          'folders': LocalFoldersPage(
            library: library,
            source: 's',
            onPlay: (_) async {},
          ),
          'playlists': LocalPlaylistsPage(
            library: Playlists(),
            onPlay: (_) async {},
          ),
        };
        final navigator = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MiuixTheme(
            data: dark ? MiuixThemeData.dark() : MiuixThemeData.light(),
            child: MaterialApp(
              navigatorKey: navigator,
              theme: ThemeData(
                platform: TargetPlatform.android,
                pageTransitionsTheme: appPageTransitionsTheme,
              ),
              builder: (_, child) =>
                  WallpaperScope(active: true, child: child!),
              home: const ColoredBox(color: Color(0xffff00ff)),
            ),
          ),
        );
        for (final entry in pages.entries) {
          final capture = ValueKey(entry.key);
          navigator.currentState!.push(
            AdaptivePageRoute<void>(
              builder: (_) => RepaintBoundary(key: capture, child: entry.value),
            ),
          );
          await tester.pump();
          Future<void> checkBackground() async {
            final boundary = tester.renderObject<RenderRepaintBoundary>(
              find.byKey(capture),
            );
            await tester.runAsync(() async {
              final image = await boundary.toImage();
              try {
                final bytes = (await image.toByteData(
                  format: ui.ImageByteFormat.rawRgba,
                ))!;
                for (final x in [2, image.width ~/ 2, image.width - 3]) {
                  final offset = ((image.height - 3) * image.width + x) * 4;
                  expect(
                    bytes.getUint8(offset + 3),
                    255,
                    reason: '${entry.key} must paint its own background',
                  );
                }
              } finally {
                image.dispose();
              }
            });
          }

          for (var frame = 0; frame < 6; frame++) {
            await tester.pump(const Duration(milliseconds: 32));
            await checkBackground();
          }
          await tester.pumpAndSettle();
          await checkBackground();
          navigator.currentState!.pop();
          await tester.pump();
          await checkBackground();
          for (var frame = 0; frame < 4; frame++) {
            await tester.pump(const Duration(milliseconds: 32));
            await checkBackground();
          }
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
        // Embedded category bodies continue sharing the workspace background.
        await tester.pumpWidget(
          MiuixTheme(
            data: MiuixThemeData.light(),
            child: MaterialApp(
              home: LocalBrowsePage(
                library: library,
                kind: LocalBrowseKind.albums,
                onPlay: (_) async {},
                embedded: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ThemeWallpaper), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
