import 'dart:async';
import 'dart:io';

import '../data/model/music_video.dart';
import '../rust/bridge.dart';
import '../l10n/strings.dart';

/// Polls native work; only task state crosses FFI, never video bytes.
Future<String> downloadVideoFile({
  required RustBridge bridge,
  String? taskLease,
  required VideoSource source,
  required String destination,
  required bool Function() isCancelled,
  required void Function(int received, int total) onProgress,
}) async {
  Future<Map<String, dynamic>> command(Map<String, dynamic> request) async =>
      Map<String, dynamic>.from(
        await bridge.callEntry('', '__mvDownload', [request]) as Map,
      );
  final started = await command({
    'operation': 'start',
    'source': source.json,
    'destination': destination,
    'taskLease': ?taskLease,
  });
  final id = started['id'] as String;
  var sentCancel = false;
  try {
    while (true) {
      if (isCancelled() && !sentCancel) {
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
          if (isCancelled()) {
            // This is a newly-created no-clobber result, not an existing user file.
            await File(path).delete();
            throw StateError(tr('下载已取消'));
          }
          return path;
        case 'cancelled':
          throw StateError(tr('下载已取消'));
        case 'failed':
          throw StateError(switch (state['error']) {
            'mv_download_stream_unsupported' => tr('此 MV 的分段格式暂不支持下载'),
            'mv_download_requires_mux' => tr('此 MV 的音视频封装暂不支持合并'),
            'mv_download_encryption_unsupported' => tr('此 MV 的加密格式暂不支持下载'),
            'mv_download_invalid_file' => tr('MV 文件校验失败，请重试'),
            _ => tr('MV 下载失败，请重试'),
          });
      }
      await Future<void>.delayed(const Duration(milliseconds: 180));
    }
  } catch (_) {
    // On bridge errors, do not leave an unobserved native transfer running.
    try {
      await command({'operation': 'cancel', 'id': id});
    } catch (_) {}
    rethrow;
  }
}
