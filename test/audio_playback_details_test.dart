import 'package:baka_music/widgets/audio_playback_details.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final size in [const Size(320, 640), const Size(740, 320)]) {
    for (final brightness in Brightness.values) {
      testWidgets('details fit $size $brightness at large text', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final source = ValueNotifier<Map<String, dynamic>>({
          'codec': 'flac',
          'sourceChannels': 6,
          'sampleRate': 96000,
          'sourceBits': 24,
        });
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(1.8)),
              child: child!,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                child: AudioPlaybackDetails(
                  source: source,
                  inspect: () async => {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.ensureVisible(find.text('技术信息'));
        await tester.tap(find.text('技术信息'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        source.dispose();
      });
    }
  }
  testWidgets(
    '12 channels and spatializer capabilities never imply spatial proof',
    (tester) async {
      final source = ValueNotifier<Map<String, dynamic>>({
        'codec': 'vorbis',
        'sourceChannels': 12,
        'sampleRate': 44100,
        'pcmChannels': 2,
        'pcmBits': 24,
        'decoder': 'rust-vorbis-pcm',
        'layoutEvidence': 'unknown',
        'processing': 'unknown-layout-equal-mix',
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AudioPlaybackDetails(
                source: source,
                inspect: () async => {
                  'trackInitialized': true,
                  'sinkChannels': 2,
                  'sinkSampleRate': 44100,
                  'sinkEncoding': 2,
                  'spatializerAvailable': true,
                  'spatializerEnabled': true,
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('12 声道'), findsNWidgets(2));
      expect(find.text('兼容播放'), findsOneWidget);
      expect(find.text('PCM 16 bit'), findsOneWidget);
      expect(find.text('系统解码器'), findsNothing);
      await tester.ensureVisible(find.text('技术信息'));
      await tester.tap(find.text('技术信息'));
      await tester.pumpAndSettle();
      expect(find.text('2 声道 · 24 bit'), findsOneWidget);
      expect(find.text('实际输出尚未确认'), findsOneWidget);
      expect(find.text('当前系统接收 16 bit 音频，已转换精度。'), findsOneWidget);
      source.value = {};
      await tester.pump();
      expect(find.textContaining('12 声道'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      source.dispose();
    },
  );
}
