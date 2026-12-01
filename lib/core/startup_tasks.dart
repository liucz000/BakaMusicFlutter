import 'startup_trace.dart';
import 'app_log.dart';

/// Observe errors as soon as independent startup tasks are launched. Callers
/// await every guarded task before publishing services or rethrowing the first
/// observed failure (which may differ from sequential startup order).
class StartupTasks {
  /// Launch only mutually independent stages. Stage wraps synchronous throws,
  /// so one failure cannot prevent peers from starting. Wait for every peer
  /// before propagating failure, keeping bootstrap cleanup behind a full barrier.
  /// Unlike guard, this does not write logs: logging itself may be a stage.
  static Future<void> runIndependent(
    Map<String, Future<void> Function()> stages,
  ) async {
    await Future.wait([
      for (final stage in stages.entries)
        StartupTrace.stage(stage.key, stage.value),
    ]);
  }

  Object? _error;
  StackTrace? _stackTrace;

  Future<T?> guard<T>(String phase, Future<T> Function() body) =>
      StartupTrace.stage(phase, () async {
        try {
          final result = await body();
          AppLog.instance.record('启动阶段完成', tag: phase);
          return result;
        } catch (error, stackTrace) {
          AppLog.instance.record(
            '启动阶段失败',
            level: 'ERROR',
            tag: phase,
            error: error,
            stack: stackTrace,
          );
          _error ??= error;
          _stackTrace ??= stackTrace;
          return null;
        }
      });

  /// Both startup entries restore playback before attaching shared metadata.
  /// Local startup supplies no download producer; it is never started here.
  Future<void> restorePlaybackServices({
    required Future<void> Function() restorePlayback,
    required Future<void> Function() initializeBluetoothLyrics,
    Future<void> Function()? openDownloads,
  }) async {
    final restore = guard('playbackRestore', restorePlayback);
    final downloads = openDownloads == null
        ? Future<void>.value()
        : guard('downloadService', openDownloads);
    await restore;
    await downloads;
    throwFirst();
    await guard('bluetoothLyrics', initializeBluetoothLyrics);
    throwFirst();
  }

  void throwFirst() {
    final error = _error;
    if (error != null) {
      Error.throwWithStackTrace(error, _stackTrace!);
    }
  }
}
