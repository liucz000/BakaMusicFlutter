import 'package:baka_music/features/settings/player_cover_preferences.dart';
import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/player/player_appearance_settings.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FailingCoverSettings extends PlayerCoverSettings {
  bool fail = true;

  @override
  Future<void> setCover(PlayerCoverStyle style) async {
    if (fail) throw StateError('save failed');
    await super.setCover(style);
  }
}

class _FailingControlsSettings extends PlayerControlsSettings {
  bool fail = true;
  @override
  Future<void> setEnabled(bool enabled) async {
    if (fail) throw StateError('save failed');
    await super.setEnabled(enabled);
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    activeLanguage = 'zh-Hans';
  });

  for (final language in ['zh-Hans', 'en', 'zh-Hant']) {
    for (final brightness in Brightness.values) {
      for (final embedded in [false, true]) {
        testWidgets(
          'cover controls fit narrow large text $language $brightness embedded=$embedded',
          (tester) async {
            tester.view.physicalSize = const Size(320, 480);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            activeLanguage = language;
            final settings = PlayerCoverSettings();
            final controls = PlayerControlsSettings();
            await tester.pumpWidget(
              MiuixSystemTheme(
                child: MaterialApp(
                  theme: ThemeData(brightness: brightness),
                  home: MediaQuery(
                    data: const MediaQueryData(
                      textScaler: TextScaler.linear(2),
                    ),
                    child: Scaffold(
                      body: SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: PlayerCoverPreferences(
                          settings: settings,
                          controlsSettings: controls,
                          embedded: embedded,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            final choice = find.byKey(const ValueKey('player-cover-immersive'));
            expect(
              find.ancestor(of: choice, matching: find.byType(BakaCard)),
              embedded ? findsNothing : findsOneWidget,
            );
            await tester.tap(choice);
            await tester.pumpAndSettle();
            expect(settings.value, PlayerCoverStyle.immersive);
            final toggle = find.byKey(
              const ValueKey('player-lyrics-auto-hide-controls'),
            );
            expect(toggle, findsNothing);
            await tester.ensureVisible(
              find.byKey(const ValueKey('player-cover-realtimePv')),
            );
            await tester.tap(
              find.byKey(const ValueKey('player-cover-realtimePv')),
            );
            await tester.pumpAndSettle();
            expect(toggle, findsNothing);
            await tester.ensureVisible(
              find.byKey(const ValueKey('player-cover-classic')),
            );
            await tester.tap(
              find.byKey(const ValueKey('player-cover-classic')),
            );
            await tester.pumpAndSettle();
            expect(settings.value, PlayerCoverStyle.classic);
            expect(toggle, embedded ? findsNothing : findsOneWidget);
            if (!embedded) {
              expect(
                find.ancestor(of: toggle, matching: find.byType(BakaCard)),
                findsOneWidget,
              );
              await tester.ensureVisible(toggle);
              await tester.pumpAndSettle();
              tester.widget<MiuixSwitchPreference>(toggle).onChanged(false);
              await tester.pumpAndSettle();
              expect(controls.value, isFalse);
              await tester.ensureVisible(choice);
              await tester.tap(choice);
              await tester.pumpAndSettle();
              expect(toggle, findsNothing);
              await tester.ensureVisible(
                find.byKey(const ValueKey('player-cover-classic')),
              );
              await tester.tap(
                find.byKey(const ValueKey('player-cover-classic')),
              );
              await tester.pumpAndSettle();
              expect(
                tester.widget<MiuixSwitchPreference>(toggle).value,
                isFalse,
              );
              final restored = PlayerControlsSettings();
              await restored.initialize();
              expect(restored.value, isFalse);
              restored.dispose();
            } else {
              expect(controls.value, isTrue);
            }
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
            settings.dispose();
            controls.dispose();
          },
        );
      }
    }
  }

  for (final embedded in [false, true]) {
    testWidgets(
      'immersive header switch saves in shared section embedded=$embedded',
      (tester) async {
        final settings = PlayerCoverSettings();
        final header = PlayerLyricsHeaderSettings();
        await settings.setCover(PlayerCoverStyle.immersive);
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: PlayerCoverPreferences(
                    settings: settings,
                    lyricsHeaderSettings: header,
                    embedded: embedded,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final toggle = find.byKey(
          const ValueKey('player-immersive-lyrics-header'),
        );
        if (embedded) {
          expect(toggle, findsNothing);
        } else {
          expect(toggle, findsOneWidget);
          expect(
            find.ancestor(of: toggle, matching: find.byType(BakaCard)),
            embedded ? findsNothing : findsOneWidget,
          );
          tester.widget<MiuixSwitchPreference>(toggle).onChanged(false);
          await tester.pumpAndSettle();
          expect(header.value, isFalse);
          final restored = PlayerLyricsHeaderSettings();
          await restored.initialize();
          expect(restored.value, isFalse);
          restored.dispose();
        }
        await tester.pumpWidget(const SizedBox.shrink());
        settings.dispose();
        header.dispose();
      },
    );
  }

  testWidgets('failed lyric controls saves retain the value and allow retry', (
    tester,
  ) async {
    final settings = PlayerCoverSettings();
    final controls = _FailingControlsSettings();
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PlayerCoverPreferences(
                settings: settings,
                controlsSettings: controls,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final toggle = find.byKey(
      const ValueKey('player-lyrics-auto-hide-controls'),
    );
    tester.widget<MiuixSwitchPreference>(toggle).onChanged(false);
    await tester.pumpAndSettle();
    expect(controls.value, isTrue);
    expect(find.text('播放页外观保存失败，请重试'), findsOneWidget);
    controls.fail = false;
    tester.widget<MiuixSwitchPreference>(toggle).onChanged(false);
    await tester.pumpAndSettle();
    expect(controls.value, isFalse);
    expect(find.text('播放页外观保存失败，请重试'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    controls.dispose();
    settings.dispose();
  });

  testWidgets('failed cover saves keep selection and allow retry', (
    tester,
  ) async {
    final settings = _FailingCoverSettings();
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: Scaffold(body: PlayerCoverPreferences(settings: settings)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final choice = find.byKey(const ValueKey('player-cover-immersive'));
    await tester.tap(choice);
    await tester.pumpAndSettle();
    expect(settings.value, PlayerCoverStyle.classic);
    expect(find.text('播放页外观保存失败，请重试'), findsOneWidget);
    settings.fail = false;
    await tester.tap(choice);
    await tester.pumpAndSettle();
    expect(settings.value, PlayerCoverStyle.immersive);
    expect(find.text('播放页外观保存失败，请重试'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    settings.dispose();
  });
}
