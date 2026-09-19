import 'dart:async';
import 'dart:collection';

/// Bounded network work, one invocation per plugin, coalesced by source/context.
/// No settled cache: every manual refresh consults the provider.
class PlaylistSyncFetcher {
  final _pending = <String, Future<Map<String, dynamic>>>{};
  final _queue = Queue<({String plugin, Future<void> Function() run})>();
  final _activePlugins = <String>{};

  Future<Map<String, dynamic>> fetch(
    String key,
    String plugin,
    Future<Map<String, dynamic>> Function() load,
  ) {
    final pending = _pending[key];
    if (pending != null) return pending;
    if (_pending.length >= 200) {
      return Future.error(StateError('Playlist sync queue is full'));
    }
    final completer = Completer<Map<String, dynamic>>();
    _pending[key] = completer.future;
    _queue.add((
      plugin: plugin,
      run: () async {
        try {
          completer.complete(await load());
        } catch (error, stack) {
          completer.completeError(error, stack);
        } finally {
          _pending.remove(key);
        }
      },
    ));
    _pump();
    return completer.future;
  }

  void _pump() {
    while (_activePlugins.length < 3) {
      final job = _queue
          .where((job) => !_activePlugins.contains(job.plugin))
          .firstOrNull;
      if (job == null) return;
      _queue.remove(job);
      _activePlugins.add(job.plugin);
      unawaited(
        job.run().whenComplete(() {
          _activePlugins.remove(job.plugin);
          _pump();
        }),
      );
    }
  }
}
