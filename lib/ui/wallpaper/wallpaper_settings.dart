import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../rust/wallpaper.dart';

enum WallpaperFit { cover, contain }

@immutable
class WallpaperOptions {
  const WallpaperOptions({
    this.asset,
    this.enabled = false,
    this.blur = 8,
    this.scrim = .72,
    this.fit = WallpaperFit.cover,
  });

  final String? asset;
  final bool enabled;
  final double blur;
  final double scrim;
  final WallpaperFit fit;

  static const minScrim = .45;
  static const maxScrim = .9;
  static const maxBlur = 24.0;
  static final _assetPattern = RegExp(r'^wallpaper-[a-f0-9]{64}\.png$');

  WallpaperOptions copyWith({
    String? asset,
    bool clearImage = false,
    bool? enabled,
    double? blur,
    double? scrim,
    WallpaperFit? fit,
  }) => WallpaperOptions(
    asset: clearImage ? null : asset ?? this.asset,
    enabled: clearImage ? false : enabled ?? this.enabled,
    blur: blur ?? this.blur,
    scrim: scrim ?? this.scrim,
    fit: fit ?? this.fit,
  );

  Map<String, Object?> toJson() => {
    'asset': asset,
    'enabled': enabled,
    'blur': blur,
    'scrim': scrim,
    'fit': fit.name,
  };

  factory WallpaperOptions.fromJson(Map<String, dynamic> json) {
    double number(String key, double fallback, double min, double max) {
      final raw = json[key];
      return raw is num && raw.isFinite
          ? raw.toDouble().clamp(min, max)
          : fallback;
    }

    final rawAsset = json['asset'];
    final asset =
        rawAsset is String &&
            rawAsset.length == 78 &&
            _assetPattern.hasMatch(rawAsset)
        ? rawAsset
        : null;
    return WallpaperOptions(
      asset: asset,
      enabled: asset != null && json['enabled'] == true,
      blur: number('blur', 8, 0, maxBlur),
      scrim: number('scrim', .72, minScrim, maxScrim),
      fit:
          WallpaperFit.values
              .where((fit) => fit.name == json['fit'])
              .firstOrNull ??
          WallpaperFit.cover,
    );
  }
}

@immutable
class WallpaperState {
  const WallpaperState({
    this.options = const WallpaperOptions(),
    this.imagePath,
    this.imageRevision = 0,
  });

  final WallpaperOptions options;
  final String? imagePath;
  // Recreate a failed Image stream when the same content is imported again.
  // This is a runtime token, not a persisted container/file identity.
  final int imageRevision;
  bool get active => options.enabled && imagePath != null;
  bool get missing => options.asset != null && imagePath == null;
}

/// Serialized transactions: publish image -> persist preference -> update UI
/// -> retire old images. Disabling retains the image; removing clears only the
/// app's copy. Cleanup failure is retried on restore, never a failed UI save.
class WallpaperSettings extends ValueNotifier<WallpaperState> {
  WallpaperSettings({
    WallpaperStore? store,
    Future<bool> Function(String)? writePreference,
  }) : _store = store ?? NativeWallpaperStore(),
       _writePreference = writePreference ?? _write,
       super(const WallpaperState());

  static final instance = WallpaperSettings();
  static const preferenceKey = 'appearance.wallpaper.v1';
  final WallpaperStore _store;
  final Future<bool> Function(String) _writePreference;
  Future<void> _pending = Future.value();

  static Future<bool> _write(String json) async =>
      (await SharedPreferences.getInstance()).setString(preferenceKey, json);

  Future<void> _serialized(Future<void> Function() operation) {
    final result = _pending.then((_) => operation());
    _pending = result.catchError((Object _) {});
    return result;
  }

  Future<void> _cleanup(String? keep) async {
    try {
      await _store.prune(keep);
    } catch (_) {
      // A transient cleanup error must not undo a successfully saved image.
      // No personal paths or source filenames are logged.
    }
  }

  Future<void> restore() => _serialized(() async {
    var options = const WallpaperOptions();
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(preferenceKey);
      if (saved != null) {
        options = WallpaperOptions.fromJson(
          jsonDecode(saved) as Map<String, dynamic>,
        );
      }
    } catch (_) {
      value = const WallpaperState();
      // Preserve assets if preferences are unreadable; a cosmetic setting
      // should neither block startup nor destroy a recoverable old copy.
      return;
    }
    String? path;
    if (options.asset != null) {
      try {
        path = await _store.resolve(options.asset!);
      } catch (_) {
        // Missing/corrupt files or an unavailable native bridge use solid UI.
      }
    }
    value = WallpaperState(
      options: options,
      imagePath: path,
      imageRevision: value.imageRevision + 1,
    );
    await _cleanup(options.asset);
  });

  Future<void> importImage(String source) => _serialized(() async {
    final previous = value;
    try {
      final asset = await _store.importImage(source);
      final path = await _store.resolve(asset);
      if (path == null) throw const WallpaperException('wallpaper_io');
      final options = previous.options.copyWith(asset: asset, enabled: true);
      await _persist(options);
      value = WallpaperState(
        options: options,
        imagePath: path,
        imageRevision: previous.imageRevision + 1,
      );
      await _cleanup(asset);
    } catch (_) {
      await _cleanup(previous.options.asset);
      rethrow;
    }
  });

  /// Only presentation values change here. Image identity is managed by the
  /// import/remove transactions so queued slider updates never revive an image.
  Future<void> adjust({
    bool? enabled,
    double? blur,
    double? scrim,
    WallpaperFit? fit,
  }) => _serialized(() async {
    if (enabled == true && value.imagePath == null) {
      throw const WallpaperException('wallpaper_asset');
    }
    final next = WallpaperOptions.fromJson(
      value.options
          .copyWith(enabled: enabled, blur: blur, scrim: scrim, fit: fit)
          .toJson(),
    );
    await _persist(next);
    value = WallpaperState(
      options: next,
      imagePath: value.imagePath,
      imageRevision: value.imageRevision,
    );
  });

  Future<void> remove() => _serialized(() async {
    final options = value.options.copyWith(clearImage: true);
    await _persist(options);
    value = WallpaperState(
      options: options,
      imageRevision: value.imageRevision,
    );
    await _cleanup(null);
  });

  Future<void> _persist(WallpaperOptions options) async {
    if (!await _writePreference(jsonEncode(options.toJson()))) {
      throw const WallpaperException('wallpaper_preferences');
    }
  }
}
