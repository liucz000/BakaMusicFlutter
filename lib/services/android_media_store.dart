import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../rust/bridge.dart';
import 'local_import_controller.dart';
import 'local_library_service.dart';
import 'local_music_session.dart';

/// Publish the system index first, then read missing properties from originals.
class AndroidMediaStore {
  AndroidMediaStore({
    MethodChannel? channel,
    Future<void> Function(int sdk)? requestAccess,
  }) : channel = channel ?? const MethodChannel('cc.baka.music/mediaStore'),
       _requestAccess = requestAccess ?? _request;
  final MethodChannel channel;
  final Future<void> Function(int sdk) _requestAccess;

  static Future<void> _request(int sdk) async {
    final permission = sdk >= 33 ? Permission.audio : Permission.storage;
    if (!await permission.request().isGranted) {
      throw PlatformException(code: 'original_music_permission_required');
    }
  }

  Future<bool> _available({bool prompt = false}) async {
    var probe = await channel.invokeMapMethod<String, dynamic>('probe');
    if (prompt && probe?['available'] == false) {
      await _requestAccess(probe!['sdk'] as int);
      probe = await channel.invokeMapMethod<String, dynamic>('probe');
    }
    if (probe?['available'] is! bool) {
      throw const FormatException('media_store_invalid_probe');
    }
    return probe!['available'] as bool;
  }

  Future<bool> scan(LocalMusicSession session) async {
    try {
      if (!await _available(prompt: true)) {
        throw PlatformException(code: 'original_music_permission_required');
      }
    } on PlatformException {
      await restore(session);
      rethrow;
    }
    await session.importPlatformSource(
      directory: LocalLibraryService.mediaStoreGrant,
      label: '设备音乐',
      kind: LocalSourceKind.mediaStore,
      grantRef: LocalLibraryService.mediaStoreGrant,
      driver: AndroidMediaStoreDriver(
        session.library,
        channel: channel,
        onSourceChanged: session.refreshSource,
      ),
    );
    return true;
  }

  /// Restore permission state without a permission prompt or automatic scan.
  Future<String?> restore(LocalMusicSession session) async {
    final available = await _available();
    String? after, selected;
    while (true) {
      final page = await session.library.sourcePage(afterId: after);
      if (page.isEmpty) return selected;
      for (final source in page) {
        if (source.grantRef != LocalLibraryService.mediaStoreGrant) continue;
        selected ??= source.id;
        await session.library.setSourceAvailability(
          source: source.id,
          generation: source.generation,
          availability: available
              ? LocalSourceAvailability.available
              : LocalSourceAvailability.permissionRequired,
        );
        await session.refreshSource(source.id);
      }
      after = page.last.id;
    }
  }
}

class AndroidMediaStoreDriver implements LocalImportDriver {
  AndroidMediaStoreDriver(
    this.library, {
    required this.channel,
    this.onSourceChanged,
  });
  final LocalLibraryService library;
  final MethodChannel channel;
  final Future<void> Function(String)? onSourceChanged;
  String? _token;
  List<LocalSource> _originalSources = [];
  int _originalSource = 0;
  String? _originalAfter, _qualityAfter;
  bool _indexed = false;

  LocalDirectoryStep _progress(
    String sequence, {
    bool complete = false,
    bool enriching = false,
  }) => LocalDirectoryStep.fromJson({
    'examined': 0,
    'imported': 0,
    'skipped': 0,
    'complete': complete,
    'enriching': enriching,
    'nextSequence': sequence,
  });

  @override
  Future<LocalDirectorySession> start({
    required String source,
    required String directory,
  }) async {
    final descriptor = await library.source(source);
    if (descriptor.grantRef != LocalLibraryService.mediaStoreGrant ||
        directory != descriptor.grantRef) {
      throw StateError('media_store_source_mismatch');
    }
    _token = await channel.invokeMethod<String>('start');
    if (_token == null) {
      throw const FormatException('media_store_invalid_session');
    }
    try {
      final session = await library.startMediaStoreImport();
      if (session.source != source) {
        throw StateError('media_store_source_mismatch');
      }
      _originalSources = [];
      String? after;
      while (true) {
        final page = await library.sourcePage(afterId: after);
        if (page.isEmpty) break;
        _originalSources.addAll(
          page.where(
            (s) =>
                s.kind == LocalSourceKind.documentTree ||
                s.kind == LocalSourceKind.directory,
          ),
        );
        after = page.last.id;
      }
      _originalSource = 0;
      _originalAfter = _qualityAfter = null;
      _indexed = false;
      return session;
    } catch (_) {
      await channel.invokeMethod<void>('release', {'token': _token});
      _token = null;
      rethrow;
    }
  }

