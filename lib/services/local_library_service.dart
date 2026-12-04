import 'dart:async';

import 'package:flutter/foundation.dart';

import '../rust/bridge.dart';
import 'local_writable_asset_access.dart';
import 'library_service.dart';

/// Best-effort native tags/properties; status is parsed, limited or unavailable.
class LocalAudioMetadata {
  LocalAudioMetadata.fromJson(Map<String, dynamic> json)
    : status = json['status'] as String,
      title = json['title'] as String?,
      artists = List<String>.unmodifiable(
        (json['artists'] as List).cast<String>(),
      ),
      album = json['album'] as String?,
      albumArtists = List<String>.unmodifiable(
        (json['albumArtists'] as List? ?? const []).cast<String>(),
      ),
      releaseDate = json['releaseDate'] as String?,
      recordingDate = json['recordingDate'] as String?,
      originalReleaseDate = json['originalReleaseDate'] as String?,
      discNumber = json['discNumber'] as int?,
      trackNumber = json['trackNumber'] as int?,
      durationMs = json['durationMs'] as int?,
      sampleRate = json['sampleRate'] as int?,
      channels = json['channels'] as int?,
      bitDepth = json['bitDepth'] as int?,
      fileName = json['fileName'] as String?,
      format = json['format'] as String?,
      codec = json['codec'] as String?,
      bitrateKbps = json['bitrateKbps'] as int?,
      quality = json['quality'] as String?;
  final String status;
  final String? title;
  final List<String> artists;
  final String? album;
  final List<String> albumArtists;

  /// Raw tag dates retain their precision; unknown values are never inferred.
  final String? releaseDate;
  final String? recordingDate;
  final String? originalReleaseDate;
  final int? discNumber;
  final int? trackNumber;
  final int? durationMs;
  final int? sampleRate;
  final int? channels;
  final int? bitDepth;
  final String? fileName, format, codec, quality;
  final int? bitrateKbps;
}

/// Native local URI and optional-quality metadata, not proof of playability.
class LocalMediaSource {
  LocalMediaSource.fromJson(Map<String, dynamic> json)
    : assetId = json['assetId'] as String,
      trackId = json['trackId'] as String,
      sourceId = json['sourceId'] as String,
      metadataPersistence = json['metadataPersistence'] as String,
      artwork = json['artwork'] as String?,
      playbackSource = (json['playbackSource'] as Map?)
          ?.cast<String, dynamic>(),
      originalUri = json['uri'] as String,
      uri = Uri.parse(json['uri'] as String),
      metadata = LocalAudioMetadata.fromJson(
        json['metadata'] as Map<String, dynamic>,
      );
  final String assetId;
  final String trackId;
  final String sourceId;
  final Uri uri;
  final String originalUri;
  final LocalAudioMetadata metadata;
  final String metadataPersistence;
  final String? artwork;
  final Map<String, dynamic>? playbackSource;
}

class LocalMetadataEntry {
  LocalMetadataEntry.fromJson(Map<String, dynamic> json)
    : asset = LocalAsset.fromJson(json['asset'] as Map<String, dynamic>),
      metadata = json['metadata'] == null
          ? null
          : LocalAudioMetadata.fromJson(
              json['metadata'] as Map<String, dynamic>,
            ),
      stale = json['stale'] as bool,
      favorite = json['favorite'] as bool? ?? false;
  final LocalAsset asset;
  final LocalAudioMetadata? metadata;
  final bool stale;
  final bool favorite;
}

class LocalPlaylist {
  LocalPlaylist.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      title = json['title'] as String,
      trackCount = json['trackCount'] as int;
  final String id, title;
  final int trackCount;
}

class LocalPlaylistEntry {
  LocalPlaylistEntry.fromJson(Map<String, dynamic> json)
    : track = LocalMetadataEntry.fromJson(json),
      position = json['position'] as String,
      sourceAvailability = LocalSourceAvailability.values.byName(
        json['sourceAvailability'] as String,
      );
  final LocalMetadataEntry track;
  final String position;
  final LocalSourceAvailability sourceAvailability;
}

/// Platform adapters provide locators verbatim; Rust owns identity policy.
class LocalObservation {
  const LocalObservation({
    required this.locator,
    required this.size,
    this.modifiedMs,
  });
  final String locator;
  final int size;
  final int? modifiedMs;

  Map<String, Object?> toJson() => {
    'locator': locator,
    'size': size,
    'modifiedMs': modifiedMs,
  };
}

/// One OS-authorized original in a scoped tree batch. The caller holds [fd]
/// until the native call completes; the descriptor is never persisted.
class LocalDocumentTreeEntry {
  const LocalDocumentTreeEntry({
    required this.uri,
    required this.name,
    required this.parentUri,
    required this.relativeDirectory,
    required this.fd,
  });
  final String uri, name, parentUri, relativeDirectory;
  final int fd;
  Map<String, Object?> toJson() => {
    'uri': uri,
    'name': name,
    'parentUri': parentUri,
    'relativeDirectory': relativeDirectory,
    'fd': fd,
  };
}

class LocalAsset {
  LocalAsset.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      trackId = json['trackId'] as String,
      sourceId = json['sourceId'] as String,
      available = json['available'] as bool,
      metadataRevision = json['metadataRevision'] as int,
      observation = LocalObservation(
        locator: (json['observed'] as Map)['locator'] as String,
        size: (json['observed'] as Map)['size'] as int,
        modifiedMs: (json['observed'] as Map)['modifiedMs'] as int?,
      );
  final String id;
  final String trackId;
  final String sourceId;
  final bool available;
  final int metadataRevision;
  final LocalObservation observation;
}

enum LocalScanState { idle, running, paused, cancelled, failed, complete }

class LocalScanProgress {
  LocalScanProgress.fromJson(Map<String, dynamic> json)
    : generation = json['generation'] as String,
      nextSequence = json['nextSequence'] as String,
      committedObservations = int.parse(
        json['committedObservations'] as String,
      ),
      state = LocalScanState.values.byName(json['state'] as String);
  // Rust counters travel as decimal strings, never through a JS double.
  final String generation;
  final String nextSequence;
  final int committedObservations;
  final LocalScanState state;
}

