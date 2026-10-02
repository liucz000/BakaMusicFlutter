import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'download_integrity.dart';
import 'download_state_ffi.dart';
import 'background_download_policy.dart';

/// A classified source that must use the app's existing transfer path.
class IosBackgroundDownloadForegroundRequired implements Exception {
  const IosBackgroundDownloadForegroundRequired(this.reason);
  final String reason;
  @override
  String toString() => 'Background download requires in-app transfer: $reason';
}

class IosBackgroundDownloadEvent {
  const IosBackgroundDownloadEvent({
    required this.kind,
    required this.taskId,
    this.generation,
    this.path,
    this.receivedBytes,
    this.totalBytes,
    this.error,
    this.errorCode,
    this.errorDomain,
    this.statusCode,
    this.contentType,
  });

  final String kind;
  final String taskId;
  final int? generation;
  final String? path;
  final int? receivedBytes;
  final int? totalBytes;
  final String? error;
  final int? errorCode;
  final String? errorDomain;
  final int? statusCode;
  final String? contentType;

  factory IosBackgroundDownloadEvent.fromMap(Map<Object?, Object?> map) {
    final rawGeneration = map['generation'];
    final rawReceived = map['receivedBytes'];
    final rawTotal = map['totalBytes'];
    return IosBackgroundDownloadEvent(
      kind: map['kind']?.toString() ?? 'unknown',
      taskId: map['taskId']?.toString() ?? '',
      generation: rawGeneration is num ? rawGeneration.toInt() : null,
      path: map['path']?.toString(),
      receivedBytes: rawReceived is num ? rawReceived.toInt() : null,
      totalBytes: rawTotal is num ? rawTotal.toInt() : null,
      error: map['error']?.toString(),
      errorCode: map['errorCode'] is num
          ? (map['errorCode'] as num).toInt()
          : null,
      errorDomain: map['errorDomain']?.toString(),
      statusCode: map['statusCode'] is num
          ? (map['statusCode'] as num).toInt()
          : null,
      contentType: map['contentType']?.toString(),
    );
  }
}

String iosBackgroundDownloadStagingPath({
  required String basePath,
  required String taskId,
  required int generation,
}) => createDownloadPartPath(basePath, '$taskId:$generation');

/// Validates the response and media payload before promoting the hidden
/// URLSession staging file to the user-visible download path.
Future<String> finalizeIosBackgroundDownload({
  required IosBackgroundDownloadEvent event,
  required String taskId,
  required int generation,
  required String requestedPath,
}) async {
  final stagingPath = event.path;
  if (stagingPath == null || stagingPath.isEmpty) {
    throw DownloadIntegrityError('Missing background download staging path');
  }
  final expectedStagingPath = iosBackgroundDownloadStagingPath(
    basePath: requestedPath,
    taskId: taskId,
    generation: generation,
  );
  final context = stagingPath.contains('\\') ? p.windows : p.posix;
  if (context.normalize(context.absolute(stagingPath)) !=
      context.normalize(context.absolute(expectedStagingPath))) {
    throw DownloadIntegrityError('Background download staging path mismatch');
  }
  final stagingFile = File(stagingPath);
  if (!await stagingFile.exists()) {
    throw DownloadIntegrityError('Background download staging file is missing');
  }
  try {
    final status = event.statusCode;
    if (status != null && (status < 200 || status >= 300)) {
      throw DownloadIntegrityError(
        'Unexpected download response status: $status',
      );
    }
    validateMediaContentType(event.contentType);
    final length = await stagingFile.length();
    final received = event.receivedBytes;
    if (received != null && received >= 0 && received != length) {
      throw DownloadIntegrityError(
        'Background download length $length does not match received $received',
      );
    }
    final expected = event.totalBytes;
    if (expected != null && expected >= 0 && expected != length) {
      throw DownloadIntegrityError(
        'Background download length $length does not match expected $expected',
      );
    }
    final signatureLength = length.clamp(0, 128 * 1024);
    final signature = await stagingFile
        .openRead(0, signatureLength)
        .fold<List<int>>(<int>[], (bytes, chunk) => bytes..addAll(chunk));
    final resolved = resolveDownloadedFilePath(
      requestedPath,
      Uint8List.fromList(signature),
    );
    final finalPath = await _uniqueIosBackgroundDownloadPath(resolved.filePath);
    return (await stagingFile.rename(finalPath)).path;
  } on DownloadIntegrityError {
    if (await stagingFile.exists()) await stagingFile.delete();
    rethrow;
  }
}

Future<void> discardIosBackgroundDownloadStagingFile({
  required String? path,
  required String rootPath,
}) async {
  if (path == null || path.isEmpty) return;
  final context = path.contains('\\') ? p.windows : p.posix;
  final normalizedPath = context.normalize(context.absolute(path));
  final normalizedRoot = context.normalize(context.absolute(rootPath));
  final name = context.basename(normalizedPath);
  if (!context.isWithin(normalizedRoot, normalizedPath) ||
      !name.startsWith('.') ||
      !name.endsWith('.part')) {
    return;
  }
  final file = File(path);
  if (await file.exists()) await file.delete();
}

