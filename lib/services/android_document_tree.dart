import 'package:flutter/services.dart';

import 'android_original_music.dart';
import 'local_import_controller.dart';
import 'local_library_service.dart';
import 'local_music_session.dart';

/// Thin OS cursor/grant adapter. Original recognition, index identity, tags,
/// folder membership and scan state are owned by the existing Rust library.
class AndroidDocumentTree {
  AndroidDocumentTree({MethodChannel? channel})
    : channel = channel ?? const MethodChannel('cc.baka.music/documentTree');
  final MethodChannel channel;
  static const prefix = LocalLibraryService.documentTreePrefix;

  Future<Map<String, dynamic>> _probe(String uri) async {
    final result = await channel.invokeMapMethod<String, dynamic>('probe', {
      'uri': uri,
    });
    if (result == null || result['uri'] != uri || result['label'] is! String) {
      throw const FormatException('document_tree_invalid_probe');
    }
    return result;
  }

  Future<Map<String, dynamic>?> _pick() async {
    final result = await channel.invokeMapMethod<String, dynamic>('pick');
    if (result == null) return null;
    if (result['uri'] is! String || result['label'] is! String) {
      throw const FormatException('document_tree_invalid_pick');
    }
    return result;
  }

  Future<void> _import(LocalMusicSession session, Map<String, dynamic> tree) =>
      session.importDocumentTree(
        uri: tree['uri'] as String,
        label: tree['label'] as String,
        driver: AndroidDocumentTreeDriver(
          session.library,
          channel: channel,
          onSourceChanged: session.refreshSource,
        ),
      );

  Future<bool> chooseAndScan(LocalMusicSession session) async {
    final tree = await _pick();
    if (tree == null) return false;
    await _import(session, tree);
    return true;
  }

  Future<bool> rescan(LocalMusicSession session) async {
    final source = session.selected;
    if (source == null || !(source.grantRef?.startsWith(prefix) ?? false)) {
      return false;
    }
    final uri = source.grantRef!.substring(prefix.length);
    Map<String, dynamic>? tree;
    try {
      tree = await _probe(uri);
    } on PlatformException catch (error) {
      await session.library.setSourceAvailability(
        source: source.id,
        generation: source.generation,
        availability: error.code == 'original_music_permission_required'
            ? LocalSourceAvailability.permissionRequired
            : LocalSourceAvailability.offline,
      );
      await session.refreshSource(source.id);
      tree = await _pick();
      if (tree == null) return true;
      if (tree['uri'] != uri) throw StateError('document_tree_wrong_directory');
    }
    await _import(session, tree);
    return true;
  }

  /// Probe saved trees without prompting, scanning, changing queue or opening media.
  Future<String?> restore(LocalMusicSession session) async {
    String? after, selected;
    while (true) {
      final sources = await session.library.sourcePage(afterId: after);
      if (sources.isEmpty) return selected;
      for (final source in sources) {
        if (!(source.grantRef?.startsWith(prefix) ?? false)) continue;
        selected ??= source.id;
        var availability = LocalSourceAvailability.available;
        try {
          await _probe(source.grantRef!.substring(prefix.length));
        } on PlatformException catch (error) {
          availability = error.code == 'original_music_permission_required'
              ? LocalSourceAvailability.permissionRequired
              : LocalSourceAvailability.offline;
        }
        await session.library.setSourceAvailability(
          source: source.id,
          generation: source.generation,
          availability: availability,
        );
      }
      after = sources.last.id;
    }
  }
}

class AndroidDocumentTreeDriver implements LocalImportDriver {
  AndroidDocumentTreeDriver(
    this.library, {
    MethodChannel? channel,
    AndroidOriginalMusicAccess? originals,
    this.onSourceChanged,
  }) : channel = channel ?? const MethodChannel('cc.baka.music/documentTree'),
       originals = originals ?? AndroidOriginalMusicAccess(library);
  final LocalLibraryService library;
  final MethodChannel channel;
  final AndroidOriginalMusicAccess originals;
  final Future<void> Function(String sourceId)? onSourceChanged;
  String? _token;

  @override
  Future<LocalDirectorySession> start({
    required String source,
    required String directory,
  }) async {
    final descriptor = await library.source(source);
    if (descriptor.grantRef != '${AndroidDocumentTree.prefix}$directory') {
      throw StateError('document_tree_source_mismatch');
    }
    _token = await channel.invokeMethod<String>('start', {'uri': directory});
    if (_token == null) {
      throw const FormatException('document_tree_invalid_session');
    }
    try {
      final session = await library.startDocumentTreeImport(
        uri: directory,
        label: descriptor.label,
      );
      if (session.source != source) {
        throw StateError('document_tree_source_mismatch');
      }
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
    if (_token == null) throw StateError('document_tree_released');
    try {
      final batch = await channel.invokeMapMethod<String, dynamic>('step', {
        'token': _token,
        'sequence': sequence,
      });
      final values = batch?['entries'];
      if (values is! List || values.length > 8 || batch?['complete'] is! bool) {
        throw const FormatException('document_tree_invalid_batch');
      }
      final entries = values
          .map((item) => Map<String, dynamic>.from(item as Map))
          .toList();
      for (final entry in entries) {
        if (entry['uri'] is! String ||
            entry['parentUri'] is! String ||
            entry['name'] is! String ||
            entry['relativeDirectory'] is! String) {
          throw const FormatException('document_tree_invalid_batch');
        }
      }
      return await originals.withOriginalBatch(
        entries.map((e) => e['uri'] as String).toList(),
        (files) => library.commitDocumentTreeBatch(
          source: session.source,
          generation: session.generation,
          sequence: sequence,
          complete: batch!['complete'] as bool,
          entries: List.generate(
            entries.length,
            (i) => LocalDocumentTreeEntry(
              uri: entries[i]['uri'] as String,
              name: files[i]['name'] as String,
              parentUri: entries[i]['parentUri'] as String,
              relativeDirectory: entries[i]['relativeDirectory'] as String,
              fd: files[i]['fd'] as int,
            ),
          ),
        ),
      );
    } on PlatformException catch (error) {
      if (error.code == 'original_music_permission_required' ||
          error.code == 'original_music_unavailable') {
        final source = await library.source(session.source);
        if (source.generation == session.generation) {
          var availability = error.code == 'original_music_permission_required'
              ? LocalSourceAvailability.permissionRequired
              : LocalSourceAvailability.offline;
          final root = source.grantRef!.substring(
            AndroidDocumentTree.prefix.length,
          );
          try {
            final probe = await channel.invokeMapMethod<String, dynamic>(
              'probe',
              {'uri': root},
            );
            if (probe?['uri'] != root) {
              throw const FormatException('document_tree_invalid_probe');
            }
            availability = LocalSourceAvailability.available;
          } on PlatformException catch (failure) {
            availability = failure.code == 'original_music_permission_required'
                ? LocalSourceAvailability.permissionRequired
                : LocalSourceAvailability.offline;
          }
          if (availability == LocalSourceAvailability.available) {
            await library.fail(source.id, source.generation);
          } else {
            await library.setSourceAvailability(
              source: source.id,
              generation: source.generation,
              availability: availability,
            );
          }
          if (onSourceChanged != null) await onSourceChanged!(source.id);
        }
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