enum LocalSourceKind {
  manualBatch,
  directory,
  documentTree,
  mediaStore,
  securityScopedBookmark,
  managedFiles,
}

enum LocalSourceAvailability { available, permissionRequired, offline }

/// Reference keys belong to the platform adapter, not to a media path resolver.
/// No bookmark bytes, persisted permission tokens or device IDs belong here.
class LocalSource {
  LocalSource.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      label = json['label'] as String,
      kind = LocalSourceKind.values.byName(json['kind'] as String),
      grantRef = json['grantRef'] as String?,
      availability = LocalSourceAvailability.values.byName(
        json['availability'] as String,
      ),
      generation = json['generation'] as String;
  final String id;
  final String label;
  final LocalSourceKind kind;
  final String? grantRef;
  final LocalSourceAvailability availability;
  final String generation;
}

/// Process-local token. Never persist or send it to a different service owner.
class LocalDirectorySession {
  LocalDirectorySession._(
    this._owner,
    this._token,
    this.source,
    this.generation,
  );
  final LocalLibraryService _owner;
  final String _token;
  final String source;
  final String generation;
}

class LocalDirectoryStep {
  LocalDirectoryStep.fromJson(Map<String, dynamic> json)
    : examined = json['examined'] as int,
      skipped = json['skipped'] as int,
      imported = json['imported'] as int,
      complete = json['complete'] as bool,
      enriching = json['enriching'] == true,
      nextSequence = json['nextSequence'] as String;
  final int examined;
  final int skipped;
  final int imported;
  final bool complete;
  final bool enriching;
  final String nextSequence;
}

/// The OS adapter owns original-document access; native bindings stay scoped to a read.
abstract interface class LocalAssetAccess {
  Future<T> read<T>(String assetId, Future<T> Function() operation);
}

/// Platform-owned original deletion. False means the user declined system consent.
/// The library record is removed only after this confirms the original is gone.
abstract interface class LocalDeletableAssetAccess implements LocalAssetAccess {
  Future<bool> deleteOriginal(String assetId);
}

/// Optional platform cleanup after native source deletion has committed.
/// Adapters defer OS cleanup failures; deletion must not be reported as failed
/// simply because an opaque grant could not yet be forgotten.
abstract interface class LocalSourceRemovalAccess implements LocalAssetAccess {
  Future<void> sourceRemoved(LocalSource source);
}

/// Optional lyric-specific OS access; avoids sibling queries for artwork/tags.
abstract interface class LocalLyricAssetAccess implements LocalAssetAccess {
  Future<Map<String, dynamic>> readLyrics(
    String assetId,
    Future<Map<String, dynamic>> Function() operation,
  );
}

/// Explicit, lazy database owner over the existing worker-isolate bridge.
/// Does not activate plugins, request permissions or scan files on its own.
class LocalLibraryService {
  static const documentTreePrefix = 'android-document-tree-v1:';
  static const mediaStoreGrant = 'android-media-store-v1:external';
  LocalAssetAccess? assetAccess;
  Future<T> _withAsset<T>(String id, Future<T> Function() read) =>
      assetAccess?.read(id, read) ?? read();

  Future<LocalAsset> asset(String id) async => LocalAsset.fromJson(
    await _action({'op': 'asset', 'assetId': id}) as Map<String, dynamic>,
  );

  /// Indexed metadata and exact album membership, including offline sources.
  Future<Map<String, dynamic>> trackDetails(String id) async =>
      Map<String, dynamic>.from(
        await _action({'op': 'trackDetails', 'assetId': id}) as Map,
      );
  Future<Map<String, dynamic>> importDocument({
    required String uri,
    required String name,
    required int fd,
  }) async => await _directoryCommand({
    'op': 'importDocument',
    'uri': uri,
    'name': name,
    'fd': fd,
  }) as Map<String, dynamic>;
  Future<void> bindDocument(String id, int fd) async {
    await _directoryCommand({'op': 'bindDocument', 'assetId': id, 'fd': fd});
  }

  /// Starts a new native generation for an OS-verified tree grant.
  /// This method does not select a source, enumerate files or replace playback.
  Future<LocalSource> startDocumentTree({
    required String uri,
    required String label,
  }) async => LocalSource.fromJson(
    (await _directoryCommand({
          'op': 'documentTreeStart',
          'uri': uri,
          'label': label,
        }) as Map)['source']
        as Map<String, dynamic>,
  );

  Future<LocalDirectorySession> startDocumentTreeImport({
    required String uri,
    required String label,
  }) async {
    final source = await startDocumentTree(uri: uri, label: label);
    return LocalDirectorySession._(
      this,
      'document-tree',
      source.id,
      source.generation,
    );
  }

  Future<LocalDirectoryStep> commitDocumentTreeBatch({
    required String source,
    required String generation,
    required String sequence,
    required List<LocalDocumentTreeEntry> entries,
    required bool complete,
  }) async {
    final step = LocalDirectoryStep.fromJson(
      await _directoryCommand({
        'op': 'documentTreeBatch',
        'source': source,
        'generation': generation,
        'sequence': sequence,
        'entries': entries
            .map((entry) => entry.toJson())
            .toList(growable: false),
        'complete': complete,
      }) as Map<String, dynamic>,
    );
    _notifyScanComplete(step);
    return step;
  }

  Future<LocalDirectorySession> startMediaStoreImport() async {
    final result = await _directoryCommand({'op': 'mediaStoreStart'}) as Map;
    final source = LocalSource.fromJson(
      result['source'] as Map<String, dynamic>,
    );
    return LocalDirectorySession._(
      this,
      'media-store',
      source.id,
      source.generation,
    );
  }

