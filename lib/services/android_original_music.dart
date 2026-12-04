import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'local_library_service.dart';
import 'local_music_session.dart';
import 'local_writable_asset_access.dart';

/// Android original URI mailbox, separate from the iOS copied-document inbox.
class AndroidOriginalMusicInbox extends ChangeNotifier {
  AndroidOriginalMusicInbox({
    MethodChannel? channel,
    EventChannel? events,
    bool? supported,
  }) : channel = channel ?? const MethodChannel('cc.baka.music/originalMusic'),
       _events =
           events ?? const EventChannel('cc.baka.music/originalMusic/events'),
       supported =
           supported ??
           (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);
  static final instance = AndroidOriginalMusicInbox();
  final MethodChannel channel;
  final EventChannel _events;
  final bool supported;
  final _pending = <String>[];
  String? _active;
  StreamSubscription<dynamic>? _subscription;
  Future<void> _tail = Future.value();
  String? take() => _active = _pending.isEmpty ? null : _pending.removeAt(0);
  void done(String uri) {
    if (_active == uri) _active = null;
  }

  void putBack(String uri) {
    done(uri);
    if (!_pending.contains(uri)) _pending.insert(0, uri);
  }

  Future<void> initialize() async {
    if (!supported || _subscription != null) return;
    _subscription = _events.receiveBroadcastStream().listen(
      (_) => drain(),
      onError: (Object _) {},
    );
    await drain();
  }

