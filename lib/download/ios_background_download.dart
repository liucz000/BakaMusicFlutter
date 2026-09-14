import 'dart:async';

import 'package:flutter/services.dart';

class IosBackgroundDownloadEvent {
  const IosBackgroundDownloadEvent({
    required this.kind,
    required this.taskId,
    this.generation,
    this.path,
    this.receivedBytes,
    this.totalBytes,
    this.error,
  });

  final String kind;
  final String taskId;
  final int? generation;
  final String? path;
  final int? receivedBytes;
  final int? totalBytes;
  final String? error;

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
    );
  }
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
  }) async {
    final result = await _methods.invokeMapMethod<String, dynamic>('start', {
      'taskId': taskId,
      'generation': generation,
      'url': url,
      'destination': destination,
      if (headers.isNotEmpty) 'headers': headers,
    });
    return result ?? const {};
  }

  static Future<bool> cancel(String taskId) async =>
      await _methods.invokeMethod<bool>('cancel', {'taskId': taskId}) ?? false;

  static Future<List<Map<String, dynamic>>> tasks() async {
    final result = await _methods.invokeListMethod<dynamic>('tasks');
    return [
      for (final value in result ?? const [])
        if (value is Map) Map<String, dynamic>.from(value),
    ];
  }
}
