import 'package:flutter/foundation.dart';

import 'local_library_service.dart';

class LocalArtworkCache {
  /// Per-library lookup results, separate from decoded image/byte caches.
  static const completedEntryLimit = 256;
  static final _libraries = Expando<_LibraryArtworkCache>();

  static Future<String?> resolve(
    LocalLibraryService library,
    LocalAsset asset,
  ) {
    if (!asset.available) return SynchronousFuture(null);
    final cache = _libraries[library] ??= _LibraryArtworkCache();
    final stamp = (
      asset.observation.locator,
      asset.observation.size,
      asset.observation.modifiedMs,
      asset.metadataRevision,
    );
    final pending = cache.pending[asset.id];
    if (pending != null && pending.stamp == stamp) return pending.future;
    final cached = cache.completed.remove(asset.id);
    if (pending == null && cached != null && cached.stamp == stamp) {
      cache.completed[asset.id] = cached;
      return SynchronousFuture(cached.url);
    }
    final read = _ArtworkRead(stamp);
    cache.pending[asset.id] = read;
    read.future = Future<String?>.sync(() => library.resolveArtwork(asset.id))
        .then(
          (url) {
            read.url = url;
            // A superseded read still settles its caller but cannot republish
            // an old stamp or displace a newer pending/completed result.
            if (identical(cache.pending[asset.id], read)) {
              cache.pending.remove(asset.id);
              cache.completed[asset.id] = read;
              while (cache.completed.length > completedEntryLimit) {
                cache.completed.remove(cache.completed.keys.first);
              }
            }
            return url;
          },
          onError: (Object error, StackTrace stack) {
            if (identical(cache.pending[asset.id], read)) {
              cache.pending.remove(asset.id);
            }
            return null;
          },
        );
    return read.future;
  }
}

class _LibraryArtworkCache {
  // Pending reads stay shared through completed-cache pressure. Each result
  // enters the LRU on completion; subsequent hits promote it to the newest end.
  final pending = <String, _ArtworkRead>{};
  final completed = <String, _ArtworkRead>{};
}

class _ArtworkRead {
  _ArtworkRead(this.stamp);
  final (String, int, int?, int) stamp;
  late Future<String?> future;
  String? url;
}
