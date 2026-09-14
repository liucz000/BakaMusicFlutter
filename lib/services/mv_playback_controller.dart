import 'package:baka_music/l10n/strings.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';

import '../data/model/music_video.dart';
import 'audio_mixing_settings.dart';

typedef VideoSourceLoader = Future<VideoSource> Function(String? quality);

/// Owns the platform player and commits a quality change only after it is ready.
class MvPlaybackController extends ChangeNotifier {
  MvPlaybackController({required this.resolve, bool Function()? mixWithOthers})
    : _mixWithOthers =
          mixWithOthers ?? (() => AudioMixingSettings.instance.enabled.value);

  final VideoSourceLoader resolve;
  final bool Function() _mixWithOthers;
  VideoPlayerController? _player;
  VideoPlayerController? _candidate;
  VideoPlayerController? get player => _player;
  VideoSource? source;
  bool busy = false;
  bool _closed = false;
  Future<void>? _closeFuture;
  bool _wantsPlaying = true;
  String? error;
  String? failedQuality;
  double speed = 1;
  double volume = 1;
  double _lastAudibleVolume = 1;

  Future<void> load({String? quality}) async {
    if (busy || _closed) return;
    busy = true;
    error = null;
    failedQuality = quality;
    final old = _player;
    final position = old?.value.position ?? Duration.zero;
    if (old != null) _wantsPlaying = old.value.isPlaying;
    notifyListeners();
    try {
      await old?.pause();
      final nextSource = await resolve(quality);
      if (_closed) return;
      source ??= nextSource;
      Object? lastError;
      for (final url in [nextSource.url, ...nextSource.backupUrls]) {
        if (_closed) return;
        final mime =
            nextSource.json['mimeType']?.toString().toLowerCase() ?? '';
        final next = VideoPlayerController.networkUrl(
          Uri.parse(url),
          httpHeaders: nextSource.headers,
          formatHint: mime.contains('mpegurl')
              ? VideoFormat.hls
              : mime.contains('dash+xml')
              ? VideoFormat.dash
              : null,
          videoPlayerOptions: VideoPlayerOptions(
            mixWithOthers: _mixWithOthers(),
            // Lifecycle changes are not audio interruptions. Keep the user's
            // play intent across app switching and screen locking.
            allowBackgroundPlayback: true,
          ),
        );
        _candidate = next;
        try {
          await next.initialize().timeout(const Duration(seconds: 20));
          if (_closed) return;
          await next.setPlaybackSpeed(speed);
          await next.setVolume(volume);
          final duration = next.value.duration;
          await next.seekTo(
            duration > Duration.zero && position > duration
                ? duration
                : position,
          );
          if (_closed) return;
          // The old surface stays mounted until the replacement has initialized.
          old?.removeListener(_changed);
          _player = next;
          _candidate = null;
          source = nextSource;
          failedQuality = null;
          next.addListener(_changed);
          notifyListeners();
          await old?.dispose();
          if (!_closed && _wantsPlaying) await next.play();
          return;
        } catch (e) {
          lastError = e;
          if (_candidate == next) {
            _candidate = null;
            await next.dispose();
          }
          if (_closed) return;
          // Once committed, failures belong to the active player and retry UI.
          if (_player == next) rethrow;
        }
      }
      throw lastError ?? StateError('MV source unavailable');
    } catch (_) {
      if (_closed) return;
      error = old != null && _player == old
          ? tr("清晰度切换失败，已保留原画质")
          : tr("MV 播放失败，请重试或选择其他清晰度");
      if (_player == old &&
          old != null &&
          !old.value.hasError &&
          _wantsPlaying) {
        await old.play().catchError((Object _) {});
      }
    } finally {
      if (!_closed) {
        busy = false;
        notifyListeners();
      }
    }
  }

  void _changed() {
    if (_closed) return;
    if (_player?.value.hasError ?? false) {
      error = tr("MV 播放中断，请重试");
    }
    notifyListeners();
  }

  Future<void> _command(Future<void> Function() action) async {
    if (_closed) return;
    try {
      await action();
    } catch (_) {
      if (!_closed) {
        error = tr("播放操作失败，请重试");
        notifyListeners();
      }
    }
  }

  /// Idempotent system play command, including play intent while resolving.
  Future<void> play() async {
    if (_closed) return;
    _wantsPlaying = true;
    final current = _player;
    if (busy || current == null) return;
    if (current.value.isCompleted) {
      await _command(() => current.seekTo(Duration.zero));
    }
    await _command(current.play);
  }

  Future<void> toggle() async {
    final current = _player;
    if (busy || current == null || _closed) return;
    if (current.value.isPlaying) {
      _wantsPlaying = false;
      await _command(current.pause);
    } else {
      if (current.value.isCompleted) {
        await _command(() => current.seekTo(Duration.zero));
      }
      _wantsPlaying = true;
      await _command(current.play);
    }
  }

  Future<void> seek(Duration position) async {
    if (busy || _closed) return;
    await _command(() async => _player?.seekTo(position));
  }

  Future<void> setSpeed(double value) async {
    speed = value;
    await _command(() async => _player?.setPlaybackSpeed(value));
    if (!_closed) notifyListeners();
  }

  Future<void> setVolume(double value) async {
    if (_closed || !value.isFinite) return;
    volume = value.clamp(0.0, 1.0);
    if (volume > 0) _lastAudibleVolume = volume;
    final nextVolume = volume;
    notifyListeners();
    await _command(() async => _player?.setVolume(nextVolume));
    if (!_closed) notifyListeners();
  }

  Future<void> toggleMute() => setVolume(volume == 0 ? _lastAudibleVolume : 0);

  Future<void> pauseForInterruption() async {
    _wantsPlaying = false;
    await _command(() async => _player?.pause());
  }

  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    if (_closed) return;
    _closed = true;
    final current = _player;
    final candidate = _candidate;
    _player = null;
    _candidate = null;
    current?.removeListener(_changed);
    await Future.wait([
      if (current != null) current.dispose(),
      if (candidate != null && candidate != current) candidate.dispose(),
    ]);
  }

  @override
  void dispose() {
    unawaited(close());
    super.dispose();
  }
}
