import 'package:baka_music/player/lyric_display_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('display preferences default to font size 23', () async {
    SharedPreferences.setMockInitialValues({});

    expect(const LyricDisplayOptions().fontSize, 23);
    expect((await LyricDisplayOptions.restore()).fontSize, 23);
    expect(const LyricDisplayOptions().scale, 1);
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
    );
    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.min, 16);
    expect(slider.max, 36);
    expect(slider.divisions, 20);
    await tester.tap(find.byIcon(Icons.format_align_center));
    await tester.pumpAndSettle();
    expect(options.alignment, TextAlign.center);
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(options.translation, false);
    expect(options.romaji, true);
    expect(find.text('本曲暂无'), findsOneWidget);
    await tester.drag(find.byType(Slider), const Offset(50, 0));
    await tester.pumpAndSettle();
    expect(options.fontSize, greaterThan(23));
    expect(tester.takeException(), isNull);
  });
}
