import '../l10n/strings.dart';

class DownloadCancelledException implements Exception {
  const DownloadCancelledException();
  @override
  String toString() => tr("下载已取消");
}

class DownloadCancellationToken {
  bool _cancelled = false;
  final _aborts = <void Function()>{};

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final abort in _aborts.toList()) {
      abort();
    }
    _aborts.clear();
  }

  /// Several simultaneous postprocess requests may share one cancellation.
  void Function() registerAbort(void Function() abort) {
    if (_cancelled) {
      abort();
    } else {
      _aborts.add(abort);
    }
    return () => _aborts.remove(abort);
  }

  void throwIfCancelled() {
    if (_cancelled) throw const DownloadCancelledException();
  }
}
