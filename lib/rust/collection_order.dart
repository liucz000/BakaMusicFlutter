import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import '../data/model/models.dart';

class NativeCollectionOrder {
  static final _lib = DynamicLibrary.open(
    Platform.isAndroid ? 'libbaka_ffi.so' : 'baka_ffi.dll',
  );
  static final _resolve = _lib
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Utf8>),
        Pointer<Utf8> Function(Pointer<Utf8>)
      >('baka_collection_order');
  static final _free = _lib
      .lookupFunction<
        Void Function(Pointer<Utf8>),
        void Function(Pointer<Utf8>)
      >('baka_string_free');

  static String identity(Track track) => jsonEncode([track.platform, track.id]);

  // Synchronous so the reordered UI is committed before the drop animation.
  // This entry only performs in-memory ordering and never executes plugins.
  static ({List<String> order, List<Track> tracks}) resolve(
    List<String> saved,
    List<Track> loaded, {
    List<Track>? visible,
    int? oldIndex,
    int? newIndex,
  }) {
    final input = jsonEncode({
      'saved': saved,
      'loaded': loaded.map(identity).toList(),
      if (visible != null) 'visible': visible.map(identity).toList(),
      'oldIndex': oldIndex,
      'newIndex': newIndex,
    }).toNativeUtf8();
    Pointer<Utf8> output = nullptr;
    try {
      output = _resolve(input);
      if (output == nullptr) throw StateError('Collection ordering failed');
      final result = jsonDecode(output.toDartString()) as Map<String, dynamic>;
      return (
        order: (result['order'] as List).cast<String>(),
        tracks: [for (final i in result['indices'] as List) loaded[i as int]],
      );
    } finally {
      malloc.free(input);
      if (output != nullptr) _free(output);
    }
  }
}
