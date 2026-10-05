import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'local_library_service.dart';
import 'local_music_session.dart';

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

/// Platform access is scoped around a serialized native read. No URI-to-path
/// conversion, file copies, or descriptor persistence in Flutter.
class AndroidOriginalMusicAccess implements LocalAssetAccess {
  AndroidOriginalMusicAccess(
    this.library, {
    MethodChannel? channel,
    this.onSourceChanged,
  }) : _channel = channel ?? const MethodChannel('cc.baka.music/originalMusic');
  static const prefix = 'android-original-document-v1:';
  final LocalLibraryService library;
  final Future<void> Function(String sourceId)? onSourceChanged;
  final MethodChannel _channel;
  Future<void> _tail = Future.value();

  Future<T> _open<T>(
    String uri,
    Future<T> Function(Map<String, dynamic>) work,
  ) async {
    final opened = await _channel.invokeMapMethod<String, dynamic>('open', {
      'uri': uri,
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
  Future<T> read<T>(String assetId, Future<T> Function() operation) {
    final next = _tail.then((_) async {
      final asset = await library.asset(assetId);
      var source = await library.source(asset.sourceId);
      if (!(source.grantRef?.startsWith(prefix) ?? false)) return operation();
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
          await library.bindDocument(assetId, file['fd'] as int);
          try {
            return await operation();
          } finally {
            await library.releaseDocument(assetId);
          }
        });
      } on PlatformException catch (failure) {
        if (failure.code == 'original_music_permission_required' ||
            failure.code == 'original_music_unavailable') {
          final availability =
              failure.code == 'original_music_permission_required'
              ? LocalSourceAvailability.permissionRequired
              : LocalSourceAvailability.offline;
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
