import 'dart:async';

import 'package:flutter/widgets.dart';

import '../rust/sleep_timer.dart';

class SleepTimerService extends ChangeNotifier with WidgetsBindingObserver {
  SleepTimerService({int Function(int)? command})
    : _command = command ?? NativeSleepTimer.command;

  static final instance = SleepTimerService();
  final int Function(int) _command;
  Future<void> Function()? onElapsed;
  Duration? _remaining;
  Duration? get remaining => _remaining;
  String? _error;
  String? get error => _error;
  Timer? _ticker;
  bool _finishing = false;
  bool _observing = false;
  bool get busy => _finishing;

  void start(int minutes) {
    if (_finishing) return;
    if (minutes < 1 || minutes > 180) throw RangeError.range(minutes, 1, 180);
    if (onElapsed == null) throw StateError('sleep_timer_player_not_ready');
    final milliseconds = _command(minutes);
    _remaining = Duration(milliseconds: milliseconds);
    _error = null;
    if (!_observing) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
    _ticker?.cancel();
    _ticker = Timer.periodic(
      const Duration(seconds: 1),
      (_) => unawaited(check()),
    );
    notifyListeners();
  }

  void cancel() {
    if (_finishing) return;
    _command(-1);
    _stopTicking();
    _remaining = null;
    _error = null;
    notifyListeners();
  }

  Future<void> check() async {
    if (remaining == null || _finishing) return;
    int milliseconds;
    try {
      milliseconds = _command(0);
    } catch (_) {
      milliseconds = 0;
    }
    if (milliseconds > 0) {
      _remaining = Duration(milliseconds: milliseconds);
      notifyListeners();
      return;
    }
    _finishing = true;
    _stopTicking();
    _remaining = null;
    notifyListeners();
    try {
      try {
        _command(-1);
      } catch (_) {
        _error = '定时停止未完成，请手动停止播放';
      }
      await onElapsed?.call();
    } catch (_) {
      _error = '定时停止未完成，请手动停止播放';
      _stopTicking();
      _remaining = null;
    } finally {
      _finishing = false;
      notifyListeners();
    }
  }

  void _stopTicking() {
    _ticker?.cancel();
    _ticker = null;
    if (_observing) {
      WidgetsBinding.instance.removeObserver(this);
      _observing = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(check());
  }

  @override
  void dispose() {
    _stopTicking();
    super.dispose();
  }
}
