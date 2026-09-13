// LyricClock —— 唯一时间源（PORTING §5 关键约定：整页共享一个
// ValueNotifier<Duration>，行内所有词监听同一个；退化成每词一个 notifier
// 就是 CyreneMusic 卡拉OK面板重绘驱动坏掉的开端）。
//
// 外推语义（PORTING §2.2，上游调过的数值不要重猜）：
//   播放器 position 约 200ms 才更新一次，逐字填充靠外推补帧；
//   同步暂缺时最多外推 500ms 后冻结；只有新的播放器采样负责校正/seek。

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'native_lyric_timeline.dart';

/// 纯函数，可单测。
Duration extrapolatePosition({
  required Duration lastPosition,
  required DateTime lastSync,
  required DateTime now,
  required bool isPlaying,
  double speed = 1,
  Duration maxExtrapolate = const Duration(milliseconds: 500),
}) {
  if (!isPlaying) return lastPosition;
  final since = now.difference(lastSync);
  if (since <= Duration.zero) return lastPosition;
  return Duration(
    microseconds:
        (NativeLyricMath.desktopClock(
                  lastPosition.inMicroseconds / 1000,
                  (since < maxExtrapolate ? since : maxExtrapolate)
                          .inMicroseconds /
                      1000,
                  speed,
                  0,
                ) *
                1000)
            .round(),
  );
}

class LyricClock {
  LyricClock() {
    position.addListener(_syncLyricPosition);
  }

  final ValueNotifier<Duration> position = ValueNotifier(Duration.zero);
  final ValueNotifier<Duration> lyricPosition = ValueNotifier(Duration.zero);
  ValueListenable<int>? _offset;
  bool _lyricsVisible = true;

  bool get lyricsVisible => _lyricsVisible;

  /// The audio clock remains live for the seek thumb. Only the completely
  /// hidden lyric page suspends its presentation notifications and Rust work.
  void setLyricsVisible(bool visible) {
    if (_lyricsVisible == visible) return;
    _lyricsVisible = visible;
    if (visible) _syncLyricPosition();
  }

  void _syncLyricPosition() {
    if (!_lyricsVisible) return;
    lyricPosition.value = Duration(
      microseconds: NativeLyricMath.offsetPosition(
        position.value.inMicroseconds,
        _offset?.value ?? 0,
        false,
      ),
    );
  }

  Duration audioPositionForLyric(Duration lyricTime) => Duration(
    microseconds: NativeLyricMath.offsetPosition(
      lyricTime.inMicroseconds,
      _offset?.value ?? 0,
      true,
    ),
  );

  Ticker? _ticker;
  Duration _lastPlayerPosition = Duration.zero;
  DateTime _lastSync = DateTime.now();
  bool _isPlaying = false;
  Duration _sampleCorrection = Duration.zero;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<double>? _speedSub;
  double _speed = 1;

  /// 接播放器：position 高频流 + 播放态流（PlayerService 已暴露）。
  void bind({
    required Stream<Duration> positionStream,
    required Stream<bool> playingStream,
    Duration initialPosition = Duration.zero,
    bool initialPlaying = false,
    Stream<double>? speedStream,
    double initialSpeed = 1,
    ValueListenable<int>? offsetMs,
  }) {
    _offset?.removeListener(_syncLyricPosition);
    _offset = offsetMs;
    _offset?.addListener(_syncLyricPosition);
    _positionSub?.cancel();
    _playingSub?.cancel();
    _speedSub?.cancel();
    _speed = initialSpeed;
    _speedSub = speedStream?.listen((speed) {
      if (speed == _speed) return;
      _lastPlayerPosition = position.value;
      _lastSync = DateTime.now();
      _sampleCorrection = Duration.zero;
      _speed = speed;
    });
    _sampleCorrection = Duration.zero;
    _lastPlayerPosition = initialPosition;
    _isPlaying = initialPlaying;
    _lastSync = DateTime.now();
    position.value = initialPosition;
    _syncLyricPosition();
    _positionSub = positionStream.listen((p) {
      final now = DateTime.now();
      final delta = position.value - p;
      // Preserve continuity for routine sample jitter; seeks snap immediately.
      _sampleCorrection = _isPlaying && delta.inMilliseconds.abs() < 250
          ? delta
          : Duration.zero;
      _lastPlayerPosition = p;
      _lastSync = now;
      if (_sampleCorrection == Duration.zero) position.value = p;
    });
    _playingSub = playingStream.listen((playing) {
      if (playing == _isPlaying) return;
      _lastPlayerPosition = position.value;
      _sampleCorrection = Duration.zero;
      _isPlaying = playing;
      _lastSync = DateTime.now();
      if (playing) {
        if (_ticker != null && !_ticker!.isActive) _ticker!.start();
      } else {
        _ticker?.stop();
      }
    });
  }

  void start(TickerProvider provider) {
    _ticker ??= provider.createTicker(_onTick);
    if (_isPlaying && !_ticker!.isActive) _ticker!.start();
  }

  void dispose() {
    _offset?.removeListener(_syncLyricPosition);
    position.removeListener(_syncLyricPosition);
    lyricPosition.dispose();
    _speedSub?.cancel();
    _ticker?.dispose();
    _positionSub?.cancel();
    _playingSub?.cancel();
    position.dispose();
  }

  void _onTick(Duration elapsed) {
    final now = DateTime.now();
    final raw = extrapolatePosition(
      lastPosition: _lastPlayerPosition,
      lastSync: _lastSync,
      now: now,
      isPlaying: _isPlaying,
      speed: _speed,
    );
    final blend = (now.difference(_lastSync).inMicroseconds / 300000).clamp(
      0.0,
      1.0,
    );
    position.value =
        raw +
        Duration(
          microseconds: (_sampleCorrection.inMicroseconds * (1 - blend))
              .round(),
        );
  }
}
