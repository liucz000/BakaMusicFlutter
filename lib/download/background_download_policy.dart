import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import '../rust/native_library.dart';

class BackgroundDownloadDecision {
  const BackgroundDownloadDecision({
    required this.eligible,
    required this.reason,
  });
  final bool eligible;
  final String reason;
}

class BackgroundDownloadPolicyException implements Exception {
  const BackgroundDownloadPolicyException();
  @override
  String toString() => 'Background download policy evaluation failed';
}

/// Rust owns the submission rules. URL/header values never enter diagnostics.
class NativeBackgroundDownloadPolicy {
  static Future<BackgroundDownloadDecision> evaluate({
    required String url,
    Map<String, String> headers = const {},
  }) {
    final request = jsonEncode({'url': url, 'headers': headers});
    return Isolate.run(() => _evaluate(request));
  }
}

BackgroundDownloadDecision _evaluate(String request) {
  final library = bakaNativeLibrary;
  final invoke = library
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Utf8>),
        Pointer<Utf8> Function(Pointer<Utf8>)
      >('baka_ios_background_download_policy');
  final free = library
      .lookupFunction<
        Void Function(Pointer<Utf8>),
        void Function(Pointer<Utf8>)
      >('baka_string_free');
  final lastError = library
      .lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
        'baka_last_error',
      );
  final input = request.toNativeUtf8();
  try {
    final output = invoke(input);
    if (output == nullptr) {
      final error = lastError();
      if (error != nullptr) free(error);
      throw const BackgroundDownloadPolicyException();
    }
    try {
      final response = jsonDecode(output.toDartString());
      if (response is! Map ||
          response['eligible'] is! bool ||
          response['reason'] is! String) {
        throw const BackgroundDownloadPolicyException();
      }
      return BackgroundDownloadDecision(
        eligible: response['eligible'] as bool,
        reason: response['reason'] as String,
      );
    } finally {
      free(output);
    }
  } finally {
    malloc.free(input);
  }
}
