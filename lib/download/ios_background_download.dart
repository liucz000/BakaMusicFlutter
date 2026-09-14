import 'dart:async';

import 'package:flutter/services.dart';

import 'download_state_ffi.dart';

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
