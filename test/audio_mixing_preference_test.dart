import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:baka_music/features/settings/audio_mixing_preference.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final language in ['zh-Hans', 'zh-Hant', 'en']) {
    for (final size in [const Size(320, 640), const Size(840, 400)]) {
      for (final brightness in Brightness.values) {
        testWidgets('$language $brightness large text at $size', (
          tester,
        ) async {
          tester.binding.platformDispatcher.platformBrightnessTestValue =
              brightness;
          addTearDown(
            tester.binding.platformDispatcher.clearPlatformBrightnessTestValue,
          );
          final previous = activeLanguage;
          activeLanguage = language;
          addTearDown(() => activeLanguage = previous);
          await tester.binding.setSurfaceSize(size);
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final semantics = tester.ensureSemantics();
          try {
            final enabled = ValueNotifier(false);
            addTearDown(enabled.dispose);
            var errors = 0;
            var fail = false;
            var changes = 0;
            Completer<void>? gate;
            await tester.pumpWidget(
              MaterialApp(
                theme: ThemeData(brightness: brightness),
                home: MiuixSystemTheme(
                  child: MediaQuery(
                    data: MediaQueryData(
                      size: size,
                      textScaler: const TextScaler.linear(2),
                      platformBrightness: brightness,
                    ),
                    child: MiuixScaffold(
                      content: (padding) => SingleChildScrollView(
                        padding: padding,
                        child: BakaCard(
                          insideMargin: EdgeInsets.zero,
                          child: AudioMixingPreference(
                            enabled: enabled,
                            onChanged: (value) async {
                              changes++;
                              await gate?.future;
                              if (fail) throw StateError('storage');
                              enabled.value = value;
                            },
                            onError: () => errors++,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(
              MiuixTheme.of(tester.element(find.byType(AudioMixingPreference)))
                  .brightness,
              brightness,
            );
            final title = tr('与其他应用同时播放');
            expect(find.text(title), findsOneWidget);
            expect(find.text(tr('播放音乐或 MV 时，保留其他应用的声音')), findsOneWidget);
            expect(
              find.ancestor(
                of: find.byType(AudioMixingPreference),
                matching: find.byType(BakaCard),
              ),
              findsOneWidget,
            );
            final semanticFinder = find.bySemanticsLabel(title);
            expect(
              tester.getSemantics(semanticFinder).flagsCollection.isToggled,
              Tristate.isFalse,
            );
            // Use the actual row hit target, not just invoke its callback.
            await tester.tap(find.text(title));
            await tester.pumpAndSettle();
            expect(enabled.value, isTrue);
            expect(
              tester.getSemantics(semanticFinder).flagsCollection.isToggled,
              Tristate.isTrue,
            );
            gate = Completer<void>();
            fail = true;
            await tester.tap(find.text(title));
            await tester.pump();
            expect(
              tester
                  .widget<MiuixSwitchPreference>(
                    find.byType(MiuixSwitchPreference),
                  )
                  .enabled,
              isFalse,
            );
            expect(changes, 2);
            gate.complete();
            await tester.pumpAndSettle();
            expect(enabled.value, isTrue);
            expect(errors, 1);
            expect(
              tester
                  .widget<MiuixSwitchPreference>(
                    find.byType(MiuixSwitchPreference),
                  )
                  .enabled,
              isTrue,
            );
            expect(tester.takeException(), isNull);
          } finally {
            semantics.dispose();
          }
        });
      }
    }
  }
}
