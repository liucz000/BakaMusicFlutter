import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart';
import 'package:path_provider/path_provider.dart';

import '../player/artwork_network.dart';

/// Platform adapter: OS clients receive only a local artifact in managed mode.
/// HTTP admission, cancellation and byte bounds stay in the shared Rust loader.
class MediaArtworkPublisher {
  MediaArtworkPublisher({
    required this.publish,
    required this.current,
    bool Function()? managed,
    String Function(String)? scope,
    Future<Uint8List> Function(String)? fetch,
    Future<Directory> Function()? temporaryDirectory,
  }) : _managed = managed ?? (() => artworkWorkspaceManaged),
       _scope = scope ?? artworkCacheKey,
       _fetch = fetch ?? fetchArtworkBytesCached,
       _temporaryDirectory = temporaryDirectory ?? getTemporaryDirectory;

  final void Function(MediaItem) publish;
  final MediaItem? Function() current;
  final bool Function() _managed;
  final String Function(String) _scope;
  final Future<Uint8List> Function(String) _fetch;
  final Future<Directory> Function() _temporaryDirectory;
  final _files = <String, File>{};
  final _sizes = <String, int>{};
  final _pending = <Future<void>>{};
  Future<Directory>? _directory;
  int _revision = 0;
  int _fileId = 0;
  bool _closed = false;
  Future<void>? _closing;

  void update(MediaItem item) {
    if (_closed) return;
    final revision = ++_revision;
    final uri = item.artUri;
    if (!_managed() || uri == null) {
      publish(item);
      return;
    }
    if (isLocalArtworkUri(uri)) {
      publish(item.copyWith(artHeaders: null));
      return;
    }
    // Publish metadata promptly, without giving the OS an independent URL.
    publish(item.copyWith(artUri: null, artHeaders: null));
    if (uri.scheme != 'http' && uri.scheme != 'https') return;
    final url = uri.toString();
    final key = _scope(url);
    final cached = _files.remove(key);
    if (cached != null) {
      _files[key] = cached;
    }
    late final Future<void> work;
    work = _prepare(item.id, url, key, revision, cached).whenComplete(() {
      _pending.remove(work);
    });
    _pending.add(work);
    unawaited(work);
  }

  bool _isCurrent(String id, String url, String key, int revision) =>
      !_closed &&
      revision == _revision &&
      _managed() &&
      _scope(url) == key &&
      current()?.id == id;

  Future<void> _prepare(
    String id,
    String url,
    String key,
    int revision,
    File? cached,
  ) async {
    File? unpublished;
    try {
      File? file = cached;
      if (file != null && !await file.exists()) {
        _files.remove(key);
        _sizes.remove(key);
        file = null;
      }
      if (!_isCurrent(id, url, key, revision)) return;
      if (file == null) {
        final bytes = await _fetch(url);
        if (!_isCurrent(id, url, key, revision)) return;
        if (bytes.isEmpty || bytes.length > artworkResponseByteLimit) {
          throw StateError('media_artwork_invalid_bytes');
        }
        final directory = await (_directory ??= (() async {
          final root = await _temporaryDirectory();
          return root.createTemp('baka-media-artwork-');
        })());
        if (!_isCurrent(id, url, key, revision)) return;
        unpublished = File('${directory.path}/cover-${++_fileId}.image');
        await unpublished.writeAsBytes(bytes, flush: true);
        if (!_isCurrent(id, url, key, revision)) return;
        file = unpublished;
        _files[key] = file;
        _sizes[key] = bytes.length;
        unpublished = null;
      }
      if (!_isCurrent(id, url, key, revision)) return;
      // Preserve duration/Bluetooth title changes that arrived during fetching.
      publish(current()!.copyWith(artUri: file.uri, artHeaders: null));
      await _trim(key);
    } catch (_) {
      // Cover failure must not interrupt playback or replace current metadata.
    } finally {
      if (unpublished != null) {
        try {
          await unpublished.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> _trim(String currentKey) async {
    while (_files.length > artworkCacheEntryLimit ||
        _sizes.values.fold<int>(0, (sum, size) => sum + size) >
            artworkCacheByteLimit) {
      final oldest = _files.keys.firstWhere((key) => key != currentKey);
      final file = _files.remove(oldest)!;
      _sizes.remove(oldest);
      try {
        await file.delete();
      } catch (_) {}
    }
  }

  /// Stop publication synchronously; release only artifacts created by this owner.
  Future<void> close() {
    _closed = true;
    _revision++;
    return _closing ??= _close();
  }

  Future<void> _close() async {
    await Future.wait(_pending.toList());
    final directory = await _directory;
    if (directory != null && await directory.exists()) {
      await directory.delete(recursive: true);
    }
    _files.clear();
    _sizes.clear();
  }
}
