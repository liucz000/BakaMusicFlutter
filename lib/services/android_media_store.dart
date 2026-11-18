import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../rust/bridge.dart';
import 'local_import_controller.dart';
import 'local_library_service.dart';
import 'local_music_session.dart';

/// Publish the system index first, then read missing properties from originals.
class AndroidMediaStore {
  // Session scoped: a new database/process must establish its own successful
  // baseline. Never reuse a platform preference after database replacement.
  static final _checkpoints = Expando<String>();
  static final _syncs = Expando<Future<void>>();
  static final changes = const EventChannel('cc.baka.music/mediaStoreChanges')
      .receiveBroadcastStream()
      .map((_) {});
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

  Future<bool> scan(
    LocalMusicSession session, {
    bool select = true,
    bool showProgress = true,
  }) async {
    try {
      if (!await _available(prompt: true)) {
        throw PlatformException(code: 'original_music_permission_required');
      }
    } on PlatformException {
      await restore(session);
      rethrow;
    }
    _checkpoints[session] = null;
    final before = await _snapshot();
    final originalsBefore = before == null
        ? null
        : await _checkpoint(session, '', originalsOnly: true);
    await session.importPlatformSource(
      select: select,
      showProgress: showProgress,
      directory: LocalLibraryService.mediaStoreGrant,
      label: '设备音乐',
      kind: LocalSourceKind.mediaStore,
      grantRef: LocalLibraryService.mediaStoreGrant,
      driver: AndroidMediaStoreDriver(
        session.library,
        channel: channel,
        onSourceChanged: session.refreshSource,
        onCompleted: () async {
          if (before == null) return;
          final after = await _snapshot();
          if (before == after &&
              originalsBefore ==
                  await _checkpoint(session, '', originalsOnly: true)) {
            _checkpoints[session] = await _checkpoint(session, after!);
          }
        },
      ),
    );
    return true;
  }

  Future<String?> _snapshot() async {
    try {
      final value = await channel.invokeMethod<dynamic>('snapshot');
      return value is List && value.isNotEmpty ? jsonEncode(value) : null;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<String> _checkpoint(
    LocalMusicSession session,
    String snapshot, {
    bool originalsOnly = false,
  }) async {
    final sources = <Object>[];
    String? after;
    while (true) {
      final page = await session.library.sourcePage(afterId: after);
      if (page.isEmpty) break;
      for (final source in page) {
        if (originalsOnly && source.kind == LocalSourceKind.mediaStore) {
          continue;
        }
        sources.add([source.id, source.generation, source.availability.name]);
      }
      after = page.last.id;
    }
    return jsonEncode([snapshot, sources]);
  }

  /// A pull checks provider counters, and only scans changed libraries. Concurrent
  /// pulls share one operation; the refresh indicator follows actual completion.
  Future<void> synchronize(LocalMusicSession session, {bool prompt = true}) {
    final pending = _syncs[session];
    if (pending != null) return pending;
    late Future<void> operation;
    operation = _synchronize(session, prompt: prompt).whenComplete(() {
      if (identical(_syncs[session], operation)) _syncs[session] = null;
    });
    _syncs[session] = operation;
    return operation;
  }

  Future<void> _synchronize(
    LocalMusicSession session, {
    required bool prompt,
  }) async {
    if (!prompt) {
      String? after;
      var saved = false;
      while (true) {
        final page = await session.library.sourcePage(afterId: after);
        if (page.isEmpty) break;
        saved |= page.any(
          (s) => s.grantRef == LocalLibraryService.mediaStoreGrant,
        );
        after = page.last.id;
      }
      if (!saved) return;
    }
    if (session.importer.hasSession) {
      // Keep explicit pause/error controls meaningful. Never cancel another
      // directory scan just because a list was pulled.
      await session.importer.waitForSettled();
      if (session.importer.hasSession) return;
    }
    if (await _available()) {
      final snapshot = await _snapshot();
      if (snapshot != null &&
          _checkpoints[session] == await _checkpoint(session, snapshot)) {
        return;
      }
    } else if (!prompt) {
      await restore(session);
      return;
    }
    await scan(session, select: false, showProgress: false);
    await session.importer.waitForSettled();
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
    this.onCompleted,
  });
  final LocalLibraryService library;
  final MethodChannel channel;
  final Future<void> Function(String)? onSourceChanged;
  final Future<void> Function()? onCompleted;
  String? _token;
  List<LocalSource> _originalSources = [];
  int _originalSource = 0;
  String? _originalAfter, _qualityAfter;
  bool _indexed = false;
  bool _completed = false;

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
      _completed = false;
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
        _completed = page.isEmpty;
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
    if (_completed) await onCompleted?.call();
  }
}
