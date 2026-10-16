import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/features/settings/appearance_preferences.dart';
import 'package:baka_music/features/settings/player_appearance_page.dart';
import 'package:baka_music/features/settings/player_background_preferences.dart';
import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/player/player_appearance_settings.dart';
import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
import 'package:baka_music/ui/adaptive/app_page_transitions.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FailingSettings extends PlayerAppearanceSettings {
  bool fail = true;
  @override
  Future<void> setBackground(PlayerBackgroundStyle style) async {
    if (fail) throw StateError('save failed');
    await super.setBackground(style);
  }
}

void main() {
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
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    activeLanguage = 'zh-Hans';
    await PlayerAppearanceSettings.instance.initialize();
    PlayerAppearanceSettings.instance.value = PlayerBackgroundStyle.flowing;
  });

  testWidgets(
    'shared appearance card opens adaptive player appearance and reflects selection',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: RepaintBoundary(
            key: const ValueKey('player-appearance-qa'),
            child: MaterialApp(
              theme: ThemeData(pageTransitionsTheme: appPageTransitionsTheme),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: AppearancePreferences(onError: () {}),
                ),
              ),
            ),
          ),
        ),
      );
      final entry = find.byKey(const ValueKey('player-appearance-entry'));
      expect(
        find.ancestor(of: entry, matching: find.byType(BakaCard)),
        findsOneWidget,
      );
      await tester.ensureVisible(entry);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.byType(PlayerAppearancePage), findsOneWidget);
      final pageContext = tester.element(find.byType(PlayerAppearancePage));
      expect(ModalRoute.of(pageContext), isA<AdaptivePageRoute<void>>());
      final choice = find.byKey(const ValueKey('player-background-coverSoft'));
      expect(
        find.ancestor(of: choice, matching: find.byType(BakaCard)),
        findsOneWidget,
      );
      await tester.tap(choice);
      await tester.runAsync(() async {});
      await tester.pumpAndSettle();
      expect(
        PlayerAppearanceSettings.instance.value,
        PlayerBackgroundStyle.coverSoft,
      );
      const directory = String.fromEnvironment('player.qaDirectory');
      if (directory.isNotEmpty) {
        await tester.runAsync(() async {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(const ValueKey('player-appearance-qa')),
          );
          final image = await boundary.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          final file = File('$directory/player-appearance.png');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
        });
      }
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.widget<MiuixArrowPreference>(entry).summary, '封面柔光');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final embedded in [false, true]) {
    for (final language in ['zh-Hans', 'en', 'zh-Hant']) {
      testWidgets(
        'background choices fit narrow large-text $language embedded=$embedded',
        (tester) async {
          tester.view.physicalSize = const Size(320, 480);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          activeLanguage = language;
          final settings = PlayerAppearanceSettings();
          await tester.pumpWidget(
            MiuixSystemTheme(
              child: MaterialApp(
                home: MediaQuery(
                  data: const MediaQueryData(textScaler: TextScaler.linear(2)),
                  child: Scaffold(
                    body: SingleChildScrollView(
                      child: PlayerBackgroundPreferences(
                        settings: settings,
                        embedded: embedded,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final choice = find.byKey(
            const ValueKey('player-background-coverSoft'),
          );
          expect(
            find.byType(SegmentedButton<PlayerBackgroundStyle>),
            findsOneWidget,
          );
          expect(find.byType(Image), findsNothing);
          expect(
            find.ancestor(of: choice, matching: find.byType(BakaCard)),
            embedded ? findsNothing : findsOneWidget,
          );
          await tester.ensureVisible(choice);
          await tester.tap(choice);
          await tester.pumpAndSettle();
          expect(settings.value, PlayerBackgroundStyle.coverSoft);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          settings.dispose();
        },
      );
    }
  }

  testWidgets('failed saves retain selection and allow retry inside the card', (
    tester,
  ) async {
    final settings = _FailingSettings();
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: Scaffold(body: PlayerBackgroundPreferences(settings: settings)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final choice = find.byKey(const ValueKey('player-background-coverSoft'));
    await tester.tap(choice);
    await tester.pumpAndSettle();
    expect(settings.value, PlayerBackgroundStyle.flowing);
    expect(find.text('播放页外观保存失败，请重试'), findsOneWidget);
    settings.fail = false;
    await tester.tap(choice);
    await tester.pumpAndSettle();
    expect(settings.value, PlayerBackgroundStyle.coverSoft);
    expect(find.text('播放页外观保存失败，请重试'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    settings.dispose();
  });
}
