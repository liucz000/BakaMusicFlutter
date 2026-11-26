import 'package:baka_music/player/lyric_display_settings.dart';
import 'package:baka_music/l10n/app_locale.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test(
    'manual alignment can return to auto without resetting other settings',
    () async {
      SharedPreferences.setMockInitialValues({});
      for (final alignment in [
        TextAlign.left,
        TextAlign.center,
        TextAlign.right,
      ]) {
        final manual = LyricDisplayOptions(
          fontSize: 30,
          alignment: alignment,
          translation: false,
          romaji: false,
        );
        await manual.save();
        expect((await LyricDisplayOptions.restore()).alignment, alignment);
        expect(manual.copyWith(fontSize: 31).alignment, alignment);
        final automatic = manual.copyWith(resetAlignment: true);
        await automatic.save();
        final restored = await LyricDisplayOptions.restore();
        expect(restored.alignment, isNull);
        expect(restored.fontSize, 30);
        expect(restored.translation, isFalse);
        expect(restored.romaji, isFalse);
        expect(restored.copyWith(romaji: true).alignment, isNull);
      }
    },
  );

  test('display preferences default to font size 23', () async {
    SharedPreferences.setMockInitialValues({});

    expect(const LyricDisplayOptions().fontSize, 23);
    expect((await LyricDisplayOptions.restore()).fontSize, 23);
    expect(const LyricDisplayOptions().scale, 1);
    expect((await LyricDisplayOptions.restore()).alignment, isNull);
  });

  test('restored font size is constrained to the supported range', () async {
    SharedPreferences.setMockInitialValues({
      LyricDisplayOptions.key: '{"size":8}',
    });
    expect(
      (await LyricDisplayOptions.restore()).fontSize,
      LyricDisplayOptions.minFontSize,
    );

    SharedPreferences.setMockInitialValues({
      LyricDisplayOptions.key: '{"size":99}',
    });
    expect(
      (await LyricDisplayOptions.restore()).fontSize,
      LyricDisplayOptions.maxFontSize,
    );
  });

  test('display preferences survive reopening', () async {
    SharedPreferences.setMockInitialValues({});
    await const LyricDisplayOptions(
      fontSize: 36,
      alignment: TextAlign.right,
      translation: false,
      romaji: false,
    ).save();
    final restored = await LyricDisplayOptions.restore();
    expect(restored.fontSize, 36);
    expect(restored.alignment, TextAlign.right);
    expect(restored.translation, false);
    expect(restored.romaji, false);
  });

  testWidgets('narrow panel supports alignment and independent switches', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var options = const LyricDisplayOptions();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, update) => Padding(
              padding: const EdgeInsets.all(16),
              child: SingleChildScrollView(
                child: LyricDisplayPanel(
                  options: options,
                  hasTranslation: true,
                  hasRomaji: false,
                  onChanged: (value) => update(() => options = value),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.min, 16);
    expect(slider.max, 36);
    expect(slider.divisions, 20);
    await tester.tap(find.byIcon(Icons.format_align_center));
    await tester.pumpAndSettle();
    expect(options.alignment, TextAlign.center);
    await tester.ensureVisible(find.byType(Switch).first);
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(options.translation, false);
    expect(options.romaji, true);
    expect(find.text(tr('当前歌曲暂无音译')), findsOneWidget);
    await tester.ensureVisible(find.byType(Slider));
    await tester.drag(find.byType(Slider), const Offset(50, 0));
    await tester.pumpAndSettle();
    expect(options.fontSize, greaterThan(23));
    expect(tester.takeException(), isNull);
  });

  for (final brightness in Brightness.values) {
    for (final language in ['zh-Hans', 'zh-Hant', 'en']) {
      testWidgets('four modes at narrow widths: $brightness $language', (
        tester,
      ) async {
        final previousLanguage = activeLanguage;
        activeLanguage = language;
        addTearDown(() => activeLanguage = previousLanguage);
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final semantics = tester.ensureSemantics();
        var options = const LyricDisplayOptions();
        var changes = 0;
        var closed = false;
        try {
          for (final (width, scale) in [
            (320.0, 1.0),
            (390.0, 1.0),
            (320.0, 2.0),
          ]) {
            tester.view.physicalSize = Size(width, 640);
            await tester.pumpWidget(
              MaterialApp(
                theme: ThemeData(brightness: brightness),
                home: MediaQuery(
                  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                  child: Scaffold(
                    body: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: StatefulBuilder(
                        builder: (context, update) => LyricDisplayPanel(
                          options: options,
                          hasTranslation: true,
                          hasRomaji: true,
                          footer: const Text('Appearance settings'),
                          onClose: () => closed = true,
                          onChanged: (value) => update(() {
                            options = value;
                            changes++;
                          }),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            for (final mode in ['auto', 'left', 'center', 'right', 'auto']) {
              final button = find.byKey(ValueKey('lyric-alignment-$mode'));
              await tester.ensureVisible(button);
              await tester.tap(button);
              await tester.pumpAndSettle();
              final expected = switch (mode) {
                'left' => TextAlign.left,
                'center' => TextAlign.center,
                'right' => TextAlign.right,
                _ => null,
              };
              expect(options.alignment, expected);
              expect(
                tester.getSemantics(button),
                matchesSemantics(
                  isButton: true,
                  isSelected: true,
                  hasSelectedState: true,
                  isInMutuallyExclusiveGroup: true,
                  isEnabled: true,
                  hasEnabledState: true,
                  isFocusable: true,
                  hasTapAction: true,
                  hasFocusAction: true,
                  label: tr(switch (mode) {
                    'left' => '左对齐',
                    'center' => '居中',
                    'right' => '右对齐',
                    _ => '自动',
                  }),
                ),
              );
              expect(
                tester.widget<Text>(find.text(tr('让音乐，自然流动'))).textAlign,
                expected ?? TextAlign.left,
              );
              expect(
                tester.widget<Text>(find.text(tr('与你，轻声合唱'))).textAlign,
                expected ?? TextAlign.right,
              );
              final before = changes;
              await tester.ensureVisible(button);
              await tester.tap(button);
              await tester.pumpAndSettle();
              expect(changes, before);
              expect(tester.takeException(), isNull);
            }
            await tester.ensureVisible(find.text('Appearance settings'));
            expect(tester.takeException(), isNull);
            await tester.ensureVisible(find.byIcon(Icons.close_rounded));
            await tester.tap(find.byIcon(Icons.close_rounded));
            expect(closed, isTrue);
          }
        } finally {
          semantics.dispose();
        }
      });
    }
  }
}
