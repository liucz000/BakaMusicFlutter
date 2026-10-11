import 'package:flutter/foundation.dart';

import 'local_library_service.dart';

class LocalArtworkCache {
  static final _libraries = Expando<Map<String, _ArtworkRead>>();

  static Future<String?> resolve(
    LocalLibraryService library,
    LocalAsset asset,
  ) {
    if (!asset.available) return SynchronousFuture(null);
    final entries = _libraries[library] ??= {};
    final stamp = (
      asset.observation.locator,
      asset.observation.size,
      asset.observation.modifiedMs,
      asset.metadataRevision,
    );
    final cached = entries[asset.id];
    if (cached != null && cached.stamp == stamp) {
      return cached.ready ? SynchronousFuture(cached.url) : cached.future;
    }
    final read = _ArtworkRead(stamp);
    entries[asset.id] = read;
    read.future = Future<String?>.sync(() => library.resolveArtwork(asset.id))
        .then(
          (url) {
            read.url = url;
            read.ready = true;
            return url;
          },
          onError: (Object error, StackTrace stack) {
            if (identical(entries[asset.id], read)) entries.remove(asset.id);
            return null;
          },
        );
    return read.future;
  }
}

class _ArtworkRead {
  _ArtworkRead(this.stamp);
  final (String, int, int?, int) stamp;
  late Future<String?> future;
  String? url;
  bool ready = false;
}