  Future<LocalDirectoryStep> commitMediaStoreBatch({
    required LocalDirectorySession session,
    required String sequence,
    required List<Map<String, dynamic>> entries,
    required bool complete,
  }) async {
    _checkSession(session);
    final step = LocalDirectoryStep.fromJson(
      await _directoryCommand({
        'op': 'mediaStoreBatch',
        'source': session.source,
        'generation': session.generation,
        'sequence': sequence,
        'entries': entries,
        'complete': complete,
      }) as Map<String, dynamic>,
    );
    _notifyScanComplete(step);
    return step;
  }

  Future<void> recordMediaStoreOriginals(
    LocalDirectorySession session,
    List<Map<String, dynamic>> entries,
  ) async {
    _checkSession(session);
    await _directoryCommand({
      'op': 'mediaStoreOriginals',
      'source': session.source,
      'generation': session.generation,
      'entries': entries,
    });
  }

  void _notifyScanComplete(LocalDirectoryStep step) {
    if (!step.complete) return;
    // Native synchronization can remove members from both retained views.
    favoritesRevision.value++;
    playlistsRevision.value++;
  }

  /// Tree assets need the provider's display name, not a decoded URI basename.
  Future<void> bindTreeDocument(String id, int fd, String name) async {
    await _directoryCommand({
      'op': 'bindDocument',
      'assetId': id,
      'fd': fd,
      'name': name,
    });
  }

  Future<void> releaseDocument(String id) async {
    await _directoryCommand({'op': 'releaseDocument', 'assetId': id});
  }

  /// Shared invalidation only; persisted state is owned by Rust, never Dart.
  static final favoritesRevision = ValueNotifier<int>(0);
  static final playlistsRevision = ValueNotifier<int>(0);
  static final assetsRevision = ValueNotifier<int>(0);
  LocalLibraryService._(this._bridge, this._handle);
  final RustBridge _bridge;
  final String _handle;
  final Zone _ownerZone = Zone.current;
  Future<void> _tail = Future<void>.value();
  Future<void>? _closing;
  static final _assetMutationZone = Object();
  final _assetMutations = <Future<bool>>{};
  final _assetMutationTokens = <Object>{};
  bool get _ownsAssetMutation =>
      _assetMutationTokens.contains(Zone.current[_assetMutationZone]);

  static Future<LocalLibraryService> open({
    required RustBridge bridge,
    required String directory,
  }) async {
    final response = await bridge.callEntry('', '__localLibrary', [
      {
        'version': 1,
        'command': {'op': 'open', 'directory': directory},
      },
    ]);
    return LocalLibraryService._(
      bridge,
      (response as Map<String, dynamic>)['handle'] as String,
    );
  }

  Future<T> _enqueue<T>(Future<T> Function() task) {
    final result = Completer<T>();
    _ownerZone.run(() {
      final next = _tail.then((_) => task());
      // Keep native transport in its owner's zone, while delivering outcomes
      // through the caller's future (including callers in a different error zone).
      _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
      next.then(
        result.complete,
        onError: (Object error, StackTrace stack) {
          result.completeError(error, stack);
        },
      );
    });
    return result.future;
  }

  Future<Object?> _action(Map<String, Object?> action) {
    if (_closing != null && !_ownsAssetMutation) {
      return Future.error(StateError('local_library_service_closed'));
    }
    return _enqueue(
      () => _bridge.callEntry('', '__localLibrary', [
        {
          'version': 1,
          'command': {'op': 'execute', 'handle': _handle, 'action': action},
        },
      ]),
    );
  }

  Future<Object?> _directoryCommand(Map<String, Object?> command) {
    if (_closing != null && !_ownsAssetMutation) {
      return Future.error(StateError('local_library_service_closed'));
    }
    return _enqueue(
      () => _bridge.callEntry('', '__localLibrary', [
        {
          'version': 1,
          'command': {...command, 'handle': _handle},
        },
      ]),
    );
  }

  void _checkSession(LocalDirectorySession session) {
    if (!identical(session._owner, this)) {
      throw StateError('local_library_session_owner_mismatch');
    }
  }

  /// Bind after the platform adapter has verified the OS grant and local path.
  /// Returns the canonical directory required by startDirectoryImport.
  /// Owner close or a source generation change requires a new binding.
  Future<String> bindDirectoryImport({
    required String source,
    required String generation,
    required String grantRef,
    required String directory,
    String? previousDirectory,
  }) async {
    final result = await _directoryCommand({
      'op': 'directoryBind',
      'source': source,
      'generation': generation,
      'grantRef': grantRef,
      'directory': directory,
      'previousDirectory': ?previousDirectory,
    }) as Map;
    if (result['relocated'] == true) {
      // Existing retained collections must reread their original-file locators.
      favoritesRevision.value++;
      playlistsRevision.value++;
    }
    return result['directory'] as String;
  }

  /// Internal path-adapter API: caller must resolve an explicitly selected and
  /// authorized source to its matching directory. No OS grant is acquired here.
  Future<LocalDirectorySession> startDirectoryImport({
    required String source,
    required String directory,
  }) async {
    final json = await _directoryCommand({
      'op': 'directoryStart',
      'source': source,
      'directory': directory,
    }) as Map<String, dynamic>;
    return LocalDirectorySession._(
      this,
      json['session'] as String,
      source,
      json['generation'] as String,
    );
  }

  /// Start with sequence "0"; advance only to the acknowledged nextSequence.
  /// Retry a lost response using the SAME sequence and budget. Native caches
  /// only the most recent success, including the final completion response.
  /// This is not cross-process recovery; after owner loss start a new scan.
  Future<LocalDirectoryStep> stepDirectoryImport(
    LocalDirectorySession session, {
    required String sequence,
    int budget = 128,
  }) async {
    _checkSession(session);
    final step = LocalDirectoryStep.fromJson(
      await _directoryCommand({
        'op': 'directoryStep',
        'session': session._token,
        'budget': budget,
        'sequence': sequence,
      }) as Map<String, dynamic>,
    );
    _notifyScanComplete(step);
    return step;
  }

  Future<void> pauseDirectoryImport(LocalDirectorySession session) async {
    _checkSession(session);
    await pause(session.source, session.generation);
  }

