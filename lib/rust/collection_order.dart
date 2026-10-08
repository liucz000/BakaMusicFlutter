import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import '../data/model/models.dart';
import 'native_library.dart';

class NativeCollectionOrder {
  static final _lib = bakaNativeLibrary;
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

  static Future<({List<int> indices, Map<String, int> sections})> alphabetic(
    List<String> labels,
  ) => Isolate.run(() {
    final input = jsonEncode({'labels': labels}).toNativeUtf8();
    Pointer<Utf8> output = nullptr;
    try {
      output = _resolve(input);
      if (output == nullptr) throw StateError('Alphabetic ordering failed');
      final result = jsonDecode(output.toDartString()) as Map;
      return (
        indices: (result['indices'] as List).cast<int>(),
        sections: (result['sections'] as Map).cast<String, int>(),
      );
    } finally {
      malloc.free(input);
      if (output != nullptr) _free(output);
    }
  });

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
