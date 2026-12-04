import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'artwork_network.dart';
import 'artwork_palette.dart';

// Only tint metadata is retained here; bytes stay in the shared bounded cache.
final _accents = <String, Color>{};
final _pending = <String, Future<Color>>{};

Color? peekCollectionAccent(String? url) =>
    url == null ? null : _accents[artworkCacheKey(url)];

Future<Color> collectionAccent(String url, Uint8List bytes) {
  final key = artworkCacheKey(url);
  final cached = _accents.remove(key);
  if (cached != null) {
    _accents[key] = cached;
    return SynchronousFuture(cached);
  }
  return _pending.putIfAbsent(key, () async {
    try {
      final color = Color(await compute(extractArtworkAccentArgb, bytes));
      if (key != artworkCacheKey(url)) {
        throw StateError('artwork_workspace_expired');
      }
      _accents[key] = color;
      while (_accents.length > artworkCacheEntryLimit) {
        _accents.remove(_accents.keys.first);
      }
      return color;
    } finally {
      _pending.remove(key);
    }
  });
}

/// Shared with the header so prewarming populates its exact decoded image key.
ImageProvider collectionCoverImage(Uint8List bytes) =>
    ResizeImage(MemoryImage(bytes), width: 900);

Future<void> decodeCollectionCover(
  BuildContext context,
  Uint8List bytes,
) async {
  Object? failure;
  await precacheImage(
    collectionCoverImage(bytes),
    context,
    onError: (error, _) => failure = error,
  );
  if (failure != null) throw failure!;
}

/// Navigation only warms bytes already shown in a row; never wait on HTTP.
Future<void> warmCachedCollectionCover(
  BuildContext context,
  String? url,
) async {
  if (url == null || peekArtworkBytes(url) == null) return;
  await warmCollectionCover(context, url);
}

/// Prepare the exact hero decode size, not just the entry thumbnail.
Future<void> warmCollectionCover(BuildContext context, String url) async {
  try {
    final scope = artworkCacheKey(url);
    final bytes = await fetchArtworkBytesCached(url);
    if (!context.mounted || scope != artworkCacheKey(url)) return;
    await Future.wait<void>([
      decodeCollectionCover(context, bytes),
      collectionAccent(url, bytes).then<void>((_) {}),
    ]);
  } catch (_) {
    // Prefetch is best effort; normal detail loading retries failed requests.
  }
}
