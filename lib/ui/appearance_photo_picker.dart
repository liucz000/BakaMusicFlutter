import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum AppearancePhotoPurpose { wallpaper, startupLogo, desktopIcon }

/// Owns the complete pick/import lifecycle. Android has one lost-data mailbox,
/// so persist its destination before opening Photos, not after its result.
/// A recovered icon must never overwrite the user's wallpaper (or vice versa).
class AppearancePhotoPicker {
  static const pendingKey = 'appearance.pendingPhoto.v1';
  static bool _busy = false;

  static Future<bool> choose({
    required AppearancePhotoPurpose purpose,
    required Future<void> Function(String) importImage,
  }) async {
    if (_busy) throw PlatformException(code: 'photo_picker_busy');
    _busy = true;
    SharedPreferences? prefs;
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        prefs = await SharedPreferences.getInstance();
        if (!await prefs.setString(pendingKey, purpose.name)) {
          throw PlatformException(code: 'photo_picker_preferences');
        }
      }
      final path = await _pick();
      if (path == null) return false;
      await importImage(path);
      return true;
    } finally {
      await _clear(prefs);
      _busy = false;
    }
  }

  static Future<String?> _pick() async {
    if (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS) {
      final platform = ImagePickerPlatform.instance;
      if (platform is ImagePickerAndroid) platform.useAndroidPhotoPicker = true;
      return (await ImagePicker().pickImage(
        source: ImageSource.gallery,
        requestFullMetadata: false,
      ))?.path;
    }
    return (await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Images',
          extensions: ['jpg', 'jpeg', 'png', 'webp'],
          mimeTypes: ['image/jpeg', 'image/png', 'image/webp'],
          uniformTypeIdentifiers: [
            'public.jpeg',
            'public.png',
            'org.webmproject.webp',
          ],
        ),
      ],
    ))?.path;
  }

  /// Run once, after both settings have restored. Unclaimed/stale plugin data
  /// is consumed but not assigned to either feature. System cancel is a no-op.
  static Future<void> recover({
    required Future<void> Function(String) importWallpaper,
    required Future<void> Function(String) importStartupLogo,
    required Future<void> Function(String) importDesktopIcon,
  }) async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    if (_busy) throw PlatformException(code: 'photo_picker_busy');
    _busy = true;
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
      final purpose = prefs.get(pendingKey);
      final response = await ImagePicker().retrieveLostData();
      if (response.exception != null) throw response.exception!;
      final files = response.files;
      if (files == null || files.isEmpty) return;
      if (purpose == AppearancePhotoPurpose.wallpaper.name) {
        await importWallpaper(files.first.path);
      } else if (purpose == AppearancePhotoPurpose.startupLogo.name) {
        await importStartupLogo(files.first.path);
      } else if (purpose == AppearancePhotoPurpose.desktopIcon.name) {
        await importDesktopIcon(files.first.path);
      }
    } finally {
      await _clear(prefs);
      _busy = false;
    }
  }

  static Future<void> _clear(SharedPreferences? prefs) async {
    try {
      await prefs?.remove(pendingKey);
    } catch (_) {
      // A new pick overwrites this marker; no selection is inferred without
      // actual plugin lost data. Do not shadow a prior import result/error.
    }
  }
}
