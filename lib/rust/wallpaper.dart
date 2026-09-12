import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'native_library.dart';

class WallpaperException implements Exception {
  const WallpaperException(this.code);
  final String code;

  @override
  String toString() => code;
}

/// Filesystem/image work is separate from UI preference persistence so a
/// failed preference write can retain the old image and clean up the new one.
abstract interface class WallpaperStore {
  Future<String> importImage(String source);
  Future<String?> resolve(String asset);
  Future<void> prune(String? keep);
}

class NativeWallpaperStore implements WallpaperStore {
  NativeWallpaperStore({Future<Directory> Function()? supportDirectory})
    : _supportDirectory = supportDirectory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _supportDirectory;

  Future<Map<String, dynamic>> _run(Map<String, Object?> command) async {
    // Never persist the container's absolute path (not stable across iOS
    // installation/renewal). Only the native content-addressed name is saved.
    final directory = p.join((await _supportDirectory()).path, 'wallpapers');
    return _invokeWallpaper({...command, 'directory': directory});
  }

  @override
  Future<String> importImage(String source) async =>
      (await _run({'operation': 'import', 'source': source}))['asset']
          as String;

  @override
  Future<String?> resolve(String asset) async =>
      (await _run({'operation': 'resolve', 'asset': asset}))['path'] as String?;

  @override
  Future<void> prune(String? keep) async {
    await _run({'operation': 'prune', 'keep': keep});
  }
}

Future<Map<String, dynamic>> _invokeWallpaper(Map<String, Object?> command) =>
    Isolate.run(() {
      final library = bakaNativeLibrary;
      final invoke = library
          .lookupFunction<
            Pointer<Utf8> Function(Pointer<Utf8>),
            Pointer<Utf8> Function(Pointer<Utf8>)
          >('baka_wallpaper');
      final free = library
          .lookupFunction<
            Void Function(Pointer<Utf8>),
            void Function(Pointer<Utf8>)
          >('baka_string_free');
      final lastError = library
          .lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
            'baka_last_error',
          );
      final input = jsonEncode(command).toNativeUtf8();
      try {
        final output = invoke(input);
        if (output == nullptr) {
          final error = lastError();
          try {
            throw WallpaperException(
              error == nullptr ? 'wallpaper_io' : error.toDartString(),
            );
          } finally {
            if (error != nullptr) free(error);
          }
        }
        try {
          return jsonDecode(output.toDartString()) as Map<String, dynamic>;
        } finally {
          free(output);
        }
      } finally {
        malloc.free(input);
      }
    });
