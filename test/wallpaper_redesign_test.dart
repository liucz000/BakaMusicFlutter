import 'dart:io';

import 'package:baka_music/ui/wallpaper/wallpaper_settings.dart';

import 'wallpaper_settings_test.dart' show MemoryWallpaperStore;

import 'package:baka_music/features/settings/appearance_preferences.dart';
import 'package:baka_music/features/settings/appearance_customization_page.dart';
import 'package:baka_music/ui/wallpaper/theme_wallpaper.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'wallpaper and icon settings share one card entry and secondary page',
    (tester) async {
      await tester.pumpWidget(
        MiuixTheme(
          data: MiuixThemeData.light(),
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: AppearancePreferences(onError: () {}),
              ),
            ),
          ),
        ),
      );
      final entry = find.byKey(
        const ValueKey('appearance-customization-entry'),
      );
      final preference = tester.widget<MiuixArrowPreference>(entry);
      expect(preference.summary, '更换桌面图标、启动图案和应用壁纸');
      expect(preference.startAction, isNull);
      expect(find.byType(Divider), findsNothing);
      expect(find.byKey(const ValueKey('wallpaper-picker')), findsNothing);
      expect(
        find.ancestor(of: entry, matching: find.byType(BakaCard)),
        findsOneWidget,
      );
      await tester.ensureVisible(entry);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.byType(AppearanceCustomizationPage), findsOneWidget);
      expect(find.byKey(const ValueKey('desktop-icon-picker')), findsOneWidget);
      expect(find.byKey(const ValueKey('startup-icon-picker')), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byKey(const ValueKey('wallpaper-picker')),
          matching: find.byType(BakaCard),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pumpAndSettle();
      expect(entry, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in [const Size(320, 640), const Size(568, 320)]) {
    testWidgets(
      'wallpaper page controls remain reachable at $size and 2x text',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final store = MemoryWallpaperStore()
          ..imagePath = File('assets/branding/logo.png').absolute.path;
        final settings = WallpaperSettings(store: store);
        addTearDown(settings.dispose);
        await settings.importImage('photo');
        await tester.pumpWidget(
          MiuixTheme(
            data: MiuixThemeData.light(),
            child: MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(
                  size: size,
                  textScaler: TextScaler.linear(2),
                ),
                child: AppearanceCustomizationPage(
                  wallpaperSettings: settings,
                  pickWallpaper: () async => null,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        for (final key in [
          'wallpaper-picker',
          'wallpaper-blur',
          'wallpaper-scrim-control',
          'wallpaper-remove',
        ]) {
          final control = find.byKey(ValueKey(key));
          await tester.ensureVisible(control);
          await tester.pumpAndSettle();
          expect(
            find.ancestor(of: control, matching: find.byType(BakaCard)),
            findsOneWidget,
          );
          expect(tester.getRect(control).overlaps(Offset.zero & size), isTrue);
          expect(tester.takeException(), isNull);
        }
        await tester.tap(find.byKey(const ValueKey('wallpaper-remove')));
        await tester.pumpAndSettle();
        expect(settings.value.options.asset, isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final dark in [false, true]) {
    for (final active in [false, true]) {
      for (final contrast in [false, true]) {
        testWidgets(
          'card surfaces dark=$dark active=$active contrast=$contrast',
          (tester) async {
            final theme = dark ? MiuixThemeData.dark() : MiuixThemeData.light();
            Color? header;
            await tester.pumpWidget(
              MiuixTheme(
                data: theme,
                child: MaterialApp(
                  home: MediaQuery(
                    data: MediaQueryData(highContrast: contrast),
                    child: WallpaperScope(
                      active: active,
                      child: Builder(
                        builder: (context) {
                          header = WallpaperScope.surface(
                            context,
                            theme.colors.surface,
                            header: true,
                          );
                          return Column(
                            children: [
                              WallpaperHeaderBlur(
                                child: MiuixSmallTopAppBar(
                                  title: 'header',
                                  color: header,
                                ),
                              ),
                              const BakaCard(child: Text('card')),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            );
            final colors = tester
                .widget<MiuixCard>(find.byType(MiuixCard))
                .colors!;
            expect(
              colors.color.a,
              closeTo(active && !contrast ? .45 : 1, .005),
            );
            expect(header!.a, closeTo(active && !contrast ? 0 : 1, .005));
            expect(colors.contentColor, theme.colors.onSurfaceContainer);
            final blurs = tester.widgetList<BackdropFilter>(
              find.byType(BackdropFilter),
            );
            final hasBlur = active && !contrast;
            expect(blurs, hasLength(hasBlur ? 2 : 0));
            for (final blur in blurs) {
              expect(blur.enabled, isTrue);
              expect(blur.backdropGroupKey, isNull);
            }
            final material = tester.widget<Material>(
              find
                  .descendant(
                    of: find.byType(MiuixSmallTopAppBar),
                    matching: find.byType(Material),
                  )
                  .first,
            );
            expect(material.color, header);
            expect(
              find.ancestor(
                of: find.byType(BackdropFilter),
                matching: find.byType(ClipRect),
              ),
              hasBlur ? findsWidgets : findsNothing,
            );
          },
        );
      }
    }
  }
}
