import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum PlayerBackgroundStyle { coverSoft, flowing }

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
