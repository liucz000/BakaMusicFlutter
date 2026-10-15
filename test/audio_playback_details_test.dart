import 'dart:async';

import 'package:baka_music/widgets/audio_playback_details.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (mime, codec) in [
    ('audio/mpeg', 'MP3'),
    ('audio/mp4a-latm', 'AAC'),
    ('audio/flac', 'FLAC'),
    ('audio/opus', 'OPUS'),
    ('audio/raw', 'PCM'),
  ]) {
    testWidgets('platform format fills missing source facts for $codec', (
      tester,
    ) async {
      final source = ValueNotifier<Map<String, dynamic>>({
        'stage': 'ready',
        'codec': '',
        'sampleRate': null,
        'sourceChannels': -1,
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AudioPlaybackDetails(
                source: source,
                inspect: () async => {
                  'inputMime': mime,
                  'inputChannels': 2,
                  'inputSampleRate': 48000,
                  'trackInitialized': true,
                  'sinkChannels': 2,
                  'sinkSampleRate': 48000,
                  'sinkEncoding': 2,
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text(codec), findsOneWidget);
      expect(find.text('2 声道'), findsNWidgets(3));
      expect(find.text('48 kHz'), findsNWidgets(2));
      expect(find.text('PCM 16 bit'), findsOneWidget);
      expect(find.text('正在读取音源'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      source.dispose();
    });
  }

  testWidgets('PCM observations never replace original source facts', (
    tester,
  ) async {
    final source = ValueNotifier<Map<String, dynamic>>({
      'stage': 'ready',
      'codec': 'vorbis',
      'sourceChannels': 12,
      'sampleRate': 44100,
      'pcmChannels': 2,
      'pcmBits': 24,
      'decoder': 'rust-vorbis-pcm',
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AudioPlaybackDetails(
              source: source,
              inspect: () async => {
                'inputMime': 'audio/raw',
                'inputChannels': 2,
                'inputSampleRate': 48000,
                'inputBits': 24,
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('VORBIS'), findsOneWidget);
    expect(find.text('12 声道'), findsNWidgets(2));
    expect(find.text('44.1 kHz'), findsOneWidget);
    expect(find.text('位深'), findsNothing);
    expect(find.text('48 kHz'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    source.dispose();
  });

  testWidgets(
    'source changes during inspection discard stale facts and retry immediately',
    (tester) async {
      final source = ValueNotifier<Map<String, dynamic>>({'stage': 'ready'});
      final pending = Completer<Map<String, dynamic>>();
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AudioPlaybackDetails(
                source: source,
                inspect: () {
                  calls++;
                  return calls == 1
                      ? pending.future
                      : Future.value({
                          'inputMime': 'audio/mp4a-latm',
                          'inputChannels': 2,
                          'inputSampleRate': 44100,
                        });
                },
              ),
            ),
          ),
        ),
      );
      source.value = {'stage': 'ready', 'selection': 'next'};
      pending.complete({'inputMime': 'audio/flac', 'inputChannels': 6});
      await tester.pump();
      expect(calls, 2);
      expect(find.text('AAC'), findsOneWidget);
      expect(find.text('FLAC'), findsNothing);
      expect(find.text('6 声道'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      source.dispose();
    },
  );

  testWidgets('unavailable diagnostics do not leave a ready source loading', (
    tester,
  ) async {
    final source = ValueNotifier<Map<String, dynamic>>({'stage': 'preparing'});
    await tester.pumpWidget(
      MaterialApp(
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
    expect(find.text('正在读取音源'), findsOneWidget);
    source.value = {'stage': 'ready'};
    await tester.pump();
    expect(find.text('正在读取音源'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    source.dispose();
  });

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
