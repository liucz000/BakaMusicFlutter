import 'package:baka_music/widgets/baka_menu.dart';
import 'package:baka_music/widgets/track_file_quality.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

const quality = TrackFileQuality(
  label: '无损',
  properties: [
    ('格式', 'M4A'),
    ('编码', 'ALAC'),
    ('位深', '24 bit'),
    ('采样率', '48.0 kHz'),
    ('码率', '950 kbps'),
  ],
);

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('file facts wrap with readable app colors: $brightness', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final theme = ThemeData(brightness: brightness);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: const Scaffold(
              body: SingleChildScrollView(
                padding: EdgeInsets.all(24),
                child: TrackFileQualityCard(quality: quality),
              ),
            ),
          ),
        ),
      );
      for (final property in quality.properties) {
        expect(find.text(property.$1), findsOneWidget);
        expect(find.text(property.$2), findsOneWidget);
      }
      expect(
        tester.getTopLeft(find.text('950 kbps')).dy,
        greaterThan(tester.getTopLeft(find.text('M4A')).dy),
      );
      final text = tester.widget<Text>(find.text('无损'));
      final surface = theme.colorScheme.surfaceContainer.computeLuminance();
      final ink = text.style!.color!.computeLuminance();
      final contrast =
          ((surface > ink ? surface : ink) + .05) /
          ((surface < ink ? surface : ink) + .05);
      expect(contrast, greaterThanOrEqualTo(4.5));
      expect(find.byType(InkWell), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'action footer matches app theme under immersive player: $brightness',
      (tester) async {
        final appTheme = MiuixThemeData.of(brightness);
        await tester.pumpWidget(
          MiuixTheme(
            data: appTheme,
            child: MaterialApp(
              home: Theme(
                data: ThemeData.dark(),
                child: Builder(
                  builder: (context) => Scaffold(
                    body: TextButton(
                      onPressed: () => showBakaChoices<void>(
                        context,
                        title: 'Song',
                        items: const [],
                        footer: const Padding(
                          padding: EdgeInsets.all(24),
                          child: TrackFileQualityCard(quality: quality),
                        ),
                      ),
                      child: const Text('open'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        final colors = Theme.of(
          tester.element(find.byType(TrackFileQualityCard)),
        ).colorScheme;
        expect(colors.brightness, brightness);
        expect(colors.surfaceContainer, appTheme.colors.surfaceContainer);
        expect(
          tester.widget<Text>(find.text('无损')).style!.color,
          appTheme.colors.onSurface,
        );
        expect(find.text('文件音质: 无损'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'missing and pending metadata are explicit without invented facts',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: TrackFileQualityCard(loading: true)),
        ),
      );
      expect(find.text('正在读取文件信息…'), findsOneWidget);
      expect(find.text('ALAC'), findsNothing);
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: TrackFileQualityCard())),
      );
      expect(find.text('文件信息暂不可用'), findsOneWidget);
      expect(find.text('未分级'), findsNothing);
    },
  );
}
