import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:math';

import 'package:ffi/ffi.dart';

import '../rust/native_library.dart';

class DownloadCoordinatorException implements Exception {
  const DownloadCoordinatorException(this.code);
  final String code;
  @override
  String toString() => 'DownloadCoordinatorException: $code';
}

/// Serial command transport. Identity, generations, scheduling and the ledger
/// belong to Rust; the UI never allocates a download task ID.
class NativeDownloadCoordinator {
  NativeDownloadCoordinator(this.storePath);
  final String storePath;
  final Zone _ownerZone = Zone.current;
  String _epoch = '1';
  Future<void> _tail = Future<void>.value();
  final _random = Random.secure();

  Future<Map<String, dynamic>> send(
    String op, [
    Map<String, Object?> fields = const {},
  ]) => _ownerZone.run(() => _send(op, fields));

  Future<Map<String, dynamic>> _send(String op, Map<String, Object?> fields) {
    final result = _tail.then((_) async {
      final id =
          'c2_${List.generate(16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
      final command = <String, Object?>{
        ...fields,
        'op': op,
        if (op != 'open' && op != 'list') ...{
          'commandId': id,
          'commandEpoch': _epoch,
        },
      };
      final payload = jsonEncode({
        'version': 2,
        'storePath': storePath,
        'command': command,
      });
      final response = await _invokeWorker(payload);
      if (response['commandEpoch'] is String)
        _epoch = response['commandEpoch'] as String;
      return response;
    });
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Future<void> flush() => _tail;
}

Map<String, dynamic> _invoke(String payload) {
  final lib = bakaNativeLibrary;
  final invoke = lib
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Utf8>),
        Pointer<Utf8> Function(Pointer<Utf8>)
      >('baka_download_coordinator');
  final free = lib
      .lookupFunction<
        Void Function(Pointer<Utf8>),
        void Function(Pointer<Utf8>)
      >('baka_string_free');
  final lastError = lib
      .lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
        'baka_last_error',
      );
  final input = payload.toNativeUtf8();
  try {
    final output = invoke(input);
    if (output == nullptr) {
      final error = lastError();
      try {
        throw DownloadCoordinatorException(
          error == nullptr
              ? 'download_store_unavailable'
              : error.toDartString(),
        );
      } finally {
        if (error != nullptr) free(error);
      }
    }
    try {
      return Map<String, dynamic>.from(
        jsonDecode(output.toDartString()) as Map,
      );
    } finally {
      free(output);
    }
  } finally {
    malloc.free(input);
  }
}

Future<Map<String, dynamic>> _invokeWorker(String payload) =>
    Isolate.run(() => _invoke(payload));
