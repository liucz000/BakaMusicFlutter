import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import '../rust/native_library.dart';

class DownloadStateFfiException implements Exception {
  const DownloadStateFfiException(this.message);

  final String message;

  @override
  String toString() => 'DownloadStateFfiException: $message';
}

/// Dart's small adapter for the native download lifecycle contract.
///
/// The state machine remains in Rust so Flutter and URLSession can submit the
/// same event shape. Calls run in a worker isolate to keep FFI and JSON work
/// off the UI isolate.
class NativeDownloadState {
  const NativeDownloadState._();

  static Future<Map<String, dynamic>> transition({
    required String phase,
    required String generation,
    required String event,
    String? eventGeneration,
    String? error,
  }) => Isolate.run(
    () => _transitionInIsolate(
      phase: phase,
      generation: generation,
      event: event,
      eventGeneration: eventGeneration,
      error: error,
    ),
  );
}

Map<String, dynamic> _transitionInIsolate({
  required String phase,
  required String generation,
  required String event,
  String? eventGeneration,
  String? error,
}) {
  final library = bakaNativeLibrary;
  final invoke = library
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Utf8>),
        Pointer<Utf8> Function(Pointer<Utf8>)
      >('baka_download_state_transition');
  final free = library
      .lookupFunction<
        Void Function(Pointer<Utf8>),
        void Function(Pointer<Utf8>)
      >('baka_string_free');
  final lastError = library
      .lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
        'baka_last_error',
      );
  final input = jsonEncode({
    'phase': phase,
    'generation': generation,
    'event': event,
    ...?eventGeneration == null
        ? null
        : <String, Object?>{'eventGeneration': eventGeneration},
    ...?error == null ? null : <String, Object?>{'error': error},
  }).toNativeUtf8();
  try {
    final output = invoke(input);
    if (output == nullptr) {
      final errorPtr = lastError();
      try {
        throw DownloadStateFfiException(
          errorPtr == nullptr
              ? 'download state transition failed'
              : errorPtr.toDartString(),
        );
      } finally {
        if (errorPtr != nullptr) free(errorPtr);
      }
    }
    try {
      final decoded = jsonDecode(output.toDartString());
      if (decoded is! Map) {
        throw const DownloadStateFfiException(
          'download state response is not an object',
        );
      }
      return Map<String, dynamic>.from(decoded);
    } finally {
      free(output);
    }
  } finally {
    malloc.free(input);
  }
}

/// Validates the shared Rust u64 decimal wire shape without lossy num conversion.
String? canonicalDownloadSequence(Object? value) {
  if (value is! String || !RegExp(r'^(0|[1-9][0-9]*)$').hasMatch(value)) {
    return null;
  }
  const maximum = '18446744073709551615';
  if (value.length > maximum.length ||
      (value.length == maximum.length && value.compareTo(maximum) > 0)) {
    return null;
  }
  return value;
}