Future<String> _uniqueIosBackgroundDownloadPath(String filePath) async {
  if (!await File(filePath).exists()) return filePath;
  final context = filePath.contains('\\') ? p.windows : p.posix;
  final dir = context.dirname(filePath);
  final base = context.basenameWithoutExtension(filePath);
  final ext = context.extension(filePath);
  for (var index = 1; index < 10000; index++) {
    final candidate = context.join(dir, '$base ($index)$ext');
    if (!await File(candidate).exists()) return candidate;
  }
  throw DownloadIntegrityError('Unable to allocate a unique download path');
}

/// Thin platform adapter for the iOS URLSession background contract.
/// Rust remains the authority for accepting events and updating the ledger.
class IosBackgroundDownload {
  IosBackgroundDownload._();

  static const _methods = MethodChannel('cc.baka.music/background_download');
  static const _events = EventChannel(
    'cc.baka.music/background_download/events',
  );

  static Stream<IosBackgroundDownloadEvent> get events => _events
      .receiveBroadcastStream()
      .where((value) => value is Map)
      .map(
        (value) => IosBackgroundDownloadEvent.fromMap(
          Map<Object?, Object?>.from(value as Map),
        ),
      );

  static Future<Map<String, dynamic>> start({
    required String taskId,
    required int generation,
    required String url,
    required String destination,
    Map<String, String> headers = const {},
    void Function()? checkCancelled,
  }) async {
    // Submit exactly the header snapshot Rust reviewed, even if a caller
    // mutates its map while the worker isolate is evaluating the request.
    final requestHeaders = Map<String, String>.unmodifiable(headers);
    checkCancelled?.call();
    final decision = await NativeBackgroundDownloadPolicy.evaluate(
      url: url,
      headers: requestHeaders,
    );
    checkCancelled?.call();
    if (!decision.eligible) {
      throw IosBackgroundDownloadForegroundRequired(decision.reason);
    }
    final result = await _methods.invokeMapMethod<String, dynamic>('start', {
      'taskId': taskId,
      'generation': generation,
      'url': url,
      'destination': destination,
      if (requestHeaders.isNotEmpty) 'headers': requestHeaders,
    });
    return result ?? const {};
  }

  static Future<bool> cancel(String taskId) async =>
      await _methods.invokeMethod<bool>('cancel', {'taskId': taskId}) ?? false;

  /// Confirm the native task ledger is idle; a missing acknowledgement alone
  /// is inconclusive because a task may finish concurrently with cancellation.
  static Future<void> stopActive() async {
    final errors = <Object>[];
    for (final task in await tasks()) {
      if (task['urlSessionState'] != 0 && task['urlSessionState'] != 1) {
        continue;
      }
      final id = task['taskId'];
      if (id is! String) {
        throw StateError('workspace_background_download_invalid_task');
      }
      try {
        await cancel(id);
      } catch (error) {
        errors.add(error);
      }
    }
    final remaining = await tasks();
    if (remaining.any(
      (task) => task['urlSessionState'] == 0 || task['urlSessionState'] == 1,
    )) {
      if (errors.isNotEmpty) throw errors.first;
      throw StateError('workspace_background_download_not_stopped');
    }
  }

  static Future<List<Map<String, dynamic>>> tasks() async {
    final result = await _methods.invokeListMethod<dynamic>('tasks');
    return [
      for (final value in result ?? const [])
        if (value is Map) Map<String, dynamic>.from(value),
    ];
  }
}

typedef DownloadStateTransition = Future<Map<String, dynamic>> Function({
  required String phase,
  required int generation,
  required String event,
  int? eventGeneration,
  String? error,
});

/// Routes URLSession notifications to the shared Rust lifecycle contract.
/// Repeated progress notifications are bookkeeping-only once transferring;
/// postprocessing remains a separate Flutter step after file validation.
class IosBackgroundDownloadCoordinator {
  IosBackgroundDownloadCoordinator({DownloadStateTransition? transition})
    : _transition = transition ?? NativeDownloadState.transition;

  final DownloadStateTransition _transition;

  Future<Map<String, dynamic>> accept({
    required String phase,
    required int generation,
    required IosBackgroundDownloadEvent event,
  }) {
    if (event.generation != null && event.generation != generation) {
      return Future.value({
        'phase': phase,
        'generation': generation,
        'accepted': false,
        'reason': 'stale_generation',
      });
    }
    final eventName = switch (event.kind) {
      'progress' when phase == 'resolving' => 'transfer_started',
      'completed' when phase == 'transferring' => 'transfer_finished',
      'failed' => 'failed',
      'cancelled' => 'cancelled',
      _ => null,
    };
    if (eventName == null) {
      return Future.value({
        'phase': phase,
        'generation': generation,
        'accepted': true,
        'reason': 'no_state_change',
      });
    }
    return _transition(
      phase: phase,
      generation: generation,
      event: eventName,
      eventGeneration: event.generation,
      error: event.error,
    );
  }
}
