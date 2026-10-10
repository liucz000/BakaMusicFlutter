import 'dart:convert';
import 'dart:ffi';

import 'package:ffi/ffi.dart';

import 'native_library.dart';

class NativeSearchText {
  static final _resolve = bakaNativeLibrary
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Utf8>),
        Pointer<Utf8> Function(Pointer<Utf8>)
      >('baka_search_text');
  static final _free = bakaNativeLibrary
      .lookupFunction<
        Void Function(Pointer<Utf8>),
        void Function(Pointer<Utf8>)
      >('baka_string_free');
  static final _folded = <String, String>{};

  static String fold(String text) {
    final cached = _folded.remove(text);
    if (cached != null) {
      _folded[text] = cached;
      return cached;
    }
    final result = _convert(text, lowercase: true);
    if (text.length <= 4096) {
      if (_folded.length >= 2048) _folded.remove(_folded.keys.first);
      _folded[text] = result;
    }
    return result;
  }

  static String simplified(String text) => _convert(text, lowercase: false);

  static String _convert(String text, {required bool lowercase}) {
    if (text.isEmpty) return text;
    final input = jsonEncode({'text': text, 'lowercase': lowercase})
        .toNativeUtf8();
    Pointer<Utf8> output = nullptr;
    try {
      output = _resolve(input);
      if (output == nullptr) throw StateError('Search normalization failed');
      return jsonDecode(output.toDartString()) as String;
    } finally {
      malloc.free(input);
      if (output != nullptr) _free(output);
    }
  }
}
