import '../services/workspace_service.dart';

/// Flutter lifecycle adapter; Rust remains authoritative for permit validity.
/// One session is terminal when its original epoch is invalidated.
class WorkspaceDownloadSession {
  WorkspaceDownloadSession._(this.policy, this.permit)
    : _epoch = policy.snapshot!.epoch {
    policy.addListener(_changed);
  }

  static Future<WorkspaceDownloadSession> open(
    WorkspaceService policy,
    WorkspacePermit permit,
  ) async {
    if (!policy.operational) throw StateError('workspace_download_not_ready');
    final session = WorkspaceDownloadSession._(policy, permit);
    try {
      await session.check();
      return session;
    } catch (_) {
      session.close();
      rethrow;
    }
  }

  final WorkspaceService policy;
  final WorkspacePermit permit;
  final String _epoch;
  final _aborts = <void Function()>{};
  bool _closed = false;
  bool get active => !_closed;

  void _changed() {
    final snapshot = policy.snapshot;
    if (!policy.operational ||
        snapshot?.epoch != _epoch ||
        snapshot?.activeMode != WorkspaceMode.online) {
      close();
    }
  }

  Future<void> check() async {
    _changed();
    if (_closed) throw StateError('workspace_download_suspended');
    final current = await policy.isCurrent(
      permit,
      WorkspaceNetworkCapability.download,
    );
    _changed();
    if (!current || _closed) {
      close();
      throw StateError('workspace_download_suspended');
    }
  }

  void Function() registerAbort(void Function() abort) {
    if (_closed) {
      abort();
    } else {
      _aborts.add(abort);
    }
    return () => _aborts.remove(abort);
  }

  void close() {
    if (_closed) return;
    _closed = true;
    policy.removeListener(_changed);
    for (final abort in _aborts.toList()) {
      abort();
    }
    _aborts.clear();
  }
}
