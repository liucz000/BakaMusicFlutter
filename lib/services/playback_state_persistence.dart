import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Keep the isolate closure outside the service: capturing its instance also
// captures stream subscriptions and timers, which are not isolate-sendable.
Future<String> _encodeSnapshot(Map<String, dynamic> state) =>
    Isolate.run(() => jsonEncode(state));

/// Platform persistence only; queue and playback policy remain in Rust.
class PlaybackStatePersistence with WidgetsBindingObserver {
  PlaybackStatePersistence({
    required this.snapshot,
    required Stream<bool> playingStream,
    Future<void> Function(String)? write,
  }) : _write = write ?? _writePreferences {
    WidgetsBinding.instance.addObserver(this);
    _playingSubscription = playingStream.listen((playing) {
      _timer?.cancel();
      if (playing) {
        _timer = Timer.periodic(const Duration(seconds: 2), (_) {
          unawaited(save());
        });
      } else {
        unawaited(save());
      }
    });
  }

  static const prefsKey = 'player.state.v1';
  static const localPrefsKey = 'player.local.state.v1';
  static const queueOwnerPrefsKey = 'player.queue.owner.v1';
  static const progressPrefsKey = 'player.progress.v1';
  static const localProgressPrefsKey = 'player.local.progress.v1';
  final Map<String, dynamic>? Function() snapshot;
  final Future<void> Function(String) _write;
  late final StreamSubscription<bool> _playingSubscription;
  Timer? _timer;
  Future<void> _tail = Future<void>.value();
  Future<void> flush() => _tail;

  static Future<void> _writePreferences(String encoded) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefsKey, encoded);
  }

  Future<void> save() {
    // Capture track + position together, before any asynchronous work. Queue
    // writes in order so an older isolate result never replaces newer progress.
    try {
      final state = snapshot();
      if (state == null) return _tail;
      _tail = _tail.then((_) async {
        try {
          final encoded = await _encodeSnapshot(state);
          await _write(encoded);
        } catch (_) {
          // Persistence failures must not interrupt audio or later saves.
        }
      });
    } catch (_) {
      // The native snapshot may be unavailable during startup/shutdown.
    }
    return _tail;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) unawaited(save());
  }

  Future<void> dispose() async {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    await _playingSubscription.cancel();
    await _tail;
  }
}
