import 'package:baka_music/features/settings/quality_preference.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:baka_music/widgets/quality_abbreviation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('short labels cover all quality choices without duplicates', () {
    expect(
      QualityPreference.shortLabels.keys,
      QualityResolver.qualityChoices.keys,
    );
    expect(QualityPreference.shortLabels.values.toSet().length, 15);
    final keys = QualityResolver.qualityChoices.keys.toList();
    expect(keys.take(5), [
      'master',
      'atmos_ultra',
      'atmos_pro',
      'atmos_plus',
      'atmos',
    ]);
    expect(keys[keys.indexOf('dolby') + 1], 'dts');
  });

  test('spatial audio badges use two distinct uppercase letters', () {
    const badges = {
      'atmos': 'AT',
      'atmos_plus': 'AP',
      'atmos_pro': 'PR',
      'atmos_ultra': 'UL',
    };
    for (final entry in badges.entries) {
      expect(qualityAbbreviation(entry.key), entry.value);
      expect(qualityAbbreviation(entry.key.toUpperCase()), entry.value);
      expect(entry.value, matches(RegExp(r'^[A-Z]{2}$')));
    }
    expect(badges.values.toSet(), hasLength(4));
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
      for (final key in ['atmos_ultra', 'atmos_pro', 'atmos_plus', 'atmos']) {
        await tester.tap(find.text(tr('音质偏好')));
        await tester.pumpAndSettle();
        final label = QualityResolver.qualityChoices[key]!;
        await tester.ensureVisible(find.text(label));
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(quality, key);
        expect(find.text(QualityPreference.shortLabels[key]!), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
