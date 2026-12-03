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
import 'package:image/image.dart' as img;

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
  late Directory directory;
  late File wallpaper;
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('baka-local-header-');
    wallpaper = File('${directory.path}/wallpaper.png');
    final image = img.Image(width: 32, height: 32);
    img.fill(image, color: img.ColorRgba8(230, 50, 70, 255));
    await wallpaper.writeAsBytes(img.encodePng(image));
  });
  tearDownAll(() => directory.delete(recursive: true));

  for (final dark in [false, true]) {
    for (final size in [const Size(390, 844), const Size(844, 390)]) {
      testWidgets('local secondary pages cover their underlay $dark $size', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.view.padding = const FakeViewPadding(top: 24);
        tester.view.viewPadding = const FakeViewPadding(top: 24);
        addTearDown(tester.view.reset);
        final previous = WallpaperSettings.instance.value;
        WallpaperSettings.instance.value = WallpaperState(
          options: const WallpaperOptions(enabled: true, blur: 0),
          imagePath: wallpaper.path,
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
        Future<void> settleAsyncPages() async {
          // Real isolate completion is outside the widget test clock. Wait only
          // after transition samples; spinning fake animation frames alone can
          // never guarantee that the catalog result has arrived.
          for (var attempt = 0; attempt < 100; attempt++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump();
            if (find.byType(LinearProgressIndicator).evaluate().isEmpty) break;
          }
          expect(find.byType(LinearProgressIndicator), findsNothing);
          await tester.pumpAndSettle();
        }

        for (final entry in pages.entries) {
          final capture = ValueKey(entry.key);
          navigator.currentState!.push(
            AdaptivePageRoute<void>(
              builder: (_) => RepaintBoundary(key: capture, child: entry.value),
            ),
          );
          await tester.pump();
          Future<void> checkBackground({bool header = false}) async {
            // Catalog completion may dirty the boundary in the microtasks at
            // the end of a pump. Flush at the same fake timestamp so sampling
            // never skips forward through the route animation.
            await tester.pump();
            tester.binding.rootPipelineOwner
              ..flushLayout()
              ..flushCompositingBits()
              ..flushPaint();
            final boundary = tester.renderObject<RenderRepaintBoundary>(
              find.byKey(capture),
            );
            // Capture the frame before allowing native catalog futures to
            // publish another repaint during asynchronous pixel readback.
            final image = boundary.toImageSync();
            await tester.runAsync(() async {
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
                if (header) {
                  final surface =
                      (dark ? MiuixThemeData.dark() : MiuixThemeData.light())
                          .colors
                          .surface;
                  final expected = Color.alphaBlend(
                    surface.withValues(alpha: .72),
                    const Color(0xffe63246),
                  );
                  // Blank left edge samples avoid title and back-button ink.
                  // Check both status-bar padding and the actual toolbar.
                  for (final y in [2, 40]) {
                    final offset = (y * image.width + 2) * 4;
                    for (final (channel, value) in [
                      (0, expected.r),
                      (1, expected.g),
                      (2, expected.b),
                    ]) {
                      expect(
                        bytes.getUint8(offset + channel),
                        closeTo((value * 255).round(), 2),
                        reason: '${entry.key} wallpaper covers header y=$y',
                      );
                    }
                  }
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
          await settleAsyncPages();
          await checkBackground(header: true);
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
        await settleAsyncPages();
        expect(find.byType(ThemeWallpaper), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