  Future<void> resumeDirectoryImport(LocalDirectorySession session) async {
    _checkSession(session);
    await resume(session.source, session.generation);
  }

  Future<void> cancelDirectoryImport(LocalDirectorySession session) async {
    _checkSession(session);
    await cancel(session.source, session.generation);
  }

  /// Releases the iterator only. Cancel active imports first; completed imports
  /// can be released directly. Native rejects stale tokens after release/reopen.
  Future<void> releaseDirectoryImport(LocalDirectorySession session) async {
    _checkSession(session);
    await _directoryCommand({
      'op': 'directoryRelease',
      'session': session._token,
    });
  }

  Future<LocalSource> registerSource({
    required String label,
    required LocalSourceKind kind,
    required String grantRef,
  }) async => LocalSource.fromJson(
    await _action({
      'op': 'registerSource',
      'label': label,
      'kind': kind.name,
      'grantRef': grantRef,
    }) as Map<String, dynamic>,
  );

  Future<LocalSource> source(String id) async => LocalSource.fromJson(
    await _action({'op': 'source', 'source': id}) as Map<String, dynamic>,
  );

  Future<int> missingCount(String source) async =>
      await _action({'op': 'missingCount', 'source': source}) as int;

  Future<List<LocalCollectionSummary>> collectionIndex(
    String kind, {
    String? source,
    int limit = 50000,
  }) async =>
      (await _action({
            'op': 'collectionIndex',
            'kind': kind,
            'source': source,
            'limit': limit,
          }) as List)
          .map(
            (entry) =>
                LocalCollectionSummary.fromJson(entry as Map<String, dynamic>),
          )
          .toList(growable: false);

  Future<bool> wasSourceRemoved({
    required LocalSourceKind kind,
    required String grantRef,
  }) async => await _action({
    'op': 'wasSourceRemoved',
    'kind': kind.name,
    'grantRef': grantRef,
  }) as bool;

  Future<int> removeMissing(String source) async {
    final removed =
        await _action({'op': 'removeMissing', 'source': source}) as int;
    favoritesRevision.value++;
    playlistsRevision.value++;
    return removed;
  }

  void _notifyAssetRemoval() {
    assetsRevision.value++;
    favoritesRevision.value++;
    playlistsRevision.value++;
  }

  /// Remove an indexed song without touching its original file. Native scan
  /// exclusions keep subsequent refreshes from silently adding it back.
  Future<void> removeAsset({
    required String assetId,
    required String trackId,
  }) async {
    await _action({
      'op': 'removeAsset',
      'assetId': assetId,
      'trackId': trackId,
    });
    _notifyAssetRemoval();
  }

  /// Delete the authorized original first, then remove its library entry.
  /// A declined platform consent leaves the record and file unchanged.
  Future<bool> deleteAsset({required String assetId, required String trackId}) {
    if (_closing != null) {
      return Future.error(StateError('local_library_service_closed'));
    }
    final token = Object();
    _assetMutationTokens.add(token);
    final operation = runZoned(
      () => _deleteAsset(assetId: assetId, trackId: trackId),
      zoneValues: {_assetMutationZone: token},
    );
    _assetMutations.add(operation);
    return operation.whenComplete(() {
      _assetMutations.remove(operation);
      _assetMutationTokens.remove(token);
    });
  }

  Future<bool> _deleteAsset({
    required String assetId,
    required String trackId,
  }) async {
    final original = await asset(assetId);
    if (original.trackId != trackId) {
      throw StateError('local_media_invalid_identity');
    }
    final descriptor = await source(original.sourceId);
    final access = assetAccess;
    if (descriptor.kind != LocalSourceKind.directory) {
      if (access is! LocalDeletableAssetAccess) {
        throw UnsupportedError('local_original_deletion_unavailable');
      }
      if (!await access.deleteOriginal(assetId)) return false;
      await _action({
        'op': 'completeExternalDeletion',
        'assetId': assetId,
        'trackId': trackId,
      });
    } else {
      await _withAsset(
        assetId,
        () => _directoryCommand({
          'op': 'deleteAsset',
          'assetId': assetId,
          'trackId': trackId,
        }),
      );
    }
    _notifyAssetRemoval();
    return true;
  }

  Future<int> removeSource(String source) async {
    final access = assetAccess;
    final descriptor = access is LocalSourceRemovalAccess
        ? await this.source(source)
        : null;
    final removed =
        await _action({'op': 'removeSource', 'source': source}) as int;
    favoritesRevision.value++;
    playlistsRevision.value++;
    if (access is LocalSourceRemovalAccess && descriptor != null) {
      await access.sourceRemoved(descriptor);
    }
    return removed;
  }

  Future<List<LocalSource>> sourcePage({
    String? afterId,
    int limit = 100,
  }) async => List<LocalSource>.unmodifiable(
    (await _action({'op': 'sourcePage', 'afterId': afterId, 'limit': limit})
            as List)
        .map((item) => LocalSource.fromJson(item as Map<String, dynamic>)),
  );

  /// Call only after the platform adapter checks the actual OS grant/device.
  Future<LocalSource> setSourceAvailability({
    required String source,
    required String generation,
    required LocalSourceAvailability availability,
  }) async => LocalSource.fromJson(
    await _action({
      'op': 'setSourceAvailability',
      'source': source,
      'generation': generation,
      'availability': availability.name,
    }) as Map<String, dynamic>,
  );

  Future<Map<String, dynamic>> documentLyricsContext(String id) async =>
      await _directoryCommand({'op': 'documentLyricsContext', 'assetId': id})
          as Map<String, dynamic>;

