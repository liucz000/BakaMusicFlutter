import 'package:baka_music/l10n/strings.dart';

import 'dart:convert';
import 'dart:ffi';

import 'package:ffi/ffi.dart';

import 'native_library.dart';

enum DownloadQualityPolicy {
  lower('优先下载较低音质'),
  higher('优先下载较高音质'),
  skip('标记下载失败');

  const DownloadQualityPolicy(this._label);
  final String _label;
  String get label => tr(_label);
}

class NativeDownloadQuality {
  static final _lib = bakaNativeLibrary;
  static final _order = _lib
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Utf8>),
        Pointer<Utf8> Function(Pointer<Utf8>)
      >('baka_download_quality_order');
  static final _free = _lib
      .lookupFunction<
        Void Function(Pointer<Utf8>),
        void Function(Pointer<Utf8>)
      >('baka_string_free');

  static List<String> order(
    String preferred,
    DownloadQualityPolicy policy, {
    Map<String, dynamic>? track,
  }) {
    final input = jsonEncode({
      'preferred': preferred,
      'policy': policy.name,
      'track': ?track,
    }).toNativeUtf8();
    Pointer<Utf8> output = nullptr;
    try {
      output = _order(input);
      if (output == nullptr) {
        throw StateError('Download quality ordering failed');
      }
      return (jsonDecode(output.toDartString()) as List).cast<String>();
    } finally {
      malloc.free(input);
      if (output != nullptr) _free(output);
    }
  }
}
