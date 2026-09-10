import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

enum DownloadQualityPolicy {
  lower('优先下载较低音质'),
  higher('优先下载较高音质'),
  skip('标记下载失败');

  const DownloadQualityPolicy(this.label);
  final String label;
}

class NativeDownloadQuality {
  static final _lib = DynamicLibrary.open(
    Platform.isAndroid ? 'libbaka_ffi.so' : 'baka_ffi.dll',
  );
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

  static List<String> order(String preferred, DownloadQualityPolicy policy) {
    final input = jsonEncode({'preferred': preferred, 'policy': policy.name})
        .toNativeUtf8();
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
