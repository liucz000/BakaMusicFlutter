import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'native_library.dart';

class NativeWebDav {
  static Future<String?> transfer({
    required String url,
    required String username,
    required String password,
    String? payload,
  }) {
    final input = jsonEncode({
      'url': url,
      'username': username,
      'password': password,
      'operation': payload == null ? 'restore' : 'backup',
      'payload': payload,
    });
    return Isolate.run(() => _transfer(input));
  }

  static String? _transfer(String json) {
    final lib = bakaNativeLibrary;
    final call = lib
        .lookupFunction<
          Pointer<Utf8> Function(Pointer<Utf8>),
          Pointer<Utf8> Function(Pointer<Utf8>)
        >('baka_webdav');
    final free = lib
        .lookupFunction<
          Void Function(Pointer<Utf8>),
          void Function(Pointer<Utf8>)
        >('baka_string_free');
    final error = lib
        .lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
          'baka_last_error',
        );
    final input = json.toNativeUtf8();
    Pointer<Utf8> output = nullptr;
    try {
      output = call(input);
      if (output == nullptr) {
        output = error();
        throw StateError(
          output == nullptr ? 'WebDAV failed' : output.toDartString(),
        );
      }
      return (jsonDecode(output.toDartString())
              as Map<String, dynamic>)['payload']
          as String?;
    } finally {
      malloc.free(input);
      if (output != nullptr) free(output);
    }
  }
}
