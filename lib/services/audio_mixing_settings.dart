import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Platform audio-session policy; media parsing and playback queues stay in Rust.
class AudioMixingSettings {
  AudioMixingSettings({
    required this.configure,
    required this.setActive,
    required this.platform,
  });

  static final instance = AudioMixingSettings(
    configure: (configuration) async =>
        (await AudioSession.instance).configure(configuration),
    setActive: (active) async =>
        (await AudioSession.instance).setActive(active),
    platform: defaultTargetPlatform,
  );
  static const preferenceKey = 'playback.mixWithOtherApps';
  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  final Future<void> Function(AudioSessionConfiguration) configure;
  final Future<bool> Function(bool) setActive;
  final TargetPlatform platform;
  final enabled = ValueNotifier(false);
  bool Function() isMusicPlaying = () => false;
  Future<void> _pending = Future.value();

  Future<void> _serialize(Future<void> Function() operation) {
    final next = _pending.then((_) => operation());
    _pending = next.catchError((Object _) {});
    return next;
  }

  Future<void> restore() => _serialize(() async {
    final prefs = await SharedPreferences.getInstance();
    // A mistyped old preference must not prevent the listening UI from opening.
    // Restore the safe default without replacing the original stored value.
    final value = prefs.get(preferenceKey) == true;
    await _apply(value);
    enabled.value = value;
  });

  Future<void> _apply(bool value) async {
    await configure(
      const AudioSessionConfiguration.music().copyWith(
        avAudioSessionCategoryOptions: value
            ? AVAudioSessionCategoryOptions.mixWithOthers
            : AVAudioSessionCategoryOptions.none,
      ),
    );
    if (platform == TargetPlatform.android) {
      if (value) {
        // Release an existing exclusive focus request, not merely future ones.
        await setActive(false);
      } else if (isMusicPlaying() && !await setActive(true)) {
        throw StateError('Audio session activation declined');
      }
    }
  }

  Future<void> setEnabled(bool value) => _serialize(() async {
    final previous = enabled.value;
    if (value == previous) return;
    final prefs = await SharedPreferences.getInstance();
    try {
      await _apply(value);
      if (!await prefs.setBool(preferenceKey, value)) {
        throw StateError('Playback preference was not saved');
      }
      enabled.value = value;
    } catch (_) {
      // The UI only changes after both the OS and persistent storage succeed.
      await _apply(previous);
      await prefs.setBool(preferenceKey, previous);
      rethrow;
    }
  });

  Future<bool> activateMusic() async {
    await _pending;
    // Android has no "mix" focus gain. Do not request focus in this mode.
    // iOS still requires an active playback session with mixWithOthers set.
    if (platform == TargetPlatform.android && enabled.value) return true;
    return setActive(true);
  }
}
