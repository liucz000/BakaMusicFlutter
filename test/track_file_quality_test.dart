import 'dart:async';

import 'package:baka_music/ui/adaptive/adaptive_sheet.dart';
import 'package:baka_music/widgets/track_quality_picker.dart';
import 'package:baka_music/widgets/track_file_quality.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

const quality = TrackFileQuality(
  label: '无损',
  channels: 2,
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
      'local sheet keeps file facts above channels and app colors: $brightness',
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
                      onPressed: () => showAppAdaptiveSheet<void>(
                        context,
                        builder: (_) => LocalTrackQualityDetails(
                          quality: Future.value(quality),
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
        expect(find.text('立体声'), findsOneWidget);
        expect(find.text('2 声道'), findsOneWidget);
        expect(
          tester.getTopLeft(find.byType(TrackChannelCard)).dy,
          greaterThan(
            tester.getBottomLeft(find.byType(TrackFileQualityCard)).dy,
          ),
        );
        expect(find.text('ALAC'), findsOneWidget);
        for (final title in ['音源', '当前播放', '技术信息', '系统接收声道']) {
          expect(find.text(title), findsNothing);
        }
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

  for (final entry in [(1, '单声道'), (6, '多声道'), (0, '')]) {
    testWidgets('local file channels ${entry.$1} stay factual', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LocalTrackQualityDetails(
              quality: Future.value(
                TrackFileQuality(
                  label: '无损',
                  properties: const [],
                  channels: entry.$1,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (entry.$1 > 0) {
        expect(find.text(entry.$2), findsOneWidget);
        expect(find.text('${entry.$1} 声道'), findsOneWidget);
      } else {
        expect(find.byType(TrackChannelCard), findsNothing);
      }
      expect(find.textContaining('空间'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('local sheet reports a failed read without inventing stereo', (
    tester,
  ) async {
    final pending = Completer<TrackFileQuality?>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: LocalTrackQualityDetails(quality: pending.future)),
      ),
    );
    expect(find.text('正在读取文件信息…'), findsOneWidget);
    expect(find.byType(TrackChannelCard), findsNothing);
    pending.completeError(StateError('source unavailable'));
    await tester.pumpAndSettle();
    expect(find.text('文件信息暂不可用'), findsOneWidget);
    expect(find.byType(TrackChannelCard), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