  Future<List<Map<String, dynamic>>> selectDocumentLyrics(
    String id,
    String parentUri,
    List<Map<String, dynamic>> entries,
  ) async => (await _directoryCommand({
    'op': 'selectDocumentLyrics',
    'assetId': id,
    'parentUri': parentUri,
    'entries': entries,
  }) as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();

  Future<Map<String, dynamic>> resolveDocumentLyrics(
    String id,
    List<Map<String, dynamic>> entries,
  ) async => await _directoryCommand({
    'op': 'resolveDocumentLyrics',
    'assetId': id,
    'entries': entries,
  }) as Map<String, dynamic>;

  Future<LocalAudioMetadata> resolveMetadata(String assetId) =>
      _withAsset(assetId, () async {
        final result = await _directoryCommand({
          'op': 'resolveMetadata',
          'assetId': assetId,
        }) as Map;
        return LocalAudioMetadata.fromJson(
          Map<String, dynamic>.from(result['metadata'] as Map),
        );
      });

  /// Resolves only authorized original files. No plugin or online substitution.
  Future<Map<String, dynamic>> resolveLyrics(String assetId) {
    Future<Map<String, dynamic>> operation() async =>
        await _directoryCommand({'op': 'resolveLyrics', 'assetId': assetId})
            as Map<String, dynamic>;
    final access = assetAccess;
    return access is LocalLyricAssetAccess
        ? access.readLyrics(assetId, operation)
        : _withAsset(assetId, operation);
  }

  /// Updates only selected media tags on the authorized original.
  Future<Map<String, dynamic>> embedMedia({
    required String assetId,
    required String trackId,
    String? lyrics,
    String? coverBase64,
  }) async {
    Future<Map<String, dynamic>> operation() async => Map<String, dynamic>.from(
      await _directoryCommand({
        'op': 'embedMedia',
        'assetId': assetId,
        'trackId': trackId,
        'lyrics': ?lyrics,
        'coverBase64': ?coverBase64,
      }) as Map,
    );
    final access = assetAccess;
    final result = access is LocalWritableAssetAccess
        ? await (access as LocalWritableAssetAccess).write(assetId, operation)
        : await _withAsset(assetId, operation);
    return result;
  }

  /// Best-effort embedded art; validates the bound source without updating tags.
  Future<String?> resolveArtwork(String assetId) => _withAsset(
    assetId,
    () async {
      final result = await _directoryCommand({
        'op': 'resolveArtwork',
        'assetId': assetId,
      }) as Map;
      final uri = Uri.tryParse(result['artwork'] as String? ?? '');
      return uri?.scheme == 'file' && uri!.host.isEmpty ? uri.toString() : null;
    },
  );

  Future<LocalMediaSource> resolveAsset(String assetId) => _withAsset(
    assetId,
    () async => LocalMediaSource.fromJson(
      await _directoryCommand({'op': 'resolveAsset', 'assetId': assetId})
          as Map<String, dynamic>,
    ),
  );

  /// Prepares playback while the OS adapter still holds the original asset.
  Future<LocalMediaSource> resolvePlayback(
    String assetId, {
    bool softwareFlac = false,
  }) async {
    String? preparedLease;
    try {
      return await _withAsset(assetId, () async {
        final result = await _directoryCommand({
          'op': 'resolvePlayback',
          'assetId': assetId,
          'softwareFlac': softwareFlac,
        }) as Map<String, dynamic>;
        preparedLease =
            (result['playbackSource'] as Map?)?['_playbackLease'] as String?;
        return LocalMediaSource.fromJson(result);
      });
    } catch (_) {
      if (preparedLease != null) {
        try {
          await _bridge.callEntry('', '__releasePlaybackSource', [
            preparedLease,
          ]);
        } catch (_) {
          // Engine shutdown owns remaining resources.
        }
      }
      rethrow;
    }
  }

  Future<Map<String, Object?>> _countedBrowseScope(
    Map<String, Object?> scope,
  ) async {
    if (scope['sort'] != 'playCountDesc' || scope.containsKey('playCounts')) {
      return scope;
    }
    // Scope the statistics read to current identities, including source/search
    // filters, so unrelated historical counts cannot exhaust the browse budget.
    final index = await _action({
      'op': 'browseIndex',
      'scope': {...scope, 'sort': 'sizeDesc'},
    }) as Map;
    final ids = [
      for (final entry in index['entries'] as List) entry['trackId'] as String,
    ];
    return {
      ...scope,
      'playCounts': await (await LibraryService.open()).localPlayCounts(
        trackIds: ids,
      ),
    };
  }

  Future<Map<String, dynamic>> browseIndex(Map<String, Object?> scope) async {
    final countedScope = await _countedBrowseScope(scope);
    final result = Map<String, dynamic>.from(
      await _action({'op': 'browseIndex', 'scope': countedScope}) as Map,
    );
    if (countedScope['sort'] == 'playCountDesc') {
      // Playback from this displayed index keeps its exact count snapshot.
      result['playCounts'] = countedScope['playCounts'];
    }
    return result;
  }

  Future<List<LocalMetadataEntry>> metadataByIds(List<String> ids) async => [
    for (final entry
        in await _action({'op': 'metadataByIds', 'assetIds': ids}) as List)
      LocalMetadataEntry.fromJson(Map<String, dynamic>.from(entry as Map)),
  ];

  Future<String> createSource() async =>
      ((await _action({'op': 'createSource'})) as Map)['sourceId'] as String;

  Future<List<String>> sources({String? afterId, int limit = 100}) async =>
      List<String>.unmodifiable(
        (await _action({
          'op': 'sources',
          'afterId': afterId,
          'limit': limit,
        }) as List).cast<String>(),
      );

  Future<String> startScan(String source) async =>
      ((await _action({'op': 'startScan', 'source': source}))
              as Map)['generation']
          as String;

  Future<LocalScanProgress> progress(String source) async =>
      LocalScanProgress.fromJson(
        await _action({'op': 'progress', 'source': source})
            as Map<String, dynamic>,
      );

  /// Returns true for an already committed identical batch. Rust owns bounds,
  /// identity reconciliation, transaction rollback and missing-asset policy.
  Future<bool> commitBatch({
    required String source,
    required String generation,
    required String sequence,
    required List<LocalObservation> observations,
    required bool complete,
  }) async =>
      ((await _action({
            'op': 'commitBatch',
            'source': source,
            'generation': generation,
            'sequence': sequence,
            'observations': observations
                .map((o) => o.toJson())
                .toList(growable: false),
            'complete': complete,
          })) as Map)['replayed']
          as bool;

  /// Manual playlists belong to the independent native local database.
  Future<LocalPlaylist> createPlaylist(String title) async {
    final playlist = LocalPlaylist.fromJson(
      await _action({'op': 'createPlaylist', 'title': title})
          as Map<String, dynamic>,
    );
    playlistsRevision.value++;
    return playlist;
  }

  Future<LocalPlaylist> createPlaylistWithTrack(
    String title, {
    required String trackId,
    required String assetId,
  }) async {
    final playlist = LocalPlaylist.fromJson(
      await _action({
        'op': 'createPlaylistWithTrack',
        'title': title,
        'trackId': trackId,
        'assetId': assetId,
      }) as Map<String, dynamic>,
    );
    playlistsRevision.value++;
    return playlist;
  }

  Future<LocalPlaylist> playlist(String id) async => LocalPlaylist.fromJson(
    await _action({'op': 'playlist', 'id': id}) as Map<String, dynamic>,
  );

  Future<List<LocalPlaylist>> playlists({
    String? afterId,
    int limit = 50,
  }) async => List.unmodifiable(
    (await _action({'op': 'playlists', 'afterId': afterId, 'limit': limit})
            as List)
        .map((json) => LocalPlaylist.fromJson(json as Map<String, dynamic>)),
  );

  Future<void> renamePlaylist(String id, String title) async {
    await _action({'op': 'renamePlaylist', 'id': id, 'title': title});
    playlistsRevision.value++;
  }

  Future<void> deletePlaylist(String id) async {
    await _action({'op': 'deletePlaylist', 'id': id});
    playlistsRevision.value++;
  }

  /// Save all local playlist IDs in their intended overview order.
  /// A changed catalog rejects the snapshot so callers can refresh and retry.
  Future<void> savePlaylistOrder(List<String> ids) async {
    await _action({'op': 'savePlaylistOrder', 'ids': List<String>.of(ids)});
    playlistsRevision.value++;
  }

  Future<int> deletePlaylists(List<String> ids) async {
    if (ids.isEmpty) return 0;
    final removed = await _action({
      'op': 'deletePlaylists',
      'ids': List<String>.of(ids),
    }) as int;
    if (removed > 0) playlistsRevision.value++;
    return removed;
  }

  Future<int> removePlaylistTracks(
    String id,
    List<({String trackId, String assetId})> tracks,
  ) async {
    if (tracks.isEmpty) return 0;
    final removed = await _action({
      'op': 'removePlaylistTracks',
      'id': id,
      'tracks': [
        for (final track in tracks)
          {'trackId': track.trackId, 'assetId': track.assetId},
      ],
    }) as int;
    if (removed > 0) playlistsRevision.value++;
    return removed;
  }

  Future<void> setPlaylistTrack(
    String id, {
    required String trackId,
    required String assetId,
    required bool present,
  }) async {
    await _action({
      'op': 'setPlaylistTrack',
      'id': id,
      'trackId': trackId,
      'assetId': assetId,
      'present': present,
    });
    playlistsRevision.value++;
  }

  Future<int> addPlaylistTracks(
    String id,
    List<({String trackId, String assetId})> tracks,
  ) async {
    if (tracks.isEmpty) return 0;
    final added = await _action({
      'op': 'addPlaylistTracks',
      'id': id,
      'tracks': [
        for (final track in tracks)
          {'trackId': track.trackId, 'assetId': track.assetId},
      ],
    }) as int;
    if (added > 0) playlistsRevision.value++;
    return added;
  }

  Future<bool> movePlaylistTrack(
    String id, {
    required String trackId,
    required String assetId,
    required String expectedPosition,
    required bool up,
  }) async {
    final moved = await _action({
      'op': 'movePlaylistTrack',
      'id': id,
      'trackId': trackId,
      'assetId': assetId,
      'expectedPosition': expectedPosition,
      'direction': up ? 'up' : 'down',
    }) as bool;
    if (moved) playlistsRevision.value++;
    return moved;
  }

  Future<LocalPlaylistPlayback> playlistPlayback(String id) async =>
      LocalPlaylistPlayback.fromJson(
        await _action({'op': 'playlistPlayback', 'id': id})
            as Map<String, dynamic>,
      );

  Future<List<LocalPlaylistEntry>> playlistPage(
    String id, {
    String afterPosition = '0',
    int limit = 50,
  }) async => List.unmodifiable(
    (await _action({
      'op': 'playlistPage',
      'id': id,
      'afterPosition': afterPosition,
      'limit': limit,
    }) as List).map(
      (json) => LocalPlaylistEntry.fromJson(json as Map<String, dynamic>),
    ),
  );

  /// Native total includes retained favorites whose originals are unavailable.
  Future<int> favoriteCount() async =>
      await _action({'op': 'favoriteCount'}) as int;

  /// Favorites remain readable without a root binding or an available file.
  Future<bool> isFavorite(String trackId) async =>
      await _action({'op': 'isFavorite', 'trackId': trackId}) as bool;

  Future<void> setFavorite({
    required String trackId,
    required String assetId,
    required bool favorite,
  }) async {
    await _action({
      'op': 'setFavorite',
      'trackId': trackId,
      'assetId': assetId,
      'favorite': favorite,
    });
    favoritesRevision.value++;
  }

  Future<List<LocalMetadataEntry>> favoritePage(
    String source, {
    String? query,
    String? afterId,
    int limit = 100,
  }) async => List<LocalMetadataEntry>.unmodifiable(
    (await _action({
      'op': 'favoritePage',
      'source': source,
      'query': query,
      'afterId': afterId,
      'limit': limit,
    }) as List).map(
      (item) => LocalMetadataEntry.fromJson(item as Map<String, dynamic>),
    ),
  );

  /// Bounded exact artist snapshot; recheck source availability before playback.
  Future<LocalPlaylistPlayback> artistPlayback(
    String source,
    String artist,
  ) async => LocalPlaylistPlayback.fromJson(
    await _action({'op': 'artistPlayback', 'source': source, 'artist': artist})
        as Map<String, dynamic>,
  );

  Future<LocalPlaylistPlayback> favoritesPlayback({String? query}) async =>
      LocalPlaylistPlayback.fromJson(
        await _action({'op': 'favoritesPlayback', 'query': query})
            as Map<String, dynamic>,
      );

  Future<LocalPlaylistPlayback> browsePlayback({
    String? source,
    String? query,
    Map<String, Object?>? scope,
  }) async => LocalPlaylistPlayback.fromJson(
    await _action({
      'op': 'browsePlayback',
      'source': source,
      'query': query,
      if (scope != null) 'scope': await _countedBrowseScope(scope),
    }) as Map<String, dynamic>,
  );

  /// Cross-source stored favorites; callers must check source availability before playback.
  Future<List<LocalMetadataEntry>> allFavoritesPage({
    String? query,
    String? afterId,
    int limit = 50,
  }) async => List.unmodifiable(
    (await _action({
      'op': 'allFavoritesPage',
      'query': query,
      'afterId': afterId,
      'limit': limit,
    }) as List).map(
      (item) => LocalMetadataEntry.fromJson(item as Map<String, dynamic>),
    ),
  );

  /// Bounded full group snapshot in native disc/track order. Recheck availability before play.
  Future<LocalPlaylistPlayback> albumPlayback(
    String source,
    String key,
  ) async => LocalPlaylistPlayback.fromJson(
    await _action({'op': 'albumPlayback', 'source': source, 'key': key})
        as Map<String, dynamic>,
  );

  /// Persisted immediate parents, including unavailable assets. Not a recursive tree.
  Future<List<LocalFolder>> foldersPage(
    String source, {
    String? afterId,
    int limit = 50,
  }) async => List.unmodifiable(
    (await _action({
      'op': 'foldersPage',
      'source': source,
      'afterId': afterId,
      'limit': limit,
    }) as List).map(
      (item) => LocalFolder.fromJson(item as Map<String, dynamic>),
    ),
  );

  /// Full direct-member snapshot in native asset-ID order; recheck before play.
  Future<LocalPlaylistPlayback> folderPlayback(
    String source,
    String directoryId,
  ) async => LocalPlaylistPlayback.fromJson(
    await _action({
      'op': 'folderPlayback',
      'source': source,
      'directoryId': directoryId,
    }) as Map<String, dynamic>,
  );

  Future<List<LocalMetadataEntry>> folderTracks(
    String source,
    String directoryId, {
    String? afterId,
    int limit = 50,
  }) async => List.unmodifiable(
    (await _action({
      'op': 'folderTracks',
      'source': source,
      'directoryId': directoryId,
      'afterId': afterId,
      'limit': limit,
    }) as List).map(
      (item) => LocalMetadataEntry.fromJson(item as Map<String, dynamic>),
    ),
  );

  /// Indexed candidate groups; keys are opaque cursors, not permanent album IDs.
  Future<List<LocalAlbumGroup>> albumGroupsPage(
    String source, {
    String? afterKey,
    int limit = 50,
  }) async => List.unmodifiable(
    (await _action({
      'op': 'albumGroupsPage',
      'source': source,
      'afterKey': afterKey,
      'limit': limit,
    }) as List).map(
      (item) => LocalAlbumGroup.fromJson(item as Map<String, dynamic>),
    ),
  );

  /// Exact group members in asset-ID order, not disc/track playback order.
  Future<List<LocalMetadataEntry>> albumGroupTracks(
    String source,
    String key, {
    String? afterId,
    int limit = 50,
  }) async => List.unmodifiable(
    (await _action({
      'op': 'albumGroupTracks',
      'source': source,
      'key': key,
      'afterId': afterId,
      'limit': limit,
    }) as List).map(
      (item) => LocalMetadataEntry.fromJson(item as Map<String, dynamic>),
    ),
  );

  /// Per-asset candidates, not grouped albums or permanent album identities.
  Future<List<LocalAlbumCandidateEntry>> albumCandidatesPage(
    String source, {
    String? afterId,
    int limit = 50,
  }) async => List.unmodifiable(
    (await _action({
      'op': 'albumCandidatesPage',
      'source': source,
      'afterId': afterId,
      'limit': limit,
    }) as List).map(
      (item) => LocalAlbumCandidateEntry.fromJson(item as Map<String, dynamic>),
    ),
  );

  Future<List<LocalArtist>> artistsPage(
    String source, {
    String? afterName,
    int limit = 50,
  }) async => List.unmodifiable(
    (await _action({
      'op': 'artistsPage',
      'source': source,
      'afterName': afterName,
      'limit': limit,
    }) as List).map(
      (item) => LocalArtist.fromJson(item as Map<String, dynamic>),
    ),
  );

  Future<List<LocalMetadataEntry>> artistTracks(
    String source,
    String artist, {
    String? afterId,
    int limit = 50,
  }) async => List.unmodifiable(
    (await _action({
      'op': 'artistTracks',
      'source': source,
      'artist': artist,
      'afterId': afterId,
      'limit': limit,
    }) as List).map(
      (item) => LocalMetadataEntry.fromJson(item as Map<String, dynamic>),
    ),
  );

  /// Stored metadata is readable without an active root binding; honor stale.
  Future<List<LocalMetadataEntry>> metadataPage(
    String source, {
    String? afterId,
    int limit = 100,
  }) async => List<LocalMetadataEntry>.unmodifiable(
    (await _action({
      'op': 'metadataPage',
      'source': source,
      'afterId': afterId,
      'limit': limit,
    }) as List).map(
      (item) => LocalMetadataEntry.fromJson(item as Map<String, dynamic>),
    ),
  );

  /// Rust owns cross-source ordering, search and the bounded asset-id cursor.
  /// Reading retained entries never grants access to offline sources.
  Future<List<LocalMetadataEntry>> allMetadataPage({
    String? query,
    String? afterId,
    int limit = 50,
  }) async => List<LocalMetadataEntry>.unmodifiable(
    (await _action({
      'op': 'allMetadataPage',
      'query': query,
      'afterId': afterId,
      'limit': limit,
    }) as List).map(
      (item) => LocalMetadataEntry.fromJson(item as Map<String, dynamic>),
    ),
  );

  /// Searches indexed title/artist/album fields and the original locator.
  /// Lyrics and transliteration are not included until their native index is
  /// available. Results use the same asset-id keyset as metadataPage.
  Future<List<LocalMetadataEntry>> searchMetadata(
    String source,
    String query, {
    String? afterId,
    int limit = 100,
  }) async => List<LocalMetadataEntry>.unmodifiable(
    (await _action({
      'op': 'search',
      'source': source,
      'query': query,
      'afterId': afterId,
      'limit': limit,
    }) as List).map(
      (item) => LocalMetadataEntry.fromJson(item as Map<String, dynamic>),
    ),
  );

  Future<List<LocalAsset>> page(
    String source, {
    String? afterId,
    int limit = 100,
  }) async => List<LocalAsset>.unmodifiable(
    (await _action(
      {'op': 'page', 'source': source, 'afterId': afterId, 'limit': limit},
    ) as List).map((item) => LocalAsset.fromJson(item as Map<String, dynamic>)),
  );

  Future<void> pause(String source, String generation) async {
    await _action({'op': 'pause', 'source': source, 'generation': generation});
  }

  Future<void> resume(String source, String generation) async {
    await _action({'op': 'resume', 'source': source, 'generation': generation});
  }

  Future<void> cancel(String source, String generation) async {
    await _action({'op': 'cancel', 'source': source, 'generation': generation});
  }

  Future<void> fail(String source, String generation) async {
    await _action({'op': 'fail', 'source': source, 'generation': generation});
  }

  /// Reject new work immediately, drain already accepted calls, then close the
  /// native connection. Always await before removing files or reopening.
  Future<void> close() => _closing ??= (() async {
    // Consent may outlive a page. Drain accepted deletions and their native
    // completion before closing, while rejecting unrelated new operations.
    await Future.wait([
      for (final operation in _assetMutations)
        operation.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    ]);
    await _enqueue(() async {
      await _bridge.callEntry('', '__localLibrary', [
        {
          'version': 1,
          'command': {'op': 'close', 'handle': _handle},
        },
      ]);
    });
  })();
}

/// Immutable native snapshot unaffected by later playlist edits.
class LocalPlaylistPlayback {
  LocalPlaylistPlayback.fromJson(Map<String, dynamic> json)
    : tracks = List.unmodifiable(
        (json['tracks'] as List).map(
          (item) => LocalMetadataEntry.fromJson(item as Map<String, dynamic>),
        ),
      ),
      skipped = json['skipped'] as int;
  final List<LocalMetadataEntry> tracks;
  final int skipped;
}

class LocalCollectionSummary {
  LocalCollectionSummary.fromJson(Map<String, dynamic> json)
    : key = json['key'] as String,
      sourceId = json['sourceId'] as String,
      sourceLabel = json['sourceLabel'] as String,
      availability = json['availability'] as String? ?? 'available',
      title = json['title'] as String,
      trackCount = (json['trackCount'] as num).toInt(),
      firstAssetId = json['firstAssetId'] as String,
      relativeDirectory = json['relativeDirectory'] as String,
      album = json['album'] == null
          ? null
          : LocalAlbumGroup.fromJson(json['album'] as Map<String, dynamic>);
  final String key,
      sourceId,
      sourceLabel,
      availability,
      title,
      firstAssetId,
      relativeDirectory;
  final int trackCount;
  final LocalAlbumGroup? album;
}

class LocalArtist {
  LocalArtist.fromJson(Map<String, dynamic> json)
    : name = json['name'] as String,
      trackCount = (json['trackCount'] as num).toInt();
  final String name;
  final int trackCount;
}

/// Current native projection supports tagged and asset fallback candidates.
class LocalAlbumCandidateEntry {
  LocalAlbumCandidateEntry.fromJson(Map<String, dynamic> json)
    : entry = LocalMetadataEntry.fromJson(
        json['entry'] as Map<String, dynamic>,
      ),
      candidate = LocalAlbumCandidate.fromJson(
        json['candidate'] as Map<String, dynamic>,
      );
  final LocalMetadataEntry entry;
  final LocalAlbumCandidate candidate;
}

class LocalAlbumCandidate {
  LocalAlbumCandidate.fromJson(Map<String, dynamic> json)
    : kind = json['kind'] as String,
      sourceId = json['sourceId'] as String,
      assetId = json['assetId'] as String?,
      directoryId = json['directoryId'] as String?,
      album = json['album'] as String?,
      albumArtists = List<String>.unmodifiable(
        (json['albumArtists'] as List? ?? const []).cast<String>(),
      ),
      edition = json['edition'] as String?,
      releaseDate = json['releaseDate'] as String?;
  final String kind;
  final String sourceId;
  final String? assetId;
  final String? directoryId;
  final String? album;
  final List<String> albumArtists;
  final String? edition;
  final String? releaseDate;
}

class LocalAlbumGroup {
  LocalAlbumGroup.fromJson(Map<String, dynamic> json)
    : key = json['key'] as String,
      candidate = LocalAlbumCandidate.fromJson(
        json['candidate'] as Map<String, dynamic>,
      ),
      displayAlbum = json['displayAlbum'] as String?,
      displayAlbumArtists = List<String>.unmodifiable(
        (json['displayAlbumArtists'] as List? ?? const []).cast<String>(),
      ),
      trackCount = (json['trackCount'] as num).toInt();
  final String? displayAlbum;
  final List<String> displayAlbumArtists;
  final String key;
  final LocalAlbumCandidate candidate;
  final int trackCount;
}

class LocalFolder {
  LocalFolder.fromJson(Map<String, dynamic> json)
    : directoryId = json['directoryId'] as String,
      relativeDirectory = json['relativeDirectory'] as String,
      trackCount = (json['trackCount'] as num).toInt();
  final String directoryId;
  final String relativeDirectory;
  final int trackCount;
}
