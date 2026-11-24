import 'dart:async';

import 'package:baka_music/widgets/audio_playback_details.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (decoder, backend, method) in <(String?, String?, String?)>[
    (null, null, null),
    ('baka-ac4-rust', null, '应用解码'),
    ('baka-av3a-rust', null, '应用解码'),
    ('OMX.dolby.ac4.decoder', null, '系统解码'),
    (null, 'AVPlayer', '系统解码'),
  ]) {
    testWidgets(
      'decoding method requires observed identity: $decoder / $backend',
      (tester) async {
        final source = ValueNotifier<Map<String, dynamic>>({
          'stage': 'ready',
          // A real application decoder must override a stale platform hint.
          if (decoder?.startsWith('baka-') == true) 'decoder': 'platform',
        });
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: AudioPlaybackDetails(
                  source: source,
                  inspect: () async => {
                    'inputMime': 'audio/ac4',
                    'inputChannels': 2,
                    'inputSampleRate': 48000,
                    'trackInitialized': true,
                    'sinkChannels': 2,
                    'sinkSampleRate': 48000,
                    'sinkEncoding': 4,
                    'decoder': ?decoder,
                    'backend': ?backend,
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('AC-4'), findsOneWidget);
        await tester.ensureVisible(find.text('技术信息'));
        await tester.tap(find.text('技术信息'));
        await tester.pumpAndSettle();
        expect(
          find.text('系统解码'),
          method == '系统解码' ? findsOneWidget : findsNothing,
        );
        expect(
          find.text('应用解码'),
          method == '应用解码' ? findsOneWidget : findsNothing,
        );
        if (method == null) expect(find.text('暂未获取'), findsWidgets);
        if (decoder?.startsWith('baka-') == true) {
          expect(find.text(decoder!), findsNothing);
          expect(find.text('系统解码器'), findsNothing);
        }
        await tester.pumpWidget(const SizedBox());
        source.dispose();
      },
    );
  }

  for (final (mime, codec) in [
    ('audio/mpeg', 'MP3'),
    ('audio/mp4a-latm', 'AAC'),
    ('audio/flac', 'FLAC'),
    ('audio/opus', 'OPUS'),
    ('audio/raw', 'PCM'),
    ('audio/av3a', 'AUDIO VIVID'),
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
    'technical details show measured audio facts without spatial placeholders',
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
      expect(find.text('实际输出尚未确认'), findsNothing);
      expect(find.text('声道布局'), findsNothing);
      expect(find.text('空间音效'), findsNothing);
      expect(find.text('系统空间音效开关'), findsNothing);
      expect(find.text('解码输出'), findsOneWidget);
      expect(find.text('当前系统接收 16 bit 音频，已转换精度。'), findsNothing);
      source.value = {};
      await tester.pump();
      expect(find.textContaining('12 声道'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      source.dispose();
    },
  );
  testWidgets(
    'iOS uses session output separately from source and decoder identity',
    (tester) async {
      final source = ValueNotifier<Map<String, dynamic>>({'stage': 'ready'});
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AudioPlaybackDetails(
                source: source,
                inspect: () async => {
                  'platform': 'ios',
                  'backend': 'AVPlayer',
                  'outputScope': 'audio-session',
                  'itemReady': true,
                  'inputMime': 'audio/alac',
                  'inputChannels': 6,
                  'inputSampleRate': 96000,
                  'inputBits': 24,
                  'sessionOutputChannels': 2,
                  'sessionOutputSampleRate': 48000,
                  'outputPortTypes': ['BluetoothA2DPOutput'],
                  'outputVerified': false,
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('ALAC'), findsOneWidget);
      expect(find.text('96 kHz'), findsOneWidget);
      expect(find.text('48 kHz'), findsOneWidget);
      expect(find.text('24 bit'), findsOneWidget);
      expect(find.text('系统输出声道'), findsOneWidget);
      expect(find.text('蓝牙音频'), findsOneWidget);
      expect(find.text('PCM 16 bit'), findsNothing);
      await tester.ensureVisible(find.text('技术信息'));
      await tester.tap(find.text('技术信息'));
      await tester.pumpAndSettle();
      expect(find.text('AVPlayer'), findsOneWidget);
      expect(find.text('系统解码器'), findsNothing);
      expect(find.text('输出信息来自系统音频会话，不代表当前音轨的独立声道输出。'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      source.dispose();
    },
  );
  for (final (codec, channels) in [('ac4', 2), ('dtsx', 6), ('dtsx', 10)]) {
    testWidgets(
      '$codec $channels-channel PCM stays separate from source bit depth and system output',
      (tester) async {
        final source = ValueNotifier<Map<String, dynamic>>({
          'stage': 'ready',
          'codec': codec,
          'decoder': 'baka-$codec-rust',
          'pcmBits': 32,
          'pcmChannels': channels,
          'sourceChannels': channels,
        });
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: AudioPlaybackDetails(
                  source: source,
                  inspect: () async => {
                    'backend': 'AVPlayer',
                    'outputScope': 'audio-session',
                    'itemReady': true,
                    'inputMime': 'audio/raw',
                    'inputChannels': 2,
                    'inputSampleRate': 51200,
                    'inputBits': 32,
                    'sessionOutputChannels': 2,
                    'sessionOutputSampleRate': 48000,
                    'outputPortTypes': ['Speaker'],
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text(codec.toUpperCase()), findsOneWidget);
        expect(find.text('PCM'), findsNothing);
        expect(find.text('32 bit'), findsNothing);
        expect(find.text('51.2 kHz'), findsNothing);
        await tester.ensureVisible(find.text('技术信息'));
        await tester.tap(find.text('技术信息'));
        await tester.pumpAndSettle();
        expect(find.text('$channels 声道 · 32 bit'), findsOneWidget);
        expect(find.text('2 声道'), findsNWidgets(channels == 2 ? 3 : 1));
        await tester.pumpWidget(const SizedBox());
        source.dispose();
      },
    );
  }
}
