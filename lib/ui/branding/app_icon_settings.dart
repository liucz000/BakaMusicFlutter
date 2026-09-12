import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../rust/wallpaper.dart';

const defaultAppLogoAsset = 'assets/branding/logo.png';

enum AppIconTarget { startup, desktop }

@immutable
class AppIconState {
  const AppIconState({this.asset, this.imagePath, this.revision = 0});

  final String? asset;
  final String? imagePath;
  final int revision;
  bool get missing => asset != null && imagePath == null;

  static final _pattern = RegExp(r'^app-icon-[a-f0-9]{64}\.png$');
  static bool validAsset(Object? asset) =>
      asset is String && asset.length == 77 && _pattern.hasMatch(asset);
}

/// The startup logo is a local copy, not a photo-library path. Save the new
/// preference before publishing UI state, then retire only owned old copies.
/// Desktop shortcuts are a separate, explicit system action, never a claim
/// that the package icon or OS launch screen has changed.
class AppIconSettings extends ValueNotifier<AppIconState> {
  AppIconSettings({
    this.target = AppIconTarget.startup,
    AppearanceImageStore? store,
    Future<bool> Function(String)? writePreference,
  }) : _store =
           store ??
           NativeAppIconStore(desktop: target == AppIconTarget.desktop),
       _writePreference = writePreference ?? ((json) => _write(target, json)),
       super(const AppIconState());

  static final instance = AppIconSettings();
  static final desktopInstance = AppIconSettings(target: AppIconTarget.desktop);
  static const startupPreferenceKey = 'appearance.startupLogo.v1';
  static const desktopPreferenceKey = 'appearance.desktopIcon.v1';
  final AppIconTarget target;
  String get preferenceKey => _keyFor(target);
  static String _keyFor(AppIconTarget target) => target == AppIconTarget.startup
      ? startupPreferenceKey
      : desktopPreferenceKey;
  final AppearanceImageStore _store;
  final Future<bool> Function(String) _writePreference;
  Future<void> _pending = Future.value();

  static Future<bool> _write(AppIconTarget target, String json) async =>
      (await SharedPreferences.getInstance()).setString(_keyFor(target), json);

  Future<void> _serialized(Future<void> Function() action) {
    final result = _pending.then((_) => action());
    _pending = result.catchError((Object _) {});
    return result;
  }

  Future<void> _cleanup(String? keep) async {
    try {
      await _store.prune(keep);
    } catch (_) {
      // Retry on restore; cleanup is not a failed preference transaction.
    }
  }

  Future<void> restore() => _serialized(() async {
    String? asset;
    try {
      final saved = (await SharedPreferences.getInstance()).getString(
        preferenceKey,
      );
      if (saved != null) {
        final record = jsonDecode(saved) as Map<String, dynamic>;
        final candidate = record['asset'];
        // Only an explicit null means the user restored the default. A missing
        // or invalid identity is corruption, not permission to prune old copies.
        if (!record.containsKey('asset') ||
            (candidate != null && !AppIconState.validAsset(candidate))) {
          throw const FormatException('Invalid app icon preference');
        }
        asset = candidate as String?;
      }
    } catch (_) {
      // Cosmetic state must never prevent startup or discard recoverable files.
      value = const AppIconState();
      return;
    }
    String? path;
    if (asset != null) {
      try {
        path = await _store.resolve(asset);
      } catch (_) {
        // Missing files or an unavailable native bridge use the bundled logo.
      }
    }
    value = AppIconState(
      asset: asset,
      imagePath: path,
      revision: value.revision + 1,
    );
    await _cleanup(asset);
  });

  Future<void> importImage(String source) => _serialized(() async {
    final previous = value;
    try {
      final asset = await _store.importImage(source);
      if (!AppIconState.validAsset(asset)) {
        throw const WallpaperException('wallpaper_asset');
      }
      final path = await _store.resolve(asset);
      if (path == null) throw const WallpaperException('wallpaper_io');
      await _persist(asset);
      value = AppIconState(
        asset: asset,
        imagePath: path,
        revision: previous.revision + 1,
      );
      await _cleanup(asset);
    } catch (_) {
      await _cleanup(previous.asset);
      rethrow;
    }
  });

  Future<void> reset() => _serialized(() async {
    await _persist(null);
    value = AppIconState(revision: value.revision + 1);
    await _cleanup(null);
  });

  Future<void> _persist(String? asset) async {
    final json = jsonEncode({'asset': asset});
    final saved = await _writePreference(json);
    if (!saved) {
      throw const WallpaperException('wallpaper_preferences');
    }
  }

  /// Read the normalized PNG for an explicit platform action, never the user's
  /// original photo. Bound the read even if a stored file has become damaged.
  Future<Uint8List> desktopImageBytes() async {
    await _pending;
    if (value.missing) throw const WallpaperException('wallpaper_asset');
    final path = value.imagePath;
    if (path == null) {
      final data = await rootBundle.load(defaultAppLogoAsset);
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    }
    final file = await File(path).open();
    try {
      const limit = 2 * 1024 * 1024;
      if (await file.length() > limit) {
        throw const WallpaperException('wallpaper_size');
      }
      final bytes = await file.read(limit + 1);
      if (bytes.isEmpty || bytes.length > limit) {
        throw const WallpaperException('wallpaper_size');
      }
      return bytes;
    } finally {
      await file.close();
    }
  }
}
