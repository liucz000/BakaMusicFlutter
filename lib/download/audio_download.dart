import 'dart:async';

import '../rust/bridge.dart';
import 'download_cancellation.dart';

/// Only job state crosses FFI. Native code owns HTTP, partials and publication.
Future<String> downloadAudioFile({
  required RustBridge bridge,
  required String taskLease,
  required String url,
  required String destination,
  required Map<String, String> headers,
  required DownloadCancellationToken cancellation,
  required FutureOr<void> Function(int received, int total) onProgress,
  required FutureOr<void> Function(String path) onFinalized,
}) async {
  return _audioJob(
    bridge: bridge,
    taskLease: taskLease,
    cancellation: cancellation,
    onProgress: onProgress,
    onFinalized: onFinalized,
    start: {
      'operation': 'start',
      'source': {'url': url, 'headers': headers},
      'destination': destination,
    },
  );
}

Future<String> transcodeDownloadedFile({
  required RustBridge bridge,
  required String? taskLease,
  required String path,
  required String mode,
  required String bitrate,
  required DownloadCancellationToken cancellation,
  required FutureOr<void> Function(String path) onFinalized,
}) => _audioJob(
  bridge: bridge,
  taskLease: taskLease ?? '',
  cancellation: cancellation,
  onProgress: (_, _) {},
  onFinalized: onFinalized,
  start: {
    'operation': 'transcode',
    'destination': path,
    'mode': mode,
    'bitrate': bitrate,
  },
);

Future<String> _audioJob({
  required RustBridge bridge,
  required String taskLease,
  required Map<String, dynamic> start,
  required DownloadCancellationToken cancellation,
  required FutureOr<void> Function(int received, int total) onProgress,
  required FutureOr<void> Function(String path) onFinalized,
}) async {
  cancellation.throwIfCancelled();
  Future<Map<String, dynamic>> command(Map<String, dynamic> request) async =>
      Map<String, dynamic>.from(
        await bridge.callEntry('', '__audioDownload', [
          {...request, 'taskLease': taskLease},
        ]) as Map,
      );
  final started = await command(start);
  final id = started['id'] as String;
  var sentCancel = false;
  try {
    while (true) {
      if (cancellation.isCancelled && !sentCancel) {
        await command({'operation': 'cancel', 'id': id});
        sentCancel = true;
      }
      final state = await command({
        'operation': 'poll',
        'id': id,
        'forget': true,
      });
      await onProgress(
        (state['received'] as num).toInt(),
        (state['total'] as num).toInt(),
      );
      switch (state['state']) {
        case 'completed':
          final path = state['filePath'] as String;
          // Persist the native publication checkpoint even if suspension won
          // before polling. Do not erase bytes already committed by this owner.
          await onFinalized(path);
          cancellation.throwIfCancelled();
          return path;
        case 'cancelled':
          throw const DownloadCancelledException();
        case 'failed':
          cancellation.throwIfCancelled();
          throw StateError(state['error'] as String);
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  } catch (_) {
    try {
      await command({'operation': 'cancel', 'id': id});
    } catch (_) {}
    rethrow;
  }
}
