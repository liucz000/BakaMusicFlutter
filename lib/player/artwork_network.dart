// Shared artwork HTTP policy for the player surface.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../data/model/models.dart';

/// Local tracks may publish an on-device cover, never a network URL from saved
/// metadata. This also protects OS media clients, which fetch art independently.
String? artworkUrlForTrack(Track track) {
  final url = track.artwork;
  if (!track.isLocal || url == null) return url;
  final uri = Uri.tryParse(url);
  return uri != null &&
          uri.scheme == 'file' &&
          uri.authority.isEmpty &&
          uri.path.startsWith('/') &&
          !uri.path.startsWith('//') &&
          !uri.pathSegments.any(
            (part) => part.contains(r'\') || part.contains('/'),
          )
      ? url
      : null;
}

const Map<String, String> kArtworkRequestHeaders = {
  HttpHeaders.acceptHeader:
      'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
  HttpHeaders.userAgentHeader:
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/128.0 Mobile Safari/537.36',
};

final Map<String, Future<Uint8List>> _artworkByteCache = {};

/// Shares the original response between the visible cover and the Flowing
/// background. Failed entries are evicted so reopening the page can retry.
final _readyArtworkBytes = <String, Uint8List>{};

/// Synchronous first-frame access; shares the bounded response cache lifetime.
Uint8List? peekArtworkBytes(String? url) => _readyArtworkBytes[url];

final _artworkSizes = <String, int>{};
const artworkCacheByteLimit = 24 * 1024 * 1024;
const artworkCacheEntryLimit = 72;

Future<Uint8List> fetchArtworkBytesCached(String url) {
  final cached = _artworkByteCache.remove(url);
  if (cached != null) {
    _artworkByteCache[url] = cached;
    return cached;
  }
  final future = _loadAndCacheArtwork(url);
  _artworkByteCache[url] = future;
  while (_artworkByteCache.length > artworkCacheEntryLimit) {
    final oldest = _artworkByteCache.keys.first;
    _artworkByteCache.remove(oldest);
    _artworkSizes.remove(oldest);
    _readyArtworkBytes.remove(oldest);
  }
  return future;
}

Future<Uint8List> _loadAndCacheArtwork(String url) async {
  try {
    final bytes = await fetchArtworkBytes(url);
    if (_artworkByteCache.containsKey(url)) {
      _artworkSizes[url] = bytes.length;
      _readyArtworkBytes[url] = bytes;
      while (_artworkSizes.values.fold<int>(0, (a, b) => a + b) >
          artworkCacheByteLimit) {
        final oldest = _artworkSizes.keys.first;
        _artworkSizes.remove(oldest);
        _readyArtworkBytes.remove(oldest);
        _artworkByteCache.remove(oldest);
      }
    }
    return bytes;
  } catch (_) {
    _artworkByteCache.remove(url);
    _artworkSizes.remove(url);
    _readyArtworkBytes.remove(url);
    rethrow;
  }
}

/// Loads a bounded artwork response with the same browser-like headers used by
/// [Image.network]. Several music CDNs reject Dart's default user agent.
Future<Uint8List> fetchArtworkBytes(
  String url, {
  int maxBytes = 10 * 1024 * 1024,
}) async {
  final uri = Uri.parse(url);
  if (uri.scheme == 'file') {
    if (uri.host.isNotEmpty) throw const FormatException('remote artwork file');
    final file = File.fromUri(uri);
    if (await file.length() > maxBytes) {
      throw StateError('artwork exceeds byte limit');
    }
    final output = BytesBuilder(copy: false);
    await for (final chunk in file.openRead()) {
      if (output.length + chunk.length > maxBytes) {
        throw StateError('artwork exceeds byte limit');
      }
      output.add(chunk);
    }
    final result = output.takeBytes();
    if (result.isEmpty) throw const FormatException('empty artwork file');
    return result;
  }
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    throw const FormatException('unsupported artwork scheme');
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final uri = Uri.parse(url);
    final request = await client.getUrl(uri);
    for (final header in kArtworkRequestHeaders.entries) {
      request.headers.set(header.key, header.value);
    }
    final response = await request.close().timeout(const Duration(seconds: 20));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('artwork HTTP ${response.statusCode}', uri: uri);
    }
    if (response.contentLength > maxBytes) {
      throw StateError('artwork exceeds byte limit');
    }
    final bytes = BytesBuilder(copy: false);
    var length = 0;
    await for (final chunk in response.timeout(const Duration(seconds: 20))) {
      length += chunk.length;
      if (length > maxBytes) throw StateError('artwork exceeds byte limit');
      bytes.add(chunk);
    }
    final result = bytes.takeBytes();
    if (result.isEmpty) throw const FormatException('empty artwork response');
    return result;
  } finally {
    client.close(force: true);
  }
}
