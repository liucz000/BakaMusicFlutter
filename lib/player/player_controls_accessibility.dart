import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android's general accessibility flag also includes automation services.
/// Use actual touch exploration for player controls, retaining the framework
/// fallback on other platforms or when the native channel is unavailable.
class PlayerControlsAccessibility extends ChangeNotifier {
  PlayerControlsAccessibility() {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      unawaited(_initialize());
    }
  }

  static final _androidEvents = const EventChannel(
    'cc.baka.music/player_controls_accessibility',
  ).receiveBroadcastStream().cast<bool>();

  StreamSubscription<bool>? _subscription;
  bool? _touchExploration;
  bool _disposed = false;

  Future<void> _initialize() async {
    try {
      final initial = await const MethodChannel(
        'cc.baka.music/player_controls_accessibility_state',
      ).invokeMethod<bool>('isTouchExplorationEnabled');
      if (_disposed || initial == null) return;
      _update(initial);
      _subscription = _androidEvents.listen(
        _update,
        onError: (Object _) => _update(null),
      );
    } on MissingPluginException {
      // Keep the framework's accessibility behavior on unsupported hosts.
    } on PlatformException {
      // An unavailable native reading must not disable accessible controls.
    }
  }

  bool keepsControlsVisible(bool accessibleNavigation) =>
      _touchExploration ?? accessibleNavigation;

  void _update(bool? value) {
    if (_disposed || _touchExploration == value) return;
    _touchExploration = value;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}
