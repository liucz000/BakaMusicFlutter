import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/local_music/local_settings_page.dart';
import 'package:baka_music/features/local_music/local_workspace_shell.dart';
import 'package:baka_music/features/settings/appearance_preferences.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/ui/adaptive/adaptive_display.dart';
import 'package:baka_music/ui/app.dart';
import 'package:baka_music/ui/appearance.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:baka_music/widgets/mini_player_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    const font = String.fromEnvironment('player.qaFont');
    if (font.isNotEmpty) {
      for (final family in ['Roboto', 'sans-serif', 'Segoe UI']) {
        await (FontLoader(
          family,
        )..addFont(File(font).readAsBytes().then(ByteData.sublistView))).load();
      }
    }
    const icons = String.fromEnvironment('player.qaIcons');
    if (icons.isNotEmpty) {
      await (FontLoader(
        'MaterialIcons',
      )..addFont(File(icons).readAsBytes().then(ByteData.sublistView))).load();
    }
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'BakaMusic',
      packageName: 'test.baka',
      version: '0.6.0',
      buildNumber: '6000',
      buildSignature: '',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp('baka-car-ui-');
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final db = await LibraryDb.open();
    final handler = BakaAudioHandler();
    PlayerService.init(handler, await RustBridge.ensureCore());
    PlayerService.instance.currentTrack.value = Track(
      providerId: Track.localProviderId,
      id: 'car-preview',
      title: '沿途的风景 · A song for the journey',
      artists: ['BakaMusic'],
      durationMs: 180000,
    );
    addTearDown(() async {
      await handler.player.dispose();
      await db.database.close();
      await directory.delete(recursive: true);
    });
  });

  for (final dark in [false, true]) {
    for (final systemBars in [false, true]) {
      for (final textScale in [1.0, 1.6]) {
        testWidgets(
          'car settings groups reachable navigation dark=$dark bars=$systemBars scale=$textScale',
          (tester) async {
            tester.platformDispatcher.textScaleFactorTestValue = textScale;
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = Size(2560, systemBars ? 1600 : 1440);
            tester.view.viewPadding = systemBars
                ? const FakeViewPadding(top: 64, bottom: 96)
                : FakeViewPadding.zero;
            tester.view.padding = tester.view.viewPadding;
            addTearDown(tester.view.reset);
            addTearDown(() {
              AppearanceSettings.instance.value = const AppearanceOptions();
            });
            AppearanceSettings.instance.value = AppearanceOptions(
              mode: dark
                  ? MiuixColorSchemeMode.dark
                  : MiuixColorSchemeMode.light,
            );
            final capture = GlobalKey();
            await tester.pumpWidget(
              RepaintBoundary(
                key: capture,
                child: BakaApp(
                  home: LocalWorkspaceShell(
                    miniPlayer: const MiniPlayerBar(
                      compact: true,
                      localWorkspace: true,
                    ),
                    pageBuilder: (_, index, select) => index == 3
                        ? const LocalSettingsPage()
                        : ListView(
                            children: [
                              SizedBox(
                                height: 160,
                                child: Center(child: Text('Music $index')),
                              ),
                            ],
                          ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            final destinations = [
              for (var i = 0; i < 4; i++)
                find.byKey(ValueKey('local-navigation-rail-$i')),
            ];
            final first = tester.getRect(destinations.first);
            final last = tester.getRect(destinations.last);
            expect(first.height, greaterThanOrEqualTo(152));
            expect(last.bottom - first.top, lessThan(800));
            expect(first.top, greaterThanOrEqualTo(systemBars ? 64 : 0));
            await tester.tap(destinations.last);
            await tester.pumpAndSettle();
            final settingsState = tester.state(find.byType(LocalSettingsPage));
            final appearance = find.byType(AppearancePreferences);
            final frame = tester.getRect(appearance);
            expect(frame.width, greaterThan(1500));
            expect(frame.top, greaterThanOrEqualTo(systemBars ? 64 : 0));
            expect(
              tester.getTopLeft(find.byType(MiuixSmallTitle).first).dy,
              greaterThanOrEqualTo(systemBars ? 64 : 0),
            );
            final selector = find.byKey(const ValueKey('app-display-mode'));
            expect(
              find.ancestor(of: selector, matching: find.byType(BakaCard)),
              findsOneWidget,
            );
            expect(AppDisplayScope.scaleOf(tester.element(appearance)), 2);
            final player = tester.getRect(find.byType(MiniPlayerBar));
            expect(player.height, lessThan(200));
            expect(player.bottom, lessThanOrEqualTo(systemBars ? 1504 : 1440));
            expect(tester.takeException(), isNull);

            const output = String.fromEnvironment('car.qaDirectory');
            if (output.isNotEmpty && textScale == 1) {
              await tester.runAsync(() async {
                final boundary =
                    capture.currentContext!.findRenderObject()!
                        as RenderRepaintBoundary;
                final image = await boundary.toImage();
                try {
                  final bytes = await image.toByteData(
                    format: ui.ImageByteFormat.png,
                  );
                  final file = File(
                    '$output/car-settings-${dark ? 'dark' : 'light'}-${systemBars ? 'bars' : 'window'}.png',
                  );
                  await file.parent.create(recursive: true);
                  await file.writeAsBytes(bytes!.buffer.asUint8List());
                } finally {
                  image.dispose();
                }
              });
            }

            AppearanceSettings.instance.value = AppearanceSettings
                .instance
                .value
                .copyWith(displayMode: AppDisplayMode.standard);
            await tester.pumpAndSettle();
            expect(
              tester.state(find.byType(LocalSettingsPage)),
              same(settingsState),
            );
            expect(tester.getRect(appearance).width, lessThan(1100));
            AppearanceSettings.instance.value = AppearanceSettings
                .instance
                .value
                .copyWith(displayMode: AppDisplayMode.car);
            await tester.pumpAndSettle();
            expect(
              tester.state(find.byType(LocalSettingsPage)),
              same(settingsState),
            );
            for (final destination in destinations) {
              await tester.tap(destination);
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);
            }
            await tester.pumpWidget(const SizedBox());
          },
          variant: TargetPlatformVariant.only(TargetPlatform.android),
        );
      }
    }
  }
}
