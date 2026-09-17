import 'dart:async';

import 'package:audio_session/audio_session.dart';

/// Keeps system interruption handling separate from queue and source logic.
/// Events are serialized because AVAudioSession can deliver begin/end pairs
/// while a player pause or resume is still completing.
class AudioInterruptionPolicy {
  AudioInterruptionPolicy(this._isPlaying, this._pause, this._resume);

  final bool Function() _isPlaying;
  final Future<void> Function() _pause;
  final Future<void> Function() _resume;

  Future<void> _pending = Future<void>.value();
  bool _active = false;
  bool _resumeAfterEnd = false;
  int _userIntentRevision = 0;

  bool get active => _active;

  /// Handles both the beginning and end of an audio interruption.
  Future<void> handle(AudioInterruptionEvent event) {
    final revision = _userIntentRevision;
    final next = _pending.then((_) => _handle(event, revision));
    _pending = next.catchError((Object _) {});
    return next;
  }

  Future<void> _handle(AudioInterruptionEvent event, int revision) async {
    if (event.begin) {
      if (_active) return;
      _active = true;
      _resumeAfterEnd = _isPlaying();
      if (_resumeAfterEnd) {
        await _pause();
      }
      if (revision != _userIntentRevision) _resumeAfterEnd = false;
      return;
    }

    if (!_active) return;
    final shouldResume =
        _resumeAfterEnd && event.type == AudioInterruptionType.pause;
    _active = false;
    _resumeAfterEnd = false;
    if (shouldResume) await _resume();
  }

  /// A user pause/stop during an interruption wins over automatic recovery.
  void userPaused() {
    _userIntentRevision++;
    _resumeAfterEnd = false;
  }

  void userStopped() => userPaused();

  Future<void> drain() => _pending;
}
