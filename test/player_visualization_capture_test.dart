import 'dart:async';

import 'package:baka_music/services/player_visualization_capture.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('cc.baka.music/visualization');
  const codec = StandardMethodCodec();

  test(
    'retired capture cannot cancel its replacement; invalid FFT rejected',
    () async {
      final commands = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        commands.add('${call.method}:${(call.arguments as Map?)?['session']}');
        return null;
      });
      final first = PlayerVisualizationCapture.frames(41).listen((_) {});
      await Future<void>.delayed(Duration.zero);
      final received = <PlaybackFftFrame>[];
      final errors = <Object>[];
      final second = PlayerVisualizationCapture.frames(
        42,
        style: 4,
      ).listen(received.add, onError: errors.add);
      await Future<void>.delayed(Duration.zero);
      await first.cancel();
      await Future<void>.delayed(Duration.zero);
      expect(commands, ['listen:41', 'cancel:41', 'listen:42']);
      Future<void> emit(Object? event) async {
        final done = Completer<void>();
        // Emulates an Android EventChannel event, including typed FFT bytes.
        messenger.handlePlatformMessage(
          channel.name,
          codec.encodeSuccessEnvelope(event),
          (_) => done.complete(),
        );
        await done.future;
        await Future<void>.delayed(Duration.zero);
      }

      await emit({'fft': Uint8List(512), 'sampleRate': 48000});
      expect(received.single.fft.length, 512);
      expect(received.single.sampleRate, 48000);
      await emit({'fft': Uint8List(3), 'sampleRate': 48000});
      expect(errors.single, isA<FormatException>());
      await second.cancel();
      expect(commands.last, 'cancel:42');
      messenger.setMockMethodCallHandler(channel, null);
    },
  );
}
