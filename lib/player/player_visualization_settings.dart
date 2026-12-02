import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum PlayerVisualizationStyle {
  off,
  wave,
  segmented,
  flow,
  mirrored,
  particles,
  strings,
  bars,
  ripple,
  cover,
}

@immutable
class PlayerVisualizationOptions {
  const PlayerVisualizationOptions({
    this.style = PlayerVisualizationStyle.wave,
    this.blurEnabled = false,
    double height = 100,
    double blur = 0,
    double opacity = 100,
  }) : height = height >= 50 ? (height <= 200 ? height : 200) : 50,
       blur = blur >= 0 ? (blur <= 40 ? blur : 40) : 0,
       opacity = opacity >= 20 ? (opacity <= 100 ? opacity : 100) : 20;

  final PlayerVisualizationStyle style;
  final bool blurEnabled;
  final double height;
  final double blur;
  final double opacity;

  PlayerVisualizationOptions copyWith({
    PlayerVisualizationStyle? style,
    bool? blurEnabled,
    double? height,
    double? blur,
    double? opacity,
  }) => PlayerVisualizationOptions(
    style: style ?? this.style,
    blurEnabled: blurEnabled ?? this.blurEnabled,
    height: height ?? this.height,
    blur: blur ?? this.blur,
    opacity: opacity ?? this.opacity,
  );

  Map<String, Object> toJson() => {
    'version': 1,
    'style': style.name,
    'blurEnabled': blurEnabled,
    'height': height,
    'blur': blur,
    'opacity': opacity,
  };

  factory PlayerVisualizationOptions.fromJson(Map<String, dynamic> json) {
    if (json['version'] != 1) return const PlayerVisualizationOptions();
    double number(String key, double fallback) {
      final value = json[key];
      return value is num && value.isFinite ? value.toDouble() : fallback;
    }

    return PlayerVisualizationOptions(
      style:
          PlayerVisualizationStyle.values
              .where((s) => s.name == json['style'])
              .firstOrNull ??
          PlayerVisualizationStyle.wave,
      height: number('height', 100),
      // Earlier records only stored a radius. Preserve an explicit old choice.
      blurEnabled: json['blurEnabled'] is bool
          ? json['blurEnabled'] as bool
          : number('blur', 0) > 0,
      blur: number('blur', 0),
      opacity: number('opacity', 100),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PlayerVisualizationOptions &&
      style == other.style &&
      blurEnabled == other.blurEnabled &&
      height == other.height &&
      blur == other.blur &&
      opacity == other.opacity;
  @override
  int get hashCode => Object.hash(style, blurEnabled, height, blur, opacity);
}

class PlayerVisualizationSettings
    extends ValueNotifier<PlayerVisualizationOptions> {
  PlayerVisualizationSettings() : super(const PlayerVisualizationOptions());
  static final instance = PlayerVisualizationSettings();
  static const preferenceKey = 'player.visualization.v1';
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
    if (stored is! String) return;
    try {
      final decoded = jsonDecode(stored);
      if (decoded is Map<String, dynamic>) {
        value = PlayerVisualizationOptions.fromJson(decoded);
      }
    } on FormatException {
      // Preserve unreadable storage until the listener explicitly saves a choice.
    }
  }

  Future<void> update(PlayerVisualizationOptions options) {
    late final Future<void> operation;
    operation = (_pending?.catchError((Object _) {}) ?? Future<void>.value())
        .then((_) async {
          try {
            await initialize();
            if (value == options) return;
            final preferences = await SharedPreferences.getInstance();
            try {
              if (!await preferences.setString(
                preferenceKey,
                jsonEncode(options.toJson()),
              )) {
                throw StateError('Could not save player visualization');
              }
            } catch (error, stack) {
              // SharedPreferences updates its cache optimistically, including
              // when the platform rejects or throws during a durable write.
              try {
                await preferences.reload();
              } catch (_) {
                // Preserve the original save failure for the caller.
              }
              Error.throwWithStackTrace(error, stack);
            }
            value = options;
          } finally {
            if (identical(_pending, operation)) _pending = null;
          }
        });
    _pending = operation;
    return operation;
  }
}
