// Shared artwork HTTP policy for the player surface.

import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;

import '../data/model/models.dart';
import '../rust/bridge.dart';
import '../services/workspace_service.dart';

/// Local tracks may publish an on-device cover, never a network URL from saved
/// metadata. This also protects OS media clients, which fetch art independently.
String? artworkUrlForTrack(Track track) {
  final url = track.artwork;
  if (!track.isLocal || url == null) return url;
  final uri = Uri.tryParse(url);
  return uri != null && isLocalArtworkUri(uri) ? url : null;
}

const Map<String, String> kArtworkRequestHeaders = {
  HttpHeaders.acceptHeader:
      'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
  HttpHeaders.userAgentHeader:
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/128.0 Mobile Safari/537.36',
};

bool isLocalArtworkUri(Uri uri) =>
    uri.scheme == 'file' &&
    uri.authority.isEmpty &&
    uri.path.startsWith('/') &&
    !uri.path.startsWith('//') &&
    !uri.hasQuery &&
    !uri.hasFragment &&
    !uri.pathSegments.any((part) => part.contains(r'\') || part.contains('/'));

bool _remote(String url) {
  final scheme = Uri.tryParse(url)?.scheme;
  return scheme == 'http' || scheme == 'https';
}

int _remoteGeneration = 0;
final _artworkEpoch = ValueNotifier<int>(0);

/// Retained remote-image surfaces must discard completed frames on revocation.
ValueListenable<int> get artworkEpoch => _artworkEpoch;

ArtworkWorkspaceBinding? _workspace;
bool get artworkWorkspaceManaged => _workspace != null;
final _legacyClients = <HttpClient>{};

/// Decoded artwork and derived colors share this scope too. File entries survive
/// mode changes; a remote URL from a previous epoch cannot hit a current cache.
String artworkCacheKey(String url) =>
    '${_remote(url) ? _remoteGeneration : 0}:$url';

void _invalidateRemoteArtwork() {
  _remoteGeneration++;
  for (final client in _legacyClients.toList()) {
    client.close(force: true);
  }
  for (final url in _artworkByteCache.keys.where(_remote).toList()) {
    _evictArtwork(url);
  }
  _artworkEpoch.value = _remoteGeneration;
}

/// Application-lifetime binding, installed before surfaces or prefetchers run.
/// The policy owns native request cancellation; this adapter owns cache scope.
class ArtworkWorkspaceBinding {
  ArtworkWorkspaceBinding({required this.policy, required this.bridge}) {
    if (_workspace != null) throw StateError('artwork_workspace_already_bound');
    _workspace = this;
    _stamp = _policyStamp;
    _invalidateRemoteArtwork();
    policy.addListener(_changed);
  }
  final WorkspaceService policy;
  final RustBridge bridge;
  late String _stamp;
  String get _policyStamp =>
      '${policy.snapshot?.epoch}:${policy.operational}:${policy.snapshot?.networkAllowed}';
  void _changed() {
    final next = _policyStamp;
    if (next == _stamp) return;
    _stamp = next;
    _invalidateRemoteArtwork();
  }

  /// Unbinding is safe only after the owning policy has revoked online work.
  void dispose() {
    if (!identical(_workspace, this)) return;
    if (!policy.nativeFaultConfirmed &&
        (!policy.operational || policy.snapshot!.networkAllowed)) {
      throw StateError('artwork_workspace_revoke_before_dispose');
    }
    policy.removeListener(_changed);
    _invalidateRemoteArtwork();
    _workspace = null;
  }
}

class _ArtworkEntry {
  late final Future<Uint8List> future;
  Uint8List? bytes;
}

final _artworkByteCache = <String, _ArtworkEntry>{};
int _artworkByteCount = 0;
const artworkCacheByteLimit = 24 * 1024 * 1024;
const artworkCacheEntryLimit = 72;
const artworkResponseByteLimit = 20 * 1024 * 1024;

Uint8List? peekArtworkBytes(String? url) {
  if (url == null) return null;
  final entry = _artworkByteCache[url];
  if (entry == null || entry.bytes == null) return null;
  _artworkByteCache.remove(url);
  _artworkByteCache[url] = entry;
  return entry.bytes;
}

void _evictArtwork(String url) {
  final entry = _artworkByteCache.remove(url);
  _artworkByteCount -= entry?.bytes?.length ?? 0;
}

Future<Uint8List> fetchArtworkBytesCached(String url) {
  final cached = _artworkByteCache.remove(url);
  if (cached != null) {
    _artworkByteCache[url] = cached;
    return cached.future;
  }
  final entry = _ArtworkEntry();
  _artworkByteCache[url] = entry;
  entry.future = _loadAndCacheArtwork(url, entry);
  while (_artworkByteCache.length > artworkCacheEntryLimit) {
    _evictArtwork(_artworkByteCache.keys.first);
  }
  return entry.future;
}

Future<Uint8List> _loadAndCacheArtwork(String url, _ArtworkEntry entry) async {
  try {
    final bytes = await fetchArtworkBytes(url);
    if (identical(_artworkByteCache[url], entry)) {
      entry.bytes = bytes;
      _artworkByteCount += bytes.length;
      while (_artworkByteCount > artworkCacheByteLimit) {
        // Request/access order is shared with the entry limit. Completing an
        // older request must not make it newer than a recently reused cover.
        // Pending entries consume no byte budget and retain their shared Future.
        final oldest = _artworkByteCache.keys.firstWhere(
          (key) => _artworkByteCache[key]!.bytes != null,
        );
        _evictArtwork(oldest);
      }
    }
    return bytes;
  } catch (_) {
    // A cancelled old Future must not evict a fresh request for the same URL.
    if (identical(_artworkByteCache[url], entry)) {
      _evictArtwork(url);
    }
    rethrow;
  }
}

void _checkScope(String url, String scope) {
  if (artworkCacheKey(url) != scope) {
    throw StateError('artwork_workspace_expired');
  }
}

/// Loads a bounded artwork response with the same browser-like headers used by
/// [Image.network]. Several music CDNs reject Dart's default user agent.
Future<Uint8List> fetchArtworkBytes(
  String url, {
  int maxBytes = artworkResponseByteLimit,
}) async {
  final uri = Uri.parse(url);
  if (uri.scheme == 'file') {
    if (!isLocalArtworkUri(uri)) {
      throw const FormatException('remote artwork file');
    }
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
  if (maxBytes <= 0 || maxBytes > artworkResponseByteLimit) {
    throw ArgumentError.value(maxBytes, 'maxBytes');
  }
  final scope = artworkCacheKey(url);
  final workspace = _workspace;
  if (workspace != null) {
    final permit = await workspace.policy.acquire(
      WorkspaceNetworkCapability.artwork,
    );
    _checkScope(url, scope);
    final value = await workspace.bridge.callEntry('', '__artworkFetch', [
      {
        'version': 1,
        'url': url,
        'maxBytes': maxBytes,
        'permit': permit.toNativeToken(),
      },
    ]);
    if (!await workspace.policy.isCurrent(
      permit,
      WorkspaceNetworkCapability.artwork,
    )) {
      throw StateError('artwork_workspace_expired');
    }
    _checkScope(url, scope);
    final result = base64Decode((value as Map)['bytes'] as String);
    if (result.isEmpty || result.length > maxBytes) {
      throw StateError('artwork_invalid_response');
    }
    return result;
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  _legacyClients.add(client);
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
    _checkScope(url, scope);
    final result = bytes.takeBytes();
    if (result.isEmpty) throw const FormatException('empty artwork response');
    return result;
  } finally {
    _legacyClients.remove(client);
    client.close(force: true);
  }
}
