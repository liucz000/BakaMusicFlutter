import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'artwork_network.dart';
import 'artwork_palette.dart';

// Only tint metadata is retained here; bytes stay in the shared bounded cache.
final _accents = <String, Color>{};
final _pending = <String, Future<Color>>{};

Color? peekCollectionAccent(String? url) => _accents[url];

Future<Color> collectionAccent(String url, Uint8List bytes) {
  final cached = _accents.remove(url);
  if (cached != null) {
    _accents[url] = cached;
    return SynchronousFuture(cached);
  }
  return _pending.putIfAbsent(url, () async {
    try {
      final color = Color(await compute(extractArtworkAccentArgb, bytes));
      _accents[url] = color;
      while (_accents.length > artworkCacheEntryLimit) {
        _accents.remove(_accents.keys.first);
      }
      return color;
    } finally {
      _pending.remove(url);
    }
  });
}

/// Prepare the exact hero decode size, not just the entry thumbnail.
Future<void> warmCollectionCover(BuildContext context, String url) async {
  try {
    final bytes = await fetchArtworkBytesCached(url);
    if (!context.mounted) return;
    await Future.wait<void>([
      precacheImage(ResizeImage(MemoryImage(bytes), width: 900), context),
      collectionAccent(url, bytes).then<void>((_) {}),
    ]);
  } catch (_) {
    // Prefetch is best effort; normal detail loading retries failed requests.
  }
}
