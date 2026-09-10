import 'dart:async';

import 'package:flutter/foundation.dart';

/// Idle timeout is independent of frame/position updates. Holding a pointer,
/// pausing, or accessibility navigation keeps controls available.
class ImmersiveControlsController extends ChangeNotifier {
  ImmersiveControlsController({this.delay = const Duration(seconds: 5)});
  final Duration delay;
  Timer? _timer;
  bool _playing = false;
  bool _enabled = true;
  bool _visible = true;
  int _pointers = 0;
  bool get visible => _visible;

  void _show() {
    if (!_visible) {
      _visible = true;
      notifyListeners();
    }
  }

  void _arm() {
    _timer?.cancel();
    if (!_playing || !_enabled || _pointers > 0) return;
    _timer = Timer(delay, () {
      _visible = false;
      notifyListeners();
    });
  }

  void setPlaying(bool value) {
    if (_playing == value) return;
    _playing = value;
    if (!value) _show();
    _arm();
  }

  void setEnabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    if (!value) _show();
    _arm();
  }

  void activity() {
    _show();
    _arm();
  }

  void pointerDown() {
    _pointers++;
    _timer?.cancel();
    _show();
  }

  void pointerUp() {
    if (_pointers > 0) _pointers--;
    _arm();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
