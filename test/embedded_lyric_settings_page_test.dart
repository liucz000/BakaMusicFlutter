import 'dart:async';

import 'package:baka_music/download/embedded_lyric_options.dart';
import 'package:baka_music/features/settings/embedded_lyric_settings_page.dart';
import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
import 'package:baka_music/ui/adaptive/app_page_transitions.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _open(
  WidgetTester tester, {
  EmbeddedLyricOptions options = const EmbeddedLyricOptions(
    order: [EmbeddedLyricPart.original, EmbeddedLyricPart.translation],
    wordByWord: false,
    romanizationWordByWord: false,
  ),
  required Future<void> Function(EmbeddedLyricOptions) save,
  double scale = 1,
  Brightness brightness = Brightness.light,
}) async {
  await tester.pumpWidget(
    MiuixSystemTheme(
      child: MaterialApp(
        theme: ThemeData(
          brightness: brightness,
          pageTransitionsTheme: appPageTransitionsTheme,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                AdaptivePageRoute<void>(
                  builder: (_) => EmbeddedLyricSettingsPage(
                    initialOptions: options,
                    onSave: save,
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Finder _checkbox(EmbeddedLyricPart part) => find.descendant(
  of: find.byKey(ValueKey('embedded-part-${part.name}')),
  matching: find.byType(MiuixCheckboxPreference),
);

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    activeLanguage = 'zh-Hans';
  });

  testWidgets(
    'fresh defaults select romanization original translation and both timings',
    (tester) async {
      EmbeddedLyricOptions? saved;
      await _open(
        tester,
        options: const EmbeddedLyricOptions(),
        save: (value) async => saved = value,
      );
      expect(find.text('内嵌歌词'), findsOneWidget);
      expect(
        tester
            .widget<MiuixRadioButtonPreference>(
              find.byKey(const ValueKey('embedded-format-elrc')),
            )
            .selected,
        isTrue,
      );
      for (final part in EmbeddedLyricPart.values) {
        expect(
          tester.widget<MiuixCheckboxPreference>(_checkbox(part)).value,
          isTrue,
        );
      }
      for (final key in [
        'embedded-original-timing',
        'embedded-romanization-timing',
      ]) {
        final timing = tester.widget<MiuixSwitchPreference>(
          find.byKey(ValueKey(key)),
        );
        expect(timing.value, isTrue);
        expect(timing.enabled, isTrue);
      }
      await _tap(tester, find.byKey(const ValueKey('embedded-save')));
      expect(saved!.order, [
        EmbeddedLyricPart.romanization,
        EmbeddedLyricPart.original,
        EmbeddedLyricPart.translation,
      ]);
      expect(saved!.wordByWord, isTrue);
      expect(saved!.romanizationWordByWord, isTrue);
      expect(saved!.format, EmbeddedLyricFormat.elrc);
    },
  );

  testWidgets(
    'draft selection, accessible reordering and independent timing save together',
    (tester) async {
      EmbeddedLyricOptions? saved;
      await _open(tester, save: (options) async => saved = options);
      expect(find.byType(BakaCard), findsNWidgets(5));
      await _tap(tester, _checkbox(EmbeddedLyricPart.original));
      final originalTiming = find.byKey(
        const ValueKey('embedded-original-timing'),
      );
      await tester.ensureVisible(originalTiming);
      expect(
        tester.widget<MiuixSwitchPreference>(originalTiming).enabled,
        isFalse,
      );
      await _tap(tester, _checkbox(EmbeddedLyricPart.romanization));
      tester
          .widget<Semantics>(
            find.byKey(const ValueKey('embedded-part-romanization')),
          )
          .properties
          .customSemanticsActions!
          .values
          .first();
      await tester.pumpAndSettle();
      tester
          .widget<Semantics>(
            find.byKey(const ValueKey('embedded-part-romanization')),
          )
          .properties
          .customSemanticsActions!
          .values
          .first();
      await tester.pumpAndSettle();
      final romanTiming = find.byKey(
        const ValueKey('embedded-romanization-timing'),
      );
      await tester.ensureVisible(romanTiming);
      tester.widget<MiuixSwitchPreference>(romanTiming).onChanged(true);
      await tester.pumpAndSettle();
      expect(saved, isNull);
      await _tap(tester, find.byKey(const ValueKey('embedded-save')));
      expect(saved!.order, [
        EmbeddedLyricPart.romanization,
        EmbeddedLyricPart.translation,
      ]);
      expect(saved!.wordByWord, isFalse);
      expect(saved!.romanizationWordByWord, isTrue);
      expect(find.text('open'), findsOneWidget);
    },
  );

  testWidgets(
    'back discards draft and part toggles retain independent timing preferences',
    (tester) async {
      var calls = 0;
      await _open(
        tester,
        options: EmbeddedLyricOptions.legacy,
        save: (_) async {
          calls++;
        },
      );
      await _tap(tester, _checkbox(EmbeddedLyricPart.original));
      final timing = find.byKey(const ValueKey('embedded-original-timing'));
      await tester.ensureVisible(timing);
      expect(tester.widget<MiuixSwitchPreference>(timing).enabled, isFalse);
      expect(tester.widget<MiuixSwitchPreference>(timing).value, isTrue);
      final romanTiming = find.byKey(
        const ValueKey('embedded-romanization-timing'),
      );
      expect(tester.widget<MiuixSwitchPreference>(romanTiming).enabled, isTrue);
      await _tap(tester, _checkbox(EmbeddedLyricPart.original));
      await tester.ensureVisible(timing);
      expect(tester.widget<MiuixSwitchPreference>(timing).enabled, isTrue);
      expect(tester.widget<MiuixSwitchPreference>(timing).value, isTrue);
      final context = tester.element(find.byType(EmbeddedLyricSettingsPage));
      await Navigator.of(context).maybePop();
      await tester.pumpAndSettle();
      expect(calls, 0);
      expect(find.text('open'), findsOneWidget);
    },
  );

  testWidgets('empty selection blocks save, failures retain draft for retry', (
    tester,
  ) async {
    var calls = 0;
    var fail = true;
    await _open(
      tester,
      save: (_) async {
        calls++;
        if (fail) throw StateError('failed');
      },
    );
    await _tap(tester, _checkbox(EmbeddedLyricPart.original));
    await _tap(tester, _checkbox(EmbeddedLyricPart.translation));
    await _tap(tester, find.byKey(const ValueKey('embedded-save')));
    expect(find.text('至少选择一种歌词内容'), findsOneWidget);
    expect(calls, 0);
    await _tap(tester, _checkbox(EmbeddedLyricPart.romanization));
    await _tap(tester, find.byKey(const ValueKey('embedded-save')));
    expect(find.text('歌词设置保存失败，请重试'), findsOneWidget);
    expect(
      tester
          .widget<MiuixCheckboxPreference>(
            _checkbox(EmbeddedLyricPart.romanization),
          )
          .value,
      isTrue,
    );
    fail = false;
    await _tap(tester, find.byKey(const ValueKey('embedded-save')));
    expect(calls, 2);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('save completion during outgoing transition cannot pop origin', (
    tester,
  ) async {
    final pending = Completer<void>();
    var calls = 0;
    await _open(
      tester,
      save: (_) {
        calls++;
        return pending.future;
      },
    );
    final save = find.byKey(const ValueKey('embedded-save'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pump();
    expect(tester.widget<MiuixButton>(save).onPressed, isNull);
    expect(calls, 1);
    final context = tester.element(find.byType(EmbeddedLyricSettingsPage));
    Navigator.of(context).pop();
    await tester.pump(const Duration(milliseconds: 10));
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'drag reorders selected preview and saved content within each line',
    (tester) async {
      tester.view.physicalSize = const Size(720, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      EmbeddedLyricOptions? saved;
      await _open(
        tester,
        options: EmbeddedLyricOptions.legacy,
        save: (value) async => saved = value,
      );
      final drag = find.byKey(const ValueKey('embedded-drag-romanization'));
      final target = find.byKey(const ValueKey('embedded-part-translation'));
      await tester.dragFrom(
        tester.getCenter(drag),
        Offset(0, tester.getBottomLeft(target).dy - tester.getCenter(drag).dy),
      );
      await tester.pumpAndSettle();
      final original = tester
          .getTopLeft(find.byKey(const ValueKey('embedded-preview-original')))
          .dy;
      final roman = tester
          .getTopLeft(
            find.byKey(const ValueKey('embedded-preview-romanization')),
          )
          .dy;
      expect(original, lessThan(roman));
      await _tap(tester, find.byKey(const ValueKey('embedded-save')));
      expect(saved!.order.first, EmbeddedLyricPart.original);
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets('drag proxy matches plugin management in $brightness', (
      tester,
    ) async {
      await _open(tester, brightness: brightness, save: (_) async {});
      final handle = find.byKey(const ValueKey('embedded-drag-original'));
      await tester.ensureVisible(handle);
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(tester.getCenter(handle));
      await gesture.moveBy(const Offset(0, 24));
      await tester.pump(const Duration(milliseconds: 300));
      final proxy = find.byKey(const ValueKey('embedded-lyric-drag-proxy'));
      expect(proxy, findsOneWidget);
      final material = tester.widget<Material>(proxy);
      expect(
        material.color,
        Theme.of(tester.element(handle)).colorScheme.surfaceContainerLow,
      );
      expect(material.elevation, 0);
      expect(material.borderRadius, BorderRadius.circular(12));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(proxy, findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (var from = 0; from < 3; from++) {
    for (var to = 0; to < 3; to++) {
      if (from == to) continue;
      testWidgets('drag $from to $to preserves full order and selections', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(720, 1600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        EmbeddedLyricOptions? saved;
        await _open(
          tester,
          options: EmbeddedLyricOptions.legacy,
          save: (value) async => saved = value,
        );
        final expected = [...EmbeddedLyricOptions.legacy.order];
        final part = expected[from];
        final target = tester.getRect(
          find.byKey(ValueKey('embedded-part-${expected[to].name}')),
        );
        final start = tester.getCenter(
          find.byKey(ValueKey('embedded-drag-${part.name}')),
        );
        final gesture = await tester.startGesture(start);
        final end = Offset(start.dx, target.center.dy);
        for (var step = 1; step <= 16; step++) {
          await gesture.moveTo(Offset.lerp(start, end, step / 16)!);
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pump(const Duration(milliseconds: 300));
        await gesture.up();
        await tester.pumpAndSettle();
        expected.insert(to, expected.removeAt(from));
        for (var i = 0; i < expected.length - 1; i++) {
          expect(
            tester
                .getTopLeft(
                  find.byKey(ValueKey('embedded-part-${expected[i].name}')),
                )
                .dy,
            lessThan(
              tester
                  .getTopLeft(
                    find.byKey(
                      ValueKey('embedded-part-${expected[i + 1].name}'),
                    ),
                  )
                  .dy,
            ),
          );
          expect(
            tester
                .getTopLeft(
                  find.byKey(ValueKey('embedded-preview-${expected[i].name}')),
                )
                .dy,
            lessThan(
              tester
                  .getTopLeft(
                    find.byKey(
                      ValueKey('embedded-preview-${expected[i + 1].name}'),
                    ),
                  )
                  .dy,
            ),
          );
        }
        for (final part in expected) {
          expect(
            tester.widget<MiuixCheckboxPreference>(_checkbox(part)).value,
            isTrue,
          );
        }
        await _tap(tester, find.byKey(const ValueKey('embedded-save')));
        expect(saved!.order, expected);
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final language in ['zh-Hans', 'en', 'zh-Hant']) {
    testWidgets('narrow large-text layout fits $language', (tester) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      activeLanguage = language;
      await _open(tester, scale: 2, save: (_) async {});
      for (final format in EmbeddedLyricFormat.values) {
        final row = find.byKey(ValueKey('embedded-format-${format.name}'));
        await _tap(
          tester,
          find.descendant(of: row, matching: find.byType(MiuixRadioButton)),
        );
        expect(tester.widget<MiuixRadioButtonPreference>(row).selected, isTrue);
        expect(tester.takeException(), isNull);
      }
      await tester.ensureVisible(find.byKey(const ValueKey('embedded-save')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('format switching preserves draft and saved format reopens', (
    tester,
  ) async {
    EmbeddedLyricOptions? saved;
    const initial = EmbeddedLyricOptions(
      order: [EmbeddedLyricPart.translation, EmbeddedLyricPart.original],
      wordByWord: false,
      romanizationWordByWord: true,
    );
    await _open(tester, options: initial, save: (value) async => saved = value);
    for (final format in EmbeddedLyricFormat.values.reversed) {
      await _tap(
        tester,
        find.byKey(ValueKey('embedded-format-${format.name}')),
      );
      expect(
        tester
            .widget<MiuixCheckboxPreference>(
              _checkbox(EmbeddedLyricPart.romanization),
            )
            .value,
        isFalse,
      );
      expect(
        tester
            .widget<MiuixSwitchPreference>(
              find.byKey(const ValueKey('embedded-original-timing')),
            )
            .value,
        isFalse,
      );
      expect(
        tester
            .widget<MiuixSwitchPreference>(
              find.byKey(const ValueKey('embedded-romanization-timing')),
            )
            .value,
        isTrue,
      );
    }
    await _tap(
      tester,
      find.byKey(const ValueKey('embedded-format-complexTtml')),
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('embedded-format-summary')))
          .data,
      '普通歌词 ELRC · 复杂歌词 TTML',
    );
    await _tap(tester, find.byKey(const ValueKey('embedded-save')));
    expect(saved!.format, EmbeddedLyricFormat.complexTtml);
    expect(saved!.order, initial.order);
    expect(saved!.wordByWord, initial.wordByWord);
    expect(saved!.romanizationWordByWord, initial.romanizationWordByWord);
    await _open(
      tester,
      options: EmbeddedLyricOptions.fromJson(saved!.toJson())!,
      save: (_) async {},
    );
    expect(
      tester
          .widget<MiuixRadioButtonPreference>(
            find.byKey(const ValueKey('embedded-format-complexTtml')),
          )
          .selected,
      isTrue,
    );
    expect(embeddedLyricSummary(saved!), startsWith('普通歌词 ELRC · 复杂歌词 TTML\n'));
  });

  testWidgets('pending save freezes every format and content control', (
    tester,
  ) async {
    final pending = Completer<void>();
    await _open(tester, save: (_) => pending.future);
    final save = find.byKey(const ValueKey('embedded-save'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pump();
    for (final format in EmbeddedLyricFormat.values) {
      final row = tester.widget<MiuixRadioButtonPreference>(
        find.byKey(ValueKey('embedded-format-${format.name}')),
      );
      expect(row.enabled, isFalse);
      expect(row.onClick, isNull);
    }
    for (final part in EmbeddedLyricPart.values) {
      expect(
        tester.widget<MiuixCheckboxPreference>(_checkbox(part)).enabled,
        isFalse,
      );
    }
    expect(
      tester
          .widget<MiuixSwitchPreference>(
            find.byKey(const ValueKey('embedded-original-timing')),
          )
          .enabled,
      isFalse,
    );
    expect(tester.widget<MiuixButton>(save).onPressed, isNull);
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });
}
