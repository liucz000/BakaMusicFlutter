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

  static Future<List<int>> catalog(
    List<Map<String, Object?>> items,
    String sort,
  ) => Isolate.run(() {
    final input = jsonEncode({'catalogItems': items, 'sort': sort})
        .toNativeUtf8();
    Pointer<Utf8> output = nullptr;
    try {
      output = _resolve(input);
      if (output == nullptr) throw StateError('Catalog ordering failed');
      final result = jsonDecode(output.toDartString()) as Map;
      return (result['indices'] as List).cast<int>();
    } finally {
      malloc.free(input);
      if (output != nullptr) _free(output);
    }
  });

  static String identity(Track track) =>
      jsonEncode([track.providerId, 'music', track.id]);

  // Loading a saved order must not block a route animation. Send only identity
  // strings, not thousands of provider metadata maps, and retain Track objects.
  static Future<({List<String> order, List<Track> tracks})> resolveAsync(
    List<String> saved,
    List<Track> loaded,
  ) async {
    final result = await _resolveInWorker(saved, loaded.map(identity).toList());
    return (
      order: result.order,
      tracks: [for (final i in result.indices) loaded[i]],
    );
  }

  static Future<({List<String> order, List<int> indices})> _resolveInWorker(
    List<String> saved,
    List<String> loaded,
  ) => Isolate.run(() => _resolveIdentities(saved, loaded));

  // Synchronous so the reordered UI is committed before the drop animation.
  // This entry only performs in-memory ordering and never executes plugins.
  static ({List<String> order, List<Track> tracks}) resolve(
    List<String> saved,
    List<Track> loaded, {
    List<Track>? visible,
    int? oldIndex,
    int? newIndex,
  }) {
    final result = _resolveIdentities(
      saved,
      loaded.map(identity).toList(),
      visible: visible?.map(identity).toList(),
      oldIndex: oldIndex,
      newIndex: newIndex,
    );
    return (
      order: result.order,
      tracks: [for (final i in result.indices) loaded[i]],
    );
  }

  static ({List<String> order, List<int> indices}) _resolveIdentities(
    List<String> saved,
    List<String> loaded, {
    List<String>? visible,
    int? oldIndex,
    int? newIndex,
  }) {
    final input = jsonEncode({
      'saved': saved,
      'loaded': loaded,
      'visible': ?visible,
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
        indices: (result['indices'] as List).cast<int>(),
      );
    } finally {
      malloc.free(input);
      if (output != nullptr) _free(output);
    }
  }
}
