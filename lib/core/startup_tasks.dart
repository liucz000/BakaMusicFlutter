import 'startup_trace.dart';

/// Observe errors as soon as independent startup tasks are launched. Callers
/// await every guarded task before publishing services or rethrowing the first
/// observed failure (which may differ from sequential startup order).
class StartupTasks {
  Object? _error;
  StackTrace? _stackTrace;

  Future<T?> guard<T>(String phase, Future<T> Function() body) =>
      StartupTrace.stage(phase, () async {
        try {
          return await body();
        } catch (error, stackTrace) {
          _error ??= error;
          _stackTrace ??= stackTrace;
          return null;
        }
      });

  void throwFirst() {
    final error = _error;
    if (error != null) {
      Error.throwWithStackTrace(error, _stackTrace!);
    }
  }
}
