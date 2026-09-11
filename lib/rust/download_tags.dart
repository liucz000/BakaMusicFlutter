import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Native transactional tagging, always off the UI isolate.
Future<void> writeDownloadTags({
  required String path,
  required String title,
  required String artist,
  String? album,
  String? albumArtist,
  String? lyrics,
  Uint8List? cover,
}) => Isolate.run(() {
  final name = Platform.isAndroid || Platform.isLinux
      ? 'libbaka_ffi.so'
      : Platform.isMacOS
      ? 'libbaka_ffi.dylib'
      : 'baka_ffi.dll';
  final library = DynamicLibrary.open(name);
  final write = library
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Utf8>),
        Pointer<Utf8> Function(Pointer<Utf8>)
      >('baka_write_download_tags');
  final free = library
      .lookupFunction<
        Void Function(Pointer<Utf8>),
        void Function(Pointer<Utf8>)
      >('baka_string_free');
  final error = library
      .lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
        'baka_last_error',
      );
  final input = jsonEncode({
    'path': path,
    'title': title,
    'artist': artist,
    'album': album,
    'album_artist': albumArtist,
    'lyrics': lyrics,
    'cover_base64': cover == null ? null : base64Encode(cover),
  }).toNativeUtf8();
  try {
    final result = write(input);
    if (result == nullptr) {
      final message = error();
      try {
        throw FileSystemException(
          message == nullptr
              ? 'Native tag writer failed'
              : message.toDartString(),
          path,
        );
      } finally {
        if (message != nullptr) free(message);
      }
    }
    free(result);
  } finally {
    malloc.free(input);
  }
});