  @override
  Future<LocalDirectoryStep> step(
    LocalDirectorySession session, {
    required String sequence,
    required int budget,
  }) async {
    if (_token == null) throw StateError('media_store_released');
    try {
      final current = await library.source(session.source);
      if (current.generation != session.generation ||
          current.availability != LocalSourceAvailability.available) {
        throw StateError('media_store_session_stale');
      }
      if (_originalSource < _originalSources.length) {
        final page = await library.page(
          _originalSources[_originalSource].id,
          afterId: _originalAfter,
          limit: 128,
        );
        if (page.isEmpty) {
          _originalSource++;
          _originalAfter = null;
        } else {
          final matches = await channel.invokeListMethod<dynamic>('originals', {
            'token': _token,
            'entries': page
                .map((a) => {'assetId': a.id, 'locator': a.observation.locator})
                .toList(),
          });
          if (matches == null || matches.length > page.length) {
            throw const FormatException('media_store_invalid_originals');
          }
          await library.recordMediaStoreOriginals(
            session,
            matches.map((m) => Map<String, dynamic>.from(m as Map)).toList(),
          );
          _originalAfter = page.last.id;
        }
        return _progress(sequence);
      }
      if (_indexed) {
        final page = await library.metadataPage(
          session.source,
          afterId: _qualityAfter,
          limit: 8,
        );
        for (final entry in page) {
          if (!entry.asset.available ||
              (!entry.stale && entry.metadata?.format != null)) {
            continue;
          }
          try {
            await library.resolveMetadata(entry.asset.id);
          } on RustBridgeException catch (error) {
            if (!RegExp('unavailable|changed|unbound|unseekable')
                .hasMatch(error.message)) {
              rethrow;
            }
          } on PlatformException catch (error) {
            if (error.code != 'original_music_unavailable') rethrow;
            // One removed song must not abort enrichment of the remaining songs.
            final probe = await channel.invokeMapMethod<String, dynamic>(
              'probe',
            );
            if (probe?['available'] != true) {
              throw PlatformException(
                code: 'original_music_permission_required',
              );
            }
          }
        }
        if (page.isNotEmpty) _qualityAfter = page.last.asset.id;
        return _progress(
          (BigInt.parse(sequence) + BigInt.one).toString(),
          complete: page.isEmpty,
          enriching: page.isNotEmpty,
        );
      }
      final batch = await channel.invokeMapMethod<String, dynamic>('step', {
        'token': _token,
        'sequence': sequence,
      });
      if (batch?['entries'] is! List ||
          (batch!['entries'] as List).length > 256 ||
          batch['complete'] is! bool) {
        throw const FormatException('media_store_invalid_batch');
      }
      final indexed = await library.commitMediaStoreBatch(
        session: session,
        sequence: sequence,
        entries: (batch['entries'] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList(),
        complete: batch['complete'] as bool,
      );
      _indexed = indexed.complete;
      return LocalDirectoryStep.fromJson({
        'examined': indexed.examined,
        'imported': indexed.imported,
        'skipped': indexed.skipped,
        'complete': false,
        'enriching': _indexed,
        'nextSequence': indexed.nextSequence,
      });
    } on PlatformException catch (error) {
      final source = await library.source(session.source);
      if (source.generation == session.generation) {
        await library.setSourceAvailability(
          source: source.id,
          generation: source.generation,
          availability: error.code == 'original_music_permission_required'
              ? LocalSourceAvailability.permissionRequired
              : LocalSourceAvailability.offline,
        );
        await onSourceChanged?.call(source.id);
      }
      rethrow;
    }
  }

  @override
  Future<void> release(LocalDirectorySession session) async {
    if (_token == null) return;
    await channel.invokeMethod<void>('release', {'token': _token});
    _token = null;
  }
}