  Future<void> drain() {
    final next = _tail.then((_) async {
      try {
        final values =
            await channel.invokeListMethod<dynamic>('takePending') ?? const [];
        for (final value in values) {
          final uri = (value as Map)['uri'];
          if (uri is String &&
              uri.startsWith('content://') &&
              uri != _active &&
              !_pending.contains(uri)) {
            _pending.add(uri);
          }
        }
        if (values.isNotEmpty) notifyListeners();
      } on MissingPluginException {
        /* Unsupported host. */
      } on PlatformException {
        /* Delivery may resume on the next event. */
      }
    });
    _tail = next.catchError((Object _) {});
    return next;
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}

/// Platform access is scoped around serialized native reads and writes. No URI-to-path
/// conversion, file copies, or descriptor persistence in Flutter.
class AndroidOriginalMusicAccess
    implements
        LocalLyricAssetAccess,
        LocalWritableAssetAccess,
        LocalDeletableAssetAccess {
  AndroidOriginalMusicAccess(
    this.library, {
    MethodChannel? channel,
    MethodChannel? treeChannel,
    MethodChannel? mediaChannel,
    this.onSourceChanged,
  }) : _channel = channel ?? const MethodChannel('cc.baka.music/originalMusic'),
       _treeChannel =
           treeChannel ?? const MethodChannel('cc.baka.music/documentTree'),
       _mediaChannel =
           mediaChannel ?? const MethodChannel('cc.baka.music/mediaStore');
  static const prefix = 'android-original-document-v1:';
  final LocalLibraryService library;
  final Future<void> Function(String sourceId)? onSourceChanged;
  final MethodChannel _channel;
  final MethodChannel _treeChannel;
  final MethodChannel _mediaChannel;
  Future<void> _tail = Future.value();

  Future<T> _open<T>(
    String uri,
    Future<T> Function(Map<String, dynamic>) work, {
    bool writable = false,
  }) async {
    final opened = await _channel.invokeMapMethod<String, dynamic>('open', {
      'uri': uri,
      if (writable) 'writable': true,
    });
    if (opened == null) {
      throw const FormatException('original_music_empty_handle');
    }
    final token = opened['token'];
    try {
      if (token is! String ||
          opened['uri'] != uri ||
          opened['fd'] is! int ||
          opened['name'] is! String) {
        throw const FormatException('original_music_invalid_handle');
      }
      return await work(opened);
    } finally {
      if (token is String) {
        await _channel.invokeMethod<void>('close', {'token': token});
      }
    }
  }

  /// Keep all platform handles alive around one bounded native tree batch.
  /// Closing unwinds in reverse order on success or failure.
  Future<T> withOriginalBatch<T>(
    List<String> uris,
    Future<T> Function(List<Map<String, dynamic>>) work,
  ) {
    final handles = <Map<String, dynamic>>[];
    Future<T> openNext(int index) {
      if (index == uris.length) return work(handles);
      return _open(uris[index], (file) async {
        handles.add(file);
        try {
          return await openNext(index + 1);
        } finally {
          handles.removeLast();
        }
      });
    }

    if (uris.length > 8) {
      return Future.error(ArgumentError('original_music_batch_too_large'));
    }
    return openNext(0);
  }

  Future<String> name(String uri) =>
      _open(uri, (file) async => file['name'] as String);

  Future<LocalAsset> import(LocalMusicSession session, String uri) async {
    final result = await _open(
      uri,
      (file) => library.importDocument(
        uri: uri,
        name: file['name'] as String,
        fd: file['fd'] as int,
      ),
    );
    final asset = LocalAsset.fromJson(result['asset'] as Map<String, dynamic>);
    await session.selectSource(asset.sourceId);
    return asset;
  }

  Future<bool> recover(LocalMusicSession session) async {
    final source = session.selected;
    if (!(source?.grantRef?.startsWith(prefix) ?? false)) return false;
    final uri = await _channel.invokeMethod<String>('pick');
    if (uri == null) return true;
    if (uri != source!.grantRef!.substring(prefix.length)) {
      throw StateError('original_music_wrong_file');
    }
    await import(session, uri);
    return true;
  }

  @override
  Future<Map<String, dynamic>> readLyrics(
    String assetId,
    Future<Map<String, dynamic>> Function() operation,
  ) => read(assetId, () async {
    final asset = await library.asset(assetId);
    final source = await library.source(asset.sourceId);
    if (!(source.grantRef?.startsWith(LocalLibraryService.documentTreePrefix) ??
        false)) {
      return operation();
    }
    final context = await library.documentLyricsContext(assetId);
    List<dynamic>? listing;
    try {
      listing = await _treeChannel.invokeListMethod<dynamic>('siblings', {
        'uri': context['uri'],
        'parentUri': context['parentUri'],
      });
    } on PlatformException {
      // Optional sidecars can be unavailable while the original song remains usable.
      return operation();
    }
    if (listing == null) return operation();
    final choices = await library.selectDocumentLyrics(
      assetId,
      context['parentUri'] as String,
      listing.map((e) => Map<String, dynamic>.from(e as Map)).toList(),
    );
    return _withLyricDocuments(assetId, choices);
  });

  Future<Map<String, dynamic>> _withLyricDocuments(
    String assetId,
    List<Map<String, dynamic>> choices,
  ) {
    if (choices.length > 15 || choices.any((c) => c['uri'] is! String)) {
      throw const FormatException('original_music_invalid_lyric_plan');
    }
    final opened = <Map<String, dynamic>>[];
    Future<Map<String, dynamic>> openNext(int index) async {
      if (index == choices.length) {
        return library.resolveDocumentLyrics(assetId, opened);
      }
      Map<String, dynamic>? file;
      try {
        file = await _channel.invokeMapMethod<String, dynamic>('open', {
          'uri': choices[index]['uri'],
        });
      } on PlatformException {
        // One unreadable lyric must not prevent valid alternatives or embedded lyrics.
        return openNext(index + 1);
      }
      final token = file?['token'];
      try {
        if (token is! String ||
            file?['fd'] is! int ||
            file?['uri'] != choices[index]['uri']) {
          throw const FormatException('original_music_invalid_handle');
        }
        opened.add({'uri': file!['uri'], 'fd': file['fd']});
        try {
          return await openNext(index + 1);
        } finally {
          opened.removeLast();
        }
      } finally {
        if (token is String) {
          await _channel.invokeMethod<void>('close', {'token': token});
        }
      }
    }

    return openNext(0);
  }

  @override
  Future<T> read<T>(String assetId, Future<T> Function() operation) =>
      _access(assetId, operation);

  @override
  Future<T> write<T>(String assetId, Future<T> Function() operation) =>
      _access(assetId, operation, writable: true);

  @override
  Future<bool> deleteOriginal(String assetId) {
    final next = _tail.then((_) async {
      final asset = await library.asset(assetId);
      final source = await library.source(asset.sourceId);
      final reference = source.grantRef;
      final raw = asset.observation.locator;
      final uri = Uri.tryParse(raw);
      final root =
          reference?.startsWith(LocalLibraryService.documentTreePrefix) == true
          ? Uri.tryParse(
              reference!.substring(
                LocalLibraryService.documentTreePrefix.length,
              ),
            )
          : null;
      final treeAuthorized =
          root?.scheme == 'content' &&
          uri?.authority == root?.authority &&
          root!.pathSegments.length == 2 &&
          root.pathSegments.first == 'tree' &&
          uri!.pathSegments.length == 4 &&
          uri.pathSegments[0] == 'tree' &&
          uri.pathSegments[1] == root.pathSegments[1] &&
          uri.pathSegments[2] == 'document';
      final authorized =
          (reference == LocalLibraryService.mediaStoreGrant &&
              uri?.authority == 'media') ||
          treeAuthorized ||
          reference == '$prefix$raw';
      if (!authorized || uri?.scheme != 'content' || uri!.host.isEmpty) {
        throw PlatformException(code: 'original_music_permission_required');
      }
      final deleted = await _channel.invokeMethod<bool>('delete', {'uri': raw});
      if (deleted == null) {
        throw const FormatException('original_music_invalid_delete_result');
      }
      return deleted;
    });
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<T> _access<T>(
    String assetId,
    Future<T> Function() operation, {
    bool writable = false,
  }) {
    final next = _tail.then((_) async {
      final asset = await library.asset(assetId);
      var source = await library.source(asset.sourceId);
      final isTree =
          source.grantRef?.startsWith(LocalLibraryService.documentTreePrefix) ??
          false;
      final isMediaStore =
          source.grantRef == LocalLibraryService.mediaStoreGrant;
      if (!isTree &&
          !isMediaStore &&
          !(source.grantRef?.startsWith(prefix) ?? false)) {
        return operation();
      }
      try {
        return await _open(asset.observation.locator, (file) async {
          if (source.availability != LocalSourceAvailability.available) {
            source = await library.setSourceAvailability(
              source: source.id,
              generation: source.generation,
              availability: LocalSourceAvailability.available,
            );
            if (onSourceChanged != null) await onSourceChanged!(source.id);
          }
          if (isTree || isMediaStore) {
            await library.bindTreeDocument(
              assetId,
              file['fd'] as int,
              file['name'] as String,
            );
          } else {
            await library.bindDocument(assetId, file['fd'] as int);
          }
          try {
            return await operation();
          } finally {
            await library.releaseDocument(assetId);
          }
        }, writable: writable);
      } on PlatformException catch (failure) {
        if (!writable &&
            (failure.code == 'original_music_permission_required' ||
                failure.code == 'original_music_unavailable')) {
          var availability =
              failure.code == 'original_music_permission_required'
              ? LocalSourceAvailability.permissionRequired
              : LocalSourceAvailability.offline;
          if (isMediaStore) {
            // A deleted song is not a revoked library permission. Keep other
            // songs usable; a subsequent scan marks only missing entries.
            final probe = await _mediaChannel.invokeMapMethod<String, dynamic>(
              'probe',
            );
            if (probe?['available'] is! bool) {
              throw const FormatException('media_store_invalid_probe');
            }
            availability = probe!['available'] == true
                ? LocalSourceAvailability.available
                : LocalSourceAvailability.permissionRequired;
          } else if (isTree) {
            // Losing one child is not proof that its whole tree is offline.
            // Probe the saved root; a rescan can mark that child missing.
            final root = source.grantRef!.substring(
              LocalLibraryService.documentTreePrefix.length,
            );
            try {
              final probe = await _treeChannel.invokeMapMethod<String, dynamic>(
                'probe',
                {'uri': root},
              );
              if (probe?['uri'] != root) {
                throw const FormatException('document_tree_invalid_probe');
              }
              availability = LocalSourceAvailability.available;
            } on PlatformException catch (error) {
              availability = error.code == 'original_music_permission_required'
                  ? LocalSourceAvailability.permissionRequired
                  : LocalSourceAvailability.offline;
            }
          }
          if (source.availability != availability) {
            await library.setSourceAvailability(
              source: source.id,
              generation: source.generation,
              availability: availability,
            );
            if (onSourceChanged != null) await onSourceChanged!(source.id);
          }
        }
        rethrow;
      }
    });
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  /// Verify saved URI access without retaining handles or changing the queue.
  Future<String?> restore() async {
    String? selected;
    String? after;
    while (true) {
      final sources = await library.sourcePage(afterId: after);
      if (sources.isEmpty) return selected;
      for (final source in sources) {
        final reference = source.grantRef;
        if (reference == null || !reference.startsWith(prefix)) continue;
        selected ??= source.id;
        var availability = LocalSourceAvailability.available;
        try {
          await name(reference.substring(prefix.length));
        } on PlatformException catch (failure) {
          availability = failure.code == 'original_music_permission_required'
              ? LocalSourceAvailability.permissionRequired
              : LocalSourceAvailability.offline;
        }
        await library.setSourceAvailability(
          source: source.id,
          generation: source.generation,
          availability: availability,
        );
      }
      after = sources.last.id;
    }
  }
}
