import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

import 'wallpaper_settings.dart';

/// Platform selection only. Validation, normalization and storage remain Rust.
class WallpaperPhotoPicker {
  static Future<String?> pick() async {
    if (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS) {
      final platform = ImagePickerPlatform.instance;
      if (platform is ImagePickerAndroid) {
        platform.useAndroidPhotoPicker = true;
      }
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

  /// Android can destroy the activity while the system photo UI is open.
  /// Call after settings restore so a recovered choice is not overwritten.
  static Future<void> recoverLostSelection({
    WallpaperSettings? settings,
  }) async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    final response = await ImagePicker().retrieveLostData();
    if (response.exception != null) throw response.exception!;
    final files = response.files;
    if (files != null && files.isNotEmpty) {
      await (settings ?? WallpaperSettings.instance).importImage(
        files.first.path,
      );
    }
  }
}
