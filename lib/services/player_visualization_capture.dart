import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

class PlaybackFftFrame {
  const PlaybackFftFrame(this.fft, this.sampleRate);
  final Uint8List fft;
  final int sampleRate;
}

/// Captures only the application's current output session, never microphone PCM.
class PlayerVisualizationCapture {
  static bool _licenseRegistered = false;
  static void registerLicense() {
    if (_licenseRegistered) return;
    _licenseRegistered = true;
    LicenseRegistry.addLicense(() async* {
      yield LicenseEntryWithLineBreaks(
        ['Player visualizations', 'Halcyon', 'RawSMusic'],
        await rootBundle.loadString(
          'third_party/licenses/Player-visualization-Apache-2.0.txt',
        ),
      );
    });
  }

  static final status = ValueNotifier<String?>(null);
  static const _channel = EventChannel('cc.baka.music/visualization');
  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<bool> requestPermission() async =>
      !supported || await Permission.microphone.request().isGranted;

  static Future<void> _pending = Future.value();
  static Object? _owner;
  static StreamSubscription<dynamic>? _platform;
  static StreamController<PlaybackFftFrame>? _consumer;

  static void _enqueue(Future<void> Function() action) {
    _pending = _pending.then((_) => action()).catchError((Object error) {
      status.value = '音乐可视化暂不可用，请切换其他样式后重试';
    });
  }

  /// Cancellation is serialized across surfaces, including artwork/controls
  /// replacements, so a retired surface cannot cancel its successor's channel.
  static Stream<PlaybackFftFrame> frames(int session, {int style = 0}) {
    final token = Object();
    var cancelled = false;
    late final StreamController<PlaybackFftFrame> controller;
    controller = StreamController<PlaybackFftFrame>(
      onListen: () => _enqueue(() async {
        await _platform?.cancel();
        _platform = null;
        unawaited(_consumer?.close());
        _consumer = null;
        _owner = null;
        if (cancelled) return;
        _owner = token;
        _consumer = controller;
        _platform = _channel
            .receiveBroadcastStream({'session': session, 'style': style})
            .listen(
              (event) {
                if (!cancelled && identical(_owner, token)) {
                  try {
                    controller.add(_decode(event));
                  } catch (error, stack) {
                    controller.addError(error, stack);
                  }
                }
              },
              onError: (Object error, StackTrace stack) {
                if (!cancelled && identical(_owner, token)) {
                  controller.addError(error, stack);
                }
              },
              onDone: () {
                if (!cancelled) unawaited(controller.close());
              },
            );
      }),
      onCancel: () {
        cancelled = true;
        _enqueue(() async {
          if (!identical(_owner, token)) return;
          _owner = null;
          _consumer = null;
          await _platform?.cancel();
          _platform = null;
        });
        return _pending;
      },
    );
    return controller.stream;
  }

  static PlaybackFftFrame _decode(dynamic event) {
    final map = event as Map;
    final bytes = map['fft'] as Uint8List;
    final rate = map['sampleRate'] as int;
    if ((bytes.length != 1024 && bytes.length != 512) || rate <= 0) {
      throw const FormatException('Invalid playback FFT frame');
    }
    return PlaybackFftFrame(bytes, rate);
  }
}
