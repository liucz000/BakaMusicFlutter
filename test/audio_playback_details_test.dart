import 'package:baka_music/widgets/audio_playback_details.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
      expect(find.textContaining('12 声道'), findsOneWidget);
      expect(find.textContaining('中间 PCM：2 声道'), findsOneWidget);
      expect(find.textContaining('等权混为单声道'), findsOneWidget);
      expect(find.text('平台输出为 16 bit；高位深数据未逐位保留'), findsOneWidget);
      expect(find.text('物理输出声道与实际空间化：未验证'), findsOneWidget);
      source.value = {};
      await tester.pump();
      expect(find.textContaining('12 声道'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      source.dispose();
    },
  );
}
