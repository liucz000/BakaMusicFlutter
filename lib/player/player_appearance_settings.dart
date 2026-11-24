import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum PlayerBackgroundStyle { coverSoft, flowing }

enum PlayerCoverStyle { classic, immersive, realtimePv }

/// Shared across local/online playback and both player settings entry points.
class PlayerControlsSettings extends ValueNotifier<bool> {
  PlayerControlsSettings() : super(true);

  static final instance = PlayerControlsSettings();
  static const preferenceKey = 'player.lyricsAutoHideControls.v1';
  Future<void>? _initialization;
  Future<void>? _pending;

  Future<void> initialize() => _initialization ??= _restore().catchError((
    Object error,
    StackTrace stack,
  ) {
    _initialization = null;
    Error.throwWithStackTrace(error, stack);
  });

  Future<void> _restore() async {
    final preferences = await SharedPreferences.getInstance();
    final stored = preferences.get(preferenceKey);
    value = stored is bool ? stored : true;
  }

  Future<void> setEnabled(bool enabled) {
    late final Future<void> operation;
    operation = (_pending?.catchError((Object _) {}) ?? Future<void>.value())
        .then((_) async {
          try {
            await initialize();
            if (value == enabled) return;
            final preferences = await SharedPreferences.getInstance();
            if (!await preferences.setBool(preferenceKey, enabled)) {
              throw StateError('Could not save lyric controls preference');
            }
            value = enabled;
          } finally {
            if (identical(_pending, operation)) _pending = null;
          }
        });
    _pending = operation;
    return operation;
  }
}

class PlayerLyricsHeaderSettings extends ValueNotifier<bool> {
  PlayerLyricsHeaderSettings() : super(true);

  static final instance = PlayerLyricsHeaderSettings();
  static const preferenceKey = 'player.immersiveLyricsHeader.v1';
  Future<void>? _initialization;
  Future<void>? _pending;

  Future<void> initialize() => _initialization ??= _restore().catchError((
    Object error,
    StackTrace stack,
  ) {
    _initialization = null;
    Error.throwWithStackTrace(error, stack);
  });

  Future<void> _restore() async {
    final preferences = await SharedPreferences.getInstance();
    final stored = preferences.get(preferenceKey);
    value = stored is bool ? stored : true;
  }

  Future<void> setEnabled(bool enabled) {
    late final Future<void> operation;
    operation = (_pending?.catchError((Object _) {}) ?? Future<void>.value())
        .then((_) async {
          try {
            await initialize();
            if (value == enabled) return;
            final preferences = await SharedPreferences.getInstance();
            if (!await preferences.setBool(preferenceKey, enabled)) {
              throw StateError(
                'Could not save immersive lyric header preference',
              );
            }
            value = enabled;
          } finally {
            if (identical(_pending, operation)) _pending = null;
          }
        });
    _pending = operation;
    return operation;
  }
}

class PlayerCoverSettings extends ValueNotifier<PlayerCoverStyle> {
  PlayerCoverSettings() : super(PlayerCoverStyle.classic);

  static final instance = PlayerCoverSettings();
  static const preferenceKey = 'player.cover.v1';
  Future<void>? _initialization;
  Future<void>? _pending;

  Future<void> initialize() => _initialization ??= _restore().catchError((
    Object error,
    StackTrace stack,
  ) {
    _initialization = null;
    Error.throwWithStackTrace(error, stack);
  });

  Future<void> _restore() async {
    final preferences = await SharedPreferences.getInstance();
    final stored = preferences.get(preferenceKey);
    value =
        PlayerCoverStyle.values
            .where((style) => style.name == stored)
            .firstOrNull ??
        PlayerCoverStyle.classic;
  }

  Future<void> setCover(PlayerCoverStyle style) {
    late final Future<void> operation;
    operation = (_pending?.catchError((Object _) {}) ?? Future<void>.value())
        .then((_) async {
          try {
            await initialize();
            if (value == style) return;
            final preferences = await SharedPreferences.getInstance();
            if (!await preferences.setString(preferenceKey, style.name)) {
              throw StateError('Could not save player cover');
            }
            value = style;
          } finally {
            if (identical(_pending, operation)) _pending = null;
          }
        });
    _pending = operation;
    return operation;
  }
}

class PlayerAppearanceSettings extends ValueNotifier<PlayerBackgroundStyle> {
  PlayerAppearanceSettings() : super(PlayerBackgroundStyle.flowing);

  static final instance = PlayerAppearanceSettings();
  static const preferenceKey = 'player.background.v1';
  Future<void>? _initialization;
  Future<void>? _pending;

  Future<void> initialize() => _initialization ??= _restore().catchError((
    Object error,
    StackTrace stack,
  ) {
    _initialization = null;
    Error.throwWithStackTrace(error, stack);
  });

  Future<void> _restore() async {
    final preferences = await SharedPreferences.getInstance();
    final stored = preferences.get(preferenceKey);
    value =
        PlayerBackgroundStyle.values
            .where((style) => style.name == stored)
            .firstOrNull ??
        PlayerBackgroundStyle.flowing;
  }

  Future<void> setBackground(PlayerBackgroundStyle style) {
    late final Future<void> operation;
    operation = (_pending?.catchError((Object _) {}) ?? Future<void>.value())
        .then((_) async {
          try {
            await initialize();
            if (value == style) return;
            final preferences = await SharedPreferences.getInstance();
            if (!await preferences.setString(preferenceKey, style.name)) {
              throw StateError('Could not save player background');
            }
            value = style;
          } finally {
            if (identical(_pending, operation)) _pending = null;
          }
        });
    _pending = operation;
    return operation;
  }
}
