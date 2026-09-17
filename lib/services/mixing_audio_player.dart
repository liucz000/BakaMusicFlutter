import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import 'audio_mixing_settings.dart';

/// iOS system events have one owner (PlayerService). Other platforms retain
/// just_audio's existing interruption handling through virtual play().
class MixingAudioPlayer extends AudioPlayer {
  MixingAudioPlayer({AudioMixingSettings? settings})
    : _settings = settings ?? AudioMixingSettings.instance,
      super(
        useProxyForRequestHeaders: false,
        handleAudioSessionActivation: false,
        handleInterruptions: defaultTargetPlatform != TargetPlatform.iOS,
      );

  final AudioMixingSettings _settings;
  int _playRequest = 0;
  bool _closed = false;

  @override
  Future<void> play() async {
    if (_closed || playing) return;
    final request = ++_playRequest;
    if (!await _settings.activateMusic()) return;
    if (request != _playRequest) return;
    await super.play();
  }

  @override
  Future<void> pause() {
    _playRequest++;
    return super.pause();
  }

  @override
  Future<void> stop() {
    _playRequest++;
    return super.stop();
  }

  @override
  Future<void> dispose() {
    _closed = true;
    _playRequest++;
    return super.dispose();
  }
}
