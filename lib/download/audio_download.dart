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
  required void Function(int received, int total) onProgress,
  required void Function(String path) onFinalized,
}) async {
  cancellation.throwIfCancelled();
  Future<Map<String, dynamic>> command(Map<String, dynamic> request) async =>
      Map<String, dynamic>.from(
        await bridge.callEntry('', '__audioDownload', [
          {...request, 'taskLease': taskLease},
        ]) as Map,
      );
  final started = await command({
    'operation': 'start',
    'source': {'url': url, 'headers': headers},
    'destination': destination,
  });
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
      onProgress(
        (state['received'] as num).toInt(),
        (state['total'] as num).toInt(),
      );
      switch (state['state']) {
        case 'completed':
          final path = state['filePath'] as String;
          // Persist the native publication checkpoint even if suspension won
          // before polling. Do not erase bytes already committed by this owner.
          onFinalized(path);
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
