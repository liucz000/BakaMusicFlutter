import 'package:baka_music/l10n/strings.dart';

import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../rust/native_library.dart';

class DownloadDirectory {
  static const _channel = MethodChannel('cc.baka.music/documents');

  static bool get supportsPicker => Platform.isAndroid;

  /// A cancelled system picker leaves the current download path unchanged.
  static Future<String?> pick() =>
      _channel.invokeMethod<String>('pickDownloadDirectory');

  static Future<String> defaultPath() async {
    if (Platform.isAndroid) {
      final info = await _channel.invokeMapMethod<String, dynamic>(
        'downloadStorageInfo',
      );
      return p.join(info!['music'] as String, 'BakaMusic');
    }
    final music = await getApplicationDocumentsDirectory();
    return p.join(music.parent.path, 'Music', 'BakaMusic');
  }

  static Future<void>? _accessRequest;

  static Future<void> requestAccess() => _accessRequest ??= _requestAccess()
      .whenComplete(() => _accessRequest = null);

  static Future<void> _requestAccess() async {
    if (!Platform.isAndroid) return;
    final info = await _channel.invokeMapMethod<String, dynamic>(
      'downloadStorageInfo',
    );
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
