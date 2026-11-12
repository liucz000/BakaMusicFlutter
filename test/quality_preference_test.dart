import 'package:baka_music/features/settings/quality_preference.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('short labels cover all quality choices without duplicates', () {
    expect(
      QualityPreference.shortLabels.keys,
      QualityResolver.qualityChoices.keys,
    );
    expect(QualityPreference.shortLabels.values.toSet().length, 13);
    final keys = QualityResolver.qualityChoices.keys.toList();
    expect(keys[keys.indexOf('dolby') + 1], 'dts');
  });

  for (final language in ['zh-Hans', 'en', 'zh-Hant']) {
    testWidgets('compact row and full-name selection in $language', (
      tester,
    ) async {
      activeLanguage = language;
      addTearDown(() => activeLanguage = 'zh-Hans');
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var quality = 'master';
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: MiuixScaffold(
              content: (padding) => Padding(
                padding: padding + const EdgeInsets.all(16),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: BakaCard(
                    insideMargin: EdgeInsets.zero,
                    child: StatefulBuilder(
                      builder: (context, setState) => QualityPreference(
                        quality: quality,
                        onChanged: (value) => setState(() => quality = value),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Master'), findsOneWidget);
      expect(
        find.text(QualityResolver.qualityChoices['master']!),
        findsNothing,
      );
      expect(find.text(tr('不可用时自动降级')), findsOneWidget);
      await tester.tap(find.text(tr('音质偏好')));
      await tester.pumpAndSettle();
      expect(
        find.text(QualityResolver.qualityChoices['master']!),
        findsOneWidget,
      );
      await tester.tap(find.text(QualityResolver.qualityChoices['dts']!));
      await tester.pumpAndSettle();
      expect(quality, 'dts');
      expect(find.text('DTS:X'), findsOneWidget);
      expect(find.text(QualityResolver.qualityChoices['dts']!), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
