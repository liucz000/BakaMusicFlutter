import 'package:baka_music/l10n/strings.dart';

import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../rust/native_library.dart';

class DownloadDirectory {
  static const _channel = MethodChannel('cc.baka.music/documents');
  // The playback engine can start Dart before an Activity exists.
  static const _storageChannel = MethodChannel('cc.baka.music/downloadStorage');

  static bool get supportsPicker => Platform.isAndroid;

  /// A cancelled system picker leaves the current download path unchanged.
  static Future<String?> pick() =>
      _channel.invokeMethod<String>('pickDownloadDirectory');

  static Future<String> defaultPath() =>
      defaultPathForPlatform(Platform.operatingSystem);

  /// Uses the filesystem platform, independently of Flutter's UI overrides.
  /// Exposed so host tests can verify each platform's directory contract.
  @visibleForTesting
  static Future<String> defaultPathForPlatform(String operatingSystem) async {
    final paths = operatingSystem == 'windows' ? p.windows : p.posix;
    if (operatingSystem == 'android') {
      final info = await storageInfo();
      return paths.join(info!['music'] as String, 'BakaMusic');
    }
    if (operatingSystem == 'ios') {
      // Resolve the current sandbox through the OS; never derive it by walking
      // above Documents or cache an installation-specific container path.
      final support = await getApplicationSupportDirectory();
      return paths.join(support.path, 'Music', 'BakaMusic');
    }
    final documents = await getApplicationDocumentsDirectory();
    return paths.join(paths.dirname(documents.path), 'Music', 'BakaMusic');
  }

  static Future<void>? _accessRequest;

  /// Read-only metadata provided for the entire lifetime of the Android engine.
  static Future<Map<String, dynamic>?> storageInfo() =>
      _storageChannel.invokeMapMethod<String, dynamic>('downloadStorageInfo');

  static Future<void> requestAccess() => _accessRequest ??= _requestAccess()
      .whenComplete(() => _accessRequest = null);

  static Future<void> _requestAccess() async {
    if (!Platform.isAndroid) return;
    final info = await storageInfo();
    final permission = (info!['sdk'] as int) >= 30
        ? Permission.manageExternalStorage
        : Permission.storage;
    if (!await permission.isGranted && !await permission.request().isGranted) {
      throw FileSystemException(tr("请授予存储访问权限后重试"));
    }
  }

  static Future<String> prepare(String path) => Isolate.run(() {
    final library = bakaNativeLibrary;
    final prepare = library
        .lookupFunction<
          Pointer<Utf8> Function(Pointer<Utf8>),
          Pointer<Utf8> Function(Pointer<Utf8>)
        >('baka_prepare_download_directory');
    final free = library
        .lookupFunction<
          Void Function(Pointer<Utf8>),
          void Function(Pointer<Utf8>)
        >('baka_string_free');
    final error = library
        .lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
          'baka_last_error',
        );
    final input = path.toNativeUtf8();
    try {
      final result = prepare(input);
      if (result == nullptr) {
        final message = error();
        try {
          throw FileSystemException(message.toDartString(), path);
        } finally {
          free(message);
        }
      }
      try {
        return result.toDartString();
      } finally {
        free(result);
      }
    } finally {
      malloc.free(input);
    }
  });
}
