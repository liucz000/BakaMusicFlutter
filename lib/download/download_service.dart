// M6 download service: persistent queue, bounded concurrency, resumable .part
// files, response/signature validation, atomic finalization and metadata.

import 'package:baka_music/l10n/strings.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/model/models.dart';
import '../plugins/plugin_display_name.dart';
import '../data/model/music_video.dart';
import 'video_download.dart';
import 'audio_download.dart';
import '../core/app_log.dart';
import '../rust/bridge.dart';
import '../rust/download_quality.dart';
import '../services/quality_resolver.dart';
import 'download_integrity.dart';
import 'download_cancellation.dart';
import 'download_http.dart';
import 'workspace_download_session.dart';

export 'download_cancellation.dart';
import 'download_directory.dart';
import 'download_postprocess.dart';
import 'embedded_lyric_options.dart';
import 'embedded_lyric_preferences.dart';
import 'download_state_ffi.dart';
import 'file_naming.dart';
import 'ios_background_download.dart';
import 'ios_download_storage.dart';
import 'native_download_coordinator.dart';
import '../plugins/plugin_contract.dart' show normalizeEntityId;

Object? _downloadMetadata(Object? value) => switch (value) {
  Map() => <String, dynamic>{
    for (final entry in value.entries)
      if (!const {
        'url',
        'headers',
        'cookie',
        'token',
        'ekey',
        'permit',
        'lease',
        'authorization',
        'signedurl',
      }.contains(entry.key.toString().toLowerCase()))
        entry.key.toString(): _downloadMetadata(entry.value),
  },
  List() => value.map(_downloadMetadata).toList(),
  _ => value,
};

class DownloadAdmissionException implements Exception {
  const DownloadAdmissionException(
    this.code,
    this.dependencyKey,
    this.revision, {
    this.scope = 'provider',
  });
  final String code;
  final String dependencyKey;
  final String revision;
  final String scope;
  @override
  String toString() => 'DownloadAdmissionException: $code';
}

enum DownloadTaskState { queued, downloading, completed, failed, cancelled }

enum DownloadNativePhase {
  queued,
  resolving,
  transferring,
  waitingForForeground,
  postprocessing,
  completed,
  failed,
  cancelled,
}

DownloadNativePhase nativePhaseForTaskState(DownloadTaskState state) =>
    switch (state) {
      DownloadTaskState.queued => DownloadNativePhase.queued,
      DownloadTaskState.downloading => DownloadNativePhase.transferring,
      DownloadTaskState.completed => DownloadNativePhase.completed,
      DownloadTaskState.failed => DownloadNativePhase.failed,
      DownloadTaskState.cancelled => DownloadNativePhase.cancelled,
    };

bool isTransientIosDownloadError(int? code) =>
    code == -1001 || // timed out
    code == -1003 || // cannot find host
    code == -1005 || // network connection lost
    code == -1009 || // not connected to internet
    code == -1020; // cellular access restricted

DownloadNativePhase nativePhaseFromJson(
  DownloadTaskState state,
  String? phaseName,
) {
  final parsed = DownloadNativePhase.values.firstWhere(
    (value) => value.name == phaseName,
    orElse: () => nativePhaseForTaskState(state),
  );
  return switch (state) {
    DownloadTaskState.queued =>
      parsed == DownloadNativePhase.queued
          ? parsed
          : DownloadNativePhase.queued,
    DownloadTaskState.downloading => switch (parsed) {
      DownloadNativePhase.resolving ||
      DownloadNativePhase.transferring ||
      DownloadNativePhase.waitingForForeground ||
      DownloadNativePhase.postprocessing => parsed,
      _ => DownloadNativePhase.transferring,
    },
    DownloadTaskState.completed => DownloadNativePhase.completed,
    DownloadTaskState.failed => DownloadNativePhase.failed,
    DownloadTaskState.cancelled => DownloadNativePhase.cancelled,
  };
}

/// The retry order is native; this adapter reuses the existing source bridge
/// and checks cancellation between provider requests. Only explicit V2 quality failures advance the candidate cursor.
Future<ResolvedMedia> resolveDownloadMedia({
  required Track track,
  required String preferred,
  required DownloadQualityPolicy policy,
  required Future<MediaSource> Function(Track, String) resolve,
  required void Function() checkCancelled,
}) async {
  Object? lastError;
  for (final quality in NativeDownloadQuality.order(
    preferred,
    policy,
    track: track.toPluginJson(),
  )) {
    checkCancelled();
    try {
      final source = await resolve(track, quality);
      checkCancelled();
      return ResolvedMedia(
        requestedTrack: track,
        resolvedTrack: track,
        source: source,
        quality: quality,
      );
    } catch (error) {
      checkCancelled();
      final code =
          error is RustBridgeException &&
              error.message.startsWith('plugin_failure:')
          ? error.message.substring('plugin_failure:'.length)
          : null;
      if (code != 'quality_unavailable') rethrow;
      lastError = error;
    }
  }
  throw StateError(
    tr("所选音质及允许尝试的音质均不可用：{0}（{1}） · {2}", [track.title, preferred, lastError]),
  );
}

@immutable
class DownloadTask {
  DownloadTask({
    required this.id,
    required this.track,
    required this.url,
    required this.quality,
    required this.filePath,
    required this.state,
    required this.receivedBytes,
    required this.totalBytes,
    this.error,
    this.warnings = const [],
    this.requestedQuality,
    this.isVideo = false,
    this.qualityLabel,
    this.generation = '1',
    this.revision = '1',
    this.operationSeq = '0',
    this.request = const {},
    this.transferComplete = false,
    DownloadNativePhase? nativePhase,
  }) : nativePhase =
           nativePhase ??
           switch (state) {
             DownloadTaskState.queued => DownloadNativePhase.queued,
             DownloadTaskState.downloading => DownloadNativePhase.transferring,
             DownloadTaskState.completed => DownloadNativePhase.completed,
             DownloadTaskState.failed => DownloadNativePhase.failed,
             DownloadTaskState.cancelled => DownloadNativePhase.cancelled,
           };

  final String id;
  final Track track;
  final String url;
  final String quality;

  /// The requested quality and missing-quality policy are captured durably at
  /// admission. Explicit retries refresh the policy. `quality` records the
  /// actual resolved quality.
  final String? requestedQuality;
  final bool isVideo;
  final String? qualityLabel;
  final String generation;
  final String revision;
  final String operationSeq;
  final Map<String, dynamic> request;
  final bool transferComplete;
  final DownloadNativePhase nativePhase;
  final String filePath;
  final DownloadTaskState state;
  final int receivedBytes;
  final int totalBytes;
  final String? error;
  final List<String> warnings;

  double get progress =>
      totalBytes <= 0 ? 0 : (receivedBytes / totalBytes).clamp(0.0, 1.0);

  /// Same resource identity as admission; audio quality is not part of the key.
  bool matchesResource(
    Track candidate, {
    String kind = 'audio',
    String? quality,
  }) =>
      track.providerId == candidate.providerId &&
      normalizeEntityId(track.id) == normalizeEntityId(candidate.id) &&
      (isVideo ? 'video' : 'audio') == kind &&
      (!isVideo || requestedQuality == quality);

  bool get canRetry =>
      filePath.isNotEmpty &&
      (state == DownloadTaskState.failed ||
          state == DownloadTaskState.cancelled);

  DownloadTask copyWith({
    DownloadTaskState? state,
    int? receivedBytes,
    int? totalBytes,
    String? url,
    String? quality,
    String? qualityLabel,
    String? filePath,
    String? error,
    bool clearError = false,
    List<String>? warnings,
    String? generation,
    String? revision,
    String? operationSeq,
    bool? transferComplete,
    DownloadNativePhase? nativePhase,
  }) => DownloadTask(
    id: id,
    track: track,
    url: url ?? this.url,
    quality: quality ?? this.quality,
    requestedQuality: requestedQuality,
    isVideo: isVideo,
    qualityLabel: qualityLabel ?? this.qualityLabel,
    generation: generation ?? this.generation,
    revision: revision ?? this.revision,
    operationSeq: operationSeq ?? this.operationSeq,
    request: request,
    transferComplete: transferComplete ?? this.transferComplete,
    nativePhase:
        nativePhase ??
        (state == null ? this.nativePhase : nativePhaseForTaskState(state)),
    filePath: filePath ?? this.filePath,
    state: state ?? this.state,
    receivedBytes: receivedBytes ?? this.receivedBytes,
    totalBytes: totalBytes ?? this.totalBytes,
    error: clearError ? null : error ?? this.error,
    warnings: warnings ?? this.warnings,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'track': track.toPluginJson(),
    'providerId': track.providerId,
    'quality': quality,
    if (isVideo) 'kind': 'video',
    if (qualityLabel != null) 'qualityLabel': qualityLabel,
    if (requestedQuality != null) 'requestedQuality': requestedQuality,
    'generation': generation,
    if (transferComplete) 'transferComplete': true,
    'nativePhase': nativePhase.name,
    'filePath': filePath,
    'state': state.name,
    'receivedBytes': receivedBytes,
    'totalBytes': totalBytes,
    if (error != null) 'error': error,
    if (warnings.isNotEmpty) 'warnings': warnings,
  };

  factory DownloadTask.fromJson(
    Map<String, dynamic> json, {
    bool legacy = false,
  }) {
    final rawTrack = Map<String, dynamic>.from(json['track'] as Map);
    final providerId = legacy
        ? rawTrack['providerId'] ?? json['providerId'] ?? json['platform']
        : rawTrack['providerId'];
    if (providerId is! String ||
        providerId.isEmpty ||
        (rawTrack['providerId'] != null &&
            rawTrack['providerId'] != providerId) ||
        (json['providerId'] != null && json['providerId'] != providerId) ||
        (legacy &&
            json['platform'] != null &&
            json['platform'] != providerId) ||
        (!legacy &&
            (json.containsKey('platform') ||
                rawTrack.containsKey('platform') ||
                rawTrack['kind'] != 'music'))) {
      throw const FormatException('invalid_download_entity');
    }
    final stateName = json['state']?.toString() ?? '';
    final state = DownloadTaskState.values.firstWhere(
      (value) => value.name == stateName,
      orElse: () => DownloadTaskState.failed,
    );
    final phase = nativePhaseFromJson(state, json['nativePhase']?.toString());
    final value = json['generation'];
    final parsedGeneration =
        legacy &&
            value is num &&
            value.isFinite &&
            value == value.truncateToDouble() &&
            value >= 0 &&
            value <= 9007199254740991
        ? value.toInt().toString()
        : value is String
        ? value
        : legacy && value == null
        ? '0'
        : throw const FormatException('invalid_generation');
    if (!RegExp(r'^(0|[1-9][0-9]*)$').hasMatch(parsedGeneration) ||
        BigInt.parse(parsedGeneration) > BigInt.parse('18446744073709551615'))
      throw const FormatException('invalid_generation');
    return DownloadTask(
      id: json['id'].toString(),
      track: Track.fromJson(rawTrack, providerId: providerId),
      url: json['url']?.toString() ?? '',
      quality: json['quality']?.toString() ?? '',
      requestedQuality: json['requestedQuality'] as String?,
      isVideo: json['kind'] == 'video',
      qualityLabel: json['qualityLabel'] as String?,
      generation: parsedGeneration,
      nativePhase: phase,
      transferComplete: json['transferComplete'] == true,
      filePath: json['filePath']?.toString() ?? '',
      state: state,
      receivedBytes: (json['receivedBytes'] as num?)?.toInt() ?? 0,
      totalBytes: (json['totalBytes'] as num?)?.toInt() ?? 0,
      error: json['error']?.toString(),
      warnings:
          (json['warnings'] as List?)
              ?.map((value) => value.toString())
              .toList(growable: false) ??
          const [],
    );
  }
}

@immutable
class DownloadSettings {
  const DownloadSettings({
    this.fileNameTemplate = defaultDownloadFileTemplate,
    this.postprocess = const DownloadPostprocessOptions(),
    this.qualityPolicy = DownloadQualityPolicy.skip,
    this.preferredQuality = QualityResolver.defaultPreferredQuality,
  });

  final String preferredQuality;
  final String fileNameTemplate;
  final DownloadPostprocessOptions postprocess;
  final DownloadQualityPolicy qualityPolicy;

  DownloadSettings copyWith({
    String? fileNameTemplate,
    DownloadPostprocessOptions? postprocess,
    DownloadQualityPolicy? qualityPolicy,
    String? preferredQuality,
  }) => DownloadSettings(
    preferredQuality: preferredQuality ?? this.preferredQuality,
    fileNameTemplate: fileNameTemplate ?? this.fileNameTemplate,
    postprocess: postprocess ?? this.postprocess,
    qualityPolicy: qualityPolicy ?? this.qualityPolicy,
  );
}

class DownloadService {
  DownloadService._(
    this._resolver,
    this._bridge,
    this.musicDir,
    IosDownloadStorage? iosStorage,
    bool startQueue,
    bool useIosBackgroundDownloads,
    IosBackgroundDownloadCoordinator? backgroundCoordinator,
  ) : _iosStorage = iosStorage,
      _startQueue = startQueue,
      _useIosBackgroundDownloads = useIosBackgroundDownloads,
      _backgroundCoordinator =
          backgroundCoordinator ?? IosBackgroundDownloadCoordinator();

  static const maxConcurrent = 2;
  static const _concurrentPrefsKey = 'download.concurrentLimit';

  /// Submit a lifecycle event to the Rust contract. URLSession integration
  /// will use the same method once background callbacks are wired.
  static Future<Map<String, dynamic>> transitionNativeState({
    required String phase,
    required String generation,
    required String event,
    String? eventGeneration,
    String? error,
  }) => NativeDownloadState.transition(
    phase: phase,
    generation: generation,
    event: event,
    eventGeneration: eventGeneration,
    error: error,
  );
  static const _tasksPrefsKey = 'download.tasks.v1';
  static const _templatePrefsKey = 'download.fileNameTemplate';
  static const _qualityPolicyPrefsKey = 'download.whenQualityMissing';
  static const _preferredQualityPrefsKey = 'download.preferredQuality';
  static const _metadataPrefsKey = 'download.writeMetadata';
  static const _coverPrefsKey = 'download.writeCover';
  static const _lyricsPrefsKey = 'download.writeLyrics';
  static const _lyricFilePrefsKey = 'download.writeLyricFile';
  static const _conversionPrefsKey = 'download.conversion';
  static const _mp3BitratePrefsKey = 'download.mp3Bitrate';
  static const _embeddedLyricsPrefsKey = EmbeddedLyricPreferences.key;

  final QualityResolver _resolver;
  final RustBridge _bridge;
  final IosDownloadStorage? _iosStorage;
  final IosBackgroundDownloadCoordinator _backgroundCoordinator;
  final bool _startQueue;
  final bool _useIosBackgroundDownloads;
  Directory musicDir;
  final ValueNotifier<String> directoryNotifier = ValueNotifier('');
  final ValueNotifier<String?> storageErrorNotifier = ValueNotifier(null);
  static const _directoryPrefsKey = 'download.directory';
  final Map<String, DownloadTask> _tasks = {};
  final Map<String, int> _iosAutomaticRetries = {};
  final List<String> _taskOrder = [];
  late final NativeDownloadCoordinator _ledger;
  final Map<String, Map<String, dynamic>> _nativeJobs = {};
  final Map<String, Track> _liveTracks = {};
  bool _pumping = false;
  bool _pumpPending = false;
  Future<void> _concurrencyWrites = Future<void>.value();
  final ValueNotifier<int> concurrencyNotifier = ValueNotifier(maxConcurrent);
  int get concurrentLimit => concurrencyNotifier.value;
  bool _hadDownloadLedger = false;
  bool _identityMigrationInProgress = false;
  late final Future<void> Function(Map<String, String>)
  _identityMigrationCallback;
  bool _closed = false;
  Future<void>? _dispatching;
  Timer? _retryWakeup;
  final Set<String> _running = {};
  final Map<String, DownloadCancellationToken> _cancellations = {};

  final ValueNotifier<List<DownloadTask>> tasksNotifier = ValueNotifier(
    const [],
  );
  final ValueNotifier<DownloadSettings> settingsNotifier = ValueNotifier(
    const DownloadSettings(),
  );
  StreamSubscription<IosBackgroundDownloadEvent>? _backgroundEventsSubscription;
  Future<void> _backgroundEventChain = Future<void>.value();
  Future<void> _dependencyRechecks = Future<void>.value();

  static DownloadService? _instance;
  static Future<DownloadService>? _opening;
  WorkspaceDownloadSession? _workspace;
  final _nativeTaskLeases = <DownloadCancellationToken, String>{};
  bool _workspaceManaged = false;
  bool _workspaceSuspended = false;
  void Function()? _releaseWorkspace;
  Future<void>? _suspending;
  bool _workspaceStopFailed = false;
  final _runs = <String, Future<void>>{};
  final _removing = <String>{};

  Future<void> activateWorkspace(WorkspaceDownloadSession session) async {
    if (_workspaceStopFailed) await suspendWorkspace();
    await _suspending;
    if ((_workspace != null && _workspace != session) ||
        (!_workspaceManaged &&
            (_running.isNotEmpty ||
                Platform.isIOS ||
                _backgroundEventsSubscription != null))) {
      await suspendWorkspace();
    }
    await session.check();
    _releaseWorkspace?.call();
    _workspace = session;
    _workspaceManaged = true;
    _workspaceSuspended = false;
    _suspending = null;
    _releaseWorkspace = session.registerAbort(() {
      unawaited(
        suspendWorkspace().catchError((Object _) {
          storageErrorNotifier.value = tr('下载停止失败，请重试');
        }),
      );
    });
    await _resumeNative();
    _pump();
  }

  /// Stop admission synchronously, then drain owned work and persist its
  /// checkpoints. This owner may be activated only with a fresh native permit.
  Future<void> suspendWorkspace() {
    _workspaceSuspended = true;
    return _suspending ??= _suspendWorkspace().then<void>(
      (_) {
        _workspaceStopFailed = false;
      },
      onError: (Object error, StackTrace stack) {
        _workspaceStopFailed = true;
        _suspending = null;
        Error.throwWithStackTrace(error, stack);
      },
    );
  }

  Future<void> _suspendWorkspace() async {
    for (final token in _cancellations.values.toList()) {
      token.cancel();
    }
    _releaseWorkspace?.call();
    _releaseWorkspace = null;
    _workspace?.close();
    await _ledger.flush();
    await _reloadNative();
    for (final task in _tasks.values.toList()) {
      if (task.state != DownloadTaskState.downloading) continue;
      await _control('suspend', task.id);
    }
    _notify();
    final errors = <Object>[];
    if (Platform.isIOS) {
      try {
        // URLSession may outlive the Dart runner; cancellation acknowledgement
        // is required before claiming that this owner stopped native tasks.
        await IosBackgroundDownload.stopActive();
      } catch (error) {
        errors.add(error);
      }
    }
    await _backgroundEventsSubscription?.cancel();
    _backgroundEventsSubscription = null;
    await Future.wait(_runs.values.toList());
    await _backgroundEventChain;
    await _persist();
    if (errors.isNotEmpty) throw errors.first;
  }

  Future<void> _checkDownload(DownloadCancellationToken token) async {
    token.throwIfCancelled();
    if (_workspaceManaged) {
      if (_workspaceSuspended) throw StateError('workspace_download_suspended');
      if (!_workspace!.policy.operational) {
        throw StateError('workspace_download_suspended');
      }
      // The native root checks the original session/epoch and task chain.
      // Do not mint or check a general permit for a task followup.
      final lease = _nativeTaskLeases[token];
      if (lease == null ||
          await _bridge.callEntry('', '__workspaceDownloadTask', [
                {
                  'version': 1,
                  'command': {'op': 'check', 'lease': lease},
                },
              ]) !=
              true) {
        throw StateError('workspace_download_task_expired');
      }
    }
    token.throwIfCancelled();
  }

  Future<MediaSource> _resolveForDownload(
    Track track,
    String quality,
    DownloadCancellationToken token,
  ) async {
    await _checkDownload(token);
    final source = _workspaceManaged
        ? await _resolver.resolveDownloadOnce(
            track,
            quality,
            taskLease: _nativeTaskLeases[token]!,
          )
        : await _resolver.resolveOnce(track, quality);
    await _checkDownload(token);
    return source;
  }

  /// Transfers the restored instance to its lifecycle owner before activation.
  /// [onOwned] is called once per successful handoff, even when activation later
  /// fails; the caller must then suspend that owner during startup rollback.
  static Future<DownloadService> open(
    QualityResolver resolver,
    RustBridge bridge, {
    WorkspaceDownloadSession? workspace,
    void Function(DownloadService)? onOwned,
  }) async {
    var delivered = false;
    void own(DownloadService service) {
      _instance = service;
      if (!delivered) {
        delivered = true;
        onOwned?.call(service);
      }
    }

    // A restored owner is handed off before activation can fail. Concurrent
    // opens wait for the original session check instead of treating the retained
    // instance as a completed start.
    final pending = _opening;
    final service = pending != null
        ? await pending
        : _instance ??
              await (_opening ??= (() async => _open(
                resolver,
                bridge,
                iosStorage: Platform.isIOS
                    ? await IosDownloadStorage.load()
                    : null,
                workspace: workspace,
                onOwned: own,
              ))().whenComplete(() => _opening = null));
    own(service);
    if (workspace != null && service._workspace != workspace) {
      await service.activateWorkspace(workspace);
    }
    service._pump();
    return service;
  }

  static Future<DownloadService> _open(
    QualityResolver resolver,
    RustBridge bridge, {
    IosDownloadStorage? iosStorage,
    bool startQueue = true,
    bool? useIosBackgroundDownloads,
    IosBackgroundDownloadCoordinator? backgroundCoordinator,
    WorkspaceDownloadSession? workspace,
    void Function(DownloadService)? onOwned,
  }) async {
    await workspace?.check();
    final service = DownloadService._(
      resolver,
      bridge,
      iosStorage == null
          ? await _resolveMusicDir()
          : Directory(iosStorage.directory),
      iosStorage,
      startQueue,
      useIosBackgroundDownloads ?? Platform.isIOS,
      backgroundCoordinator,
    );
    // Bind before restoration can schedule a producer. Managed iOS downloads
    // remain in-app until the native background policy supports workspace epochs.
    service._workspaceManaged = workspace != null;
    service._workspaceSuspended = workspace != null;
    service.directoryNotifier.value = service.musicDir.path;
    final ledgerRoot =
        iosStorage?.coordinatorDirectory ??
        (await getApplicationSupportDirectory()).path;
    await Directory(ledgerRoot).create(recursive: true);
    final ledgerPath = p.join(ledgerRoot, 'download-v2.sqlite');
    service._hadDownloadLedger = await File(ledgerPath).exists();
    service._ledger = NativeDownloadCoordinator(ledgerPath);
    await service._ledger.send('open');
    await service._ledger.send('beginRestore');
    await service._restore();
    service._identityMigrationCallback = service._migrateProviderIdentities;
    bridge.migrateDownloadIdentities = service._identityMigrationCallback;
    bridge.catalogRevision.addListener(service._dependenciesChanged);
    onOwned?.call(service);
    service._notify();
    if (Platform.isIOS && workspace == null) {
      service._startIosBackgroundBridge();
    }
    if (workspace != null) {
      if (Platform.isIOS) await service.suspendWorkspace();
      await service.activateWorkspace(workspace);
    }
    return service;
  }

  @visibleForTesting
  static Future<DownloadService> openForTesting(
    QualityResolver resolver,
    RustBridge bridge, {
    required IosDownloadStorage iosStorage,
    IosBackgroundDownloadCoordinator? backgroundCoordinator,
    bool startQueue = false,
    bool? useIosBackgroundDownloads,
    WorkspaceDownloadSession? workspace,
  }) => _open(
    resolver,
    bridge,
    iosStorage: iosStorage,
    startQueue: startQueue,
    useIosBackgroundDownloads: useIosBackgroundDownloads,
    backgroundCoordinator: backgroundCoordinator,
    workspace: workspace,
  );

  @visibleForTesting
  Future<void> persistForTesting() {
    return _persist();
  }

  @visibleForTesting
  Future<DownloadTask?> reloadTaskForTesting(String taskId) async {
    await _reloadNative();
    return _tasks[taskId];
  }

  @visibleForTesting
  Future<void> closeForTesting() async {
    _closed = true;
    if (identical(
      _bridge.migrateDownloadIdentities,
      _identityMigrationCallback,
    )) {
      _bridge.migrateDownloadIdentities = null;
    }
    _workspaceSuspended = true;
    _retryWakeup?.cancel();
    _bridge.catalogRevision.removeListener(_dependenciesChanged);
    await _dispatching;
    await Future.wait(_runs.values.toList());
    _releaseWorkspace?.call();
    _workspace?.close();
    await _backgroundEventsSubscription?.cancel();
    await _backgroundEventChain;
    await _dependencyRechecks;
    await _concurrencyWrites;
    await _iosStorage?.flush();
    _retryWakeup?.cancel();
    await _ledger.flush();
    await _ledger.send('close');
    tasksNotifier.dispose();
    directoryNotifier.dispose();
    settingsNotifier.dispose();
    concurrencyNotifier.dispose();
    storageErrorNotifier.dispose();
  }

  String? get _directoryWarning =>
      _iosStorage?.directoryReset == true ? tr('旧下载目录已失效，新下载将使用应用默认目录') : null;

  void _startIosBackgroundBridge() {
    _backgroundEventsSubscription ??= IosBackgroundDownload.events.listen(
      _enqueueIosBackgroundEvent,
      onError: (_) {},
    );
    unawaited(_reconcileIosBackgroundTasks());
  }

  void _enqueueIosBackgroundEvent(IosBackgroundDownloadEvent event) {
    _backgroundEventChain = _backgroundEventChain
        .then((_) async {
          final accepted = await handleIosBackgroundEvent(event);
          final current = _tasks[event.taskId];
          final fenced =
              current != null &&
              event.generation != null &&
              current.generation != event.generation;
          if (event.eventId != null &&
              const {'completed', 'failed', 'cancelled'}.contains(event.kind) &&
              (accepted || fenced)) {
            // Retain unknown/staging failures for reconciliation. Acknowledge
            // only a durable result or a durable newer-generation fence.
            await _ledger.flush();
            await IosBackgroundDownload.acknowledge(event.eventId!);
          }
        })
        .then<void>((_) {}, onError: (_) {});
  }

  Future<void> _reconcileIosBackgroundTasks() async {
    // The durable restore barrier owns recovery. Never revive terminal jobs from a platform enumeration.
  }

  static Future<Directory> _resolveMusicDir() async {
    final prefs = await SharedPreferences.getInstance();
    return Directory(
      prefs.getString(_directoryPrefsKey) ??
          await DownloadDirectory.defaultPath(),
    );
  }

  Future<void> setDirectory(String path) async {
    if (_iosStorage != null) {
      final prepared = await _iosStorage.setDirectory(path);
      musicDir = Directory(prepared);
      directoryNotifier.value = prepared;
      storageErrorNotifier.value = _directoryWarning;
      return;
    }
    await DownloadDirectory.requestAccess();
    final prepared = await DownloadDirectory.prepare(path.trim());
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_directoryPrefsKey, prepared)) {
      throw FileSystemException(tr("下载路径保存失败"));
    }
    musicDir = Directory(prepared);
    directoryNotifier.value = prepared;
  }

  static DownloadService get instance {
    final service = _instance;
    if (service == null) throw StateError('DownloadService.open() not called');
    return service;
  }

  DownloadTask? _taskFor(
    Track track, {
    String kind = 'audio',
    String? quality,
  }) {
    for (final task in _tasks.values) {
      if (task.matchesResource(track, kind: kind, quality: quality)) {
        return task;
      }
    }
    return null;
  }

  String _basePathFor(Track track, {String quality = ''}) {
    final name = formatDownloadFileName(
      template: settingsNotifier.value.fileNameTemplate,
      track: track,
      quality: quality,
      providerName: pluginDisplayName(track.providerId),
    );
    return p.join(musicDir.path, name);
  }

  bool isDownloaded(Track track) {
    final task = _taskFor(track);
    return task?.state == DownloadTaskState.completed &&
        task!.filePath.isNotEmpty &&
        File(task.filePath).existsSync();
  }

  /// Enqueue only after native identity allocation and durable acceptance.
  Future<bool> enqueue(Track track, {String? quality}) =>
      _enqueueNative(track, quality: quality);

  Future<({int queued, int skipped, int failed})> enqueueBatch(
    Iterable<Track> tracks, {
    required String quality,
  }) async {
    var queued = 0, skipped = 0, failed = 0;
    for (final track in tracks) {
      try {
        if (track.providerId == '本地') {
          skipped++;
        } else if (await _enqueueNative(
          track,
          quality: quality,
          publish: false,
        )) {
          queued++;
        } else {
          skipped++;
        }
      } catch (_) {
        failed++;
      }
    }
    _notify();
    _pump();
    return (queued: queued, skipped: skipped, failed: failed);
  }

  // Native admission validates this safety policy as a second boundary. Keep
  // unknown business fields while excluding secrets and temporary transport.
  Map<String, dynamic> _safeTrack(Track track) =>
      _downloadMetadata(track.toPluginJson()) as Map<String, dynamic>;

  Map<String, dynamic> _jobInput(
    Track track, {
    required String quality,
    bool video = false,
    String? qualityLabel,
    String? filePath,
    bool legacyEmbeddedLyrics = false,
  }) {
    final options = settingsNotifier.value.postprocess;
    return {
      'entity': {
        'providerId': track.providerId,
        'kind': 'music',
        'id': normalizeEntityId(track.id),
      },
      'artifactKind': video ? 'video' : 'audio',
      'track': _safeTrack(track),
      'request': {
        'requestedQuality': quality,
        'qualityPolicy': settingsNotifier.value.qualityPolicy.name,
        'fileNameTemplate': settingsNotifier.value.fileNameTemplate,
        'filePath':
            filePath ??
            (video
                ? p.join(
                    musicDir.path,
                    '${formatDownloadFileName(template: '${settingsNotifier.value.fileNameTemplate} [MV {quality}]', track: track, quality: quality, providerName: pluginDisplayName(track.providerId))}.mp4',
                  )
                : _basePathFor(track)),
        if (qualityLabel != null) 'qualityLabel': qualityLabel,
        'writeMetadata': options.writeMetadata,
        'writeCover': options.writeCover,
        'writeLyrics': options.writeLyrics,
        'writeLyricFile': options.writeLyricFile,
        'embeddedLyrics': legacyEmbeddedLyrics
            ? null
            : options.embeddedLyrics?.toJson(),
        'conversion': options.conversion.name,
        'mp3Bitrate': options.mp3Bitrate.value,
      },
    };
  }

  Future<bool> _enqueueNative(
    Track track, {
    String? quality,
    bool video = false,
    String? qualityLabel,
    bool publish = true,
  }) async {
    if (_identityMigrationInProgress ||
        _workspaceSuspended ||
        (_workspaceManaged && !_workspace!.active)) {
      return false;
    }
    final requestedQuality = quality ?? settingsNotifier.value.preferredQuality;
    final previous = _taskFor(
      track,
      kind: video ? 'video' : 'audio',
      quality: requestedQuality,
    );
    if (previous != null) {
      if (previous.canRetry) {
        await _retry(previous.id, quality: requestedQuality);
        return true;
      }
      return false;
    }
    final result = await _ledger.send('enqueue', {
      'job': _jobInput(
        track,
        quality: requestedQuality,
        video: video,
        qualityLabel: qualityLabel,
      ),
    });
    final job = Map<String, dynamic>.from(result['job'] as Map);
    _liveTracks[job['taskId'] as String] = track;
    _acceptJob(job);
    if (publish) {
      _notify();
      _pump();
    }
    return true;
  }

  DownloadTask? videoTask(Track track, String quality) =>
      _taskFor(track, kind: 'video', quality: quality);
  Future<bool> enqueueVideo(Track track, VideoQuality quality) =>
      _enqueueNative(
        track,
        quality: quality.key,
        video: true,
        qualityLabel: quality.label,
      );

  Future<void> retry(String taskId) async {
    await _retry(taskId);
  }

  Future<bool> _retry(String taskId, {String? quality}) async {
    if (_removing.contains(taskId)) return false;
    if (_workspaceSuspended || (_workspaceManaged && !_workspace!.active)) {
      return false;
    }
    final task = _tasks[taskId];
    if (task == null || !task.canRetry) return false;
    _cancellations[taskId]?.cancel();
    await _runs[taskId];
    await _reloadNative();
    final current = _tasks[taskId];
    if (_removing.contains(taskId) ||
        current == null ||
        !current.canRetry ||
        current.generation != task.generation) {
      return false;
    }
    final result = await _ledger.send('retry', {
      'taskId': taskId,
      'expectedRevision': current.revision,
      if (!current.isVideo)
        'request': {
          'requestedQuality': ?quality,
          'qualityPolicy': settingsNotifier.value.qualityPolicy.name,
        },
    });
    _acceptJob(Map<String, dynamic>.from(result['job'] as Map));
    _notify();
    _pump();
    return true;
  }

  Future<void> cancel(String taskId, {bool deletePartial = false}) async {
    final task = _tasks[taskId];
    if (task == null) return;
    _cancellations[taskId]?.cancel();
    await _control('cancel', taskId);
    _notify();
    if (Platform.isIOS) {
      try {
        await IosBackgroundDownload.cancel(taskId, generation: task.generation);
      } on PlatformException {
        // The local ledger is already cancelled; a missing bridge must not
        // turn user cancellation into an error.
      } on MissingPluginException {
        // Keep the same local cancellation semantics during plugin startup.
      }
    }
    await _runs[taskId];
    if (!_runs.containsKey(taskId)) await _event(task, 'drained');
    if (deletePartial) await _control('discardPartials', taskId);
    if (deletePartial && task.filePath.isNotEmpty) {
      final partialPaths = <String>{
        // Rust validates audio artifact ownership, including ambiguous proofs.
        if (task.isVideo) createDownloadPartPath(task.filePath, task.id),
        if (Platform.isIOS)
          iosBackgroundDownloadStagingPath(
            basePath: task.filePath,
            taskId: task.id,
            generation: task.generation,
          ),
      };
      for (final path in partialPaths) {
        final part = File(path);
        if (await part.exists()) await part.delete();
      }
    }
  }

  /// Consume one iOS URLSession event. Rust remains authoritative for event
  /// ordering; this method only applies an accepted result to the Flutter
  /// ledger and performs file validation/post-processing for completed files.
  Future<bool> handleIosBackgroundEvent(
    IosBackgroundDownloadEvent event,
  ) async {
    if (_workspaceManaged) return false;
    final task = _tasks[event.taskId];
    if (task == null ||
        task.isVideo ||
        event.generation == null ||
        event.generation != task.generation)
      return false;
    final outcome = await _backgroundCoordinator.accept(
      phase: task.nativePhase.name,
      generation: task.generation,
      event: event,
    );
    if (outcome['accepted'] != true) return false;

    final phaseName = outcome['phase']?.toString();
    final phase = DownloadNativePhase.values.firstWhere(
      (value) => value.name == phaseName,
      orElse: () => task.nativePhase,
    );
    if (event.kind == 'progress') {
      await _update(
        task.copyWith(
          nativePhase: phase,
          receivedBytes: event.receivedBytes ?? task.receivedBytes,
          totalBytes: event.totalBytes ?? task.totalBytes,
        ),
      );
      return true;
    }
    if (event.kind == 'failed') {
      await _update(
        task.copyWith(
          state: DownloadTaskState.failed,
          nativePhase: DownloadNativePhase.failed,
          error: event.error ?? tr('后台下载失败'),
        ),
      );
      return true;
    }
    if (event.kind == 'cancelled') {
      await _update(
        task.copyWith(
          state: DownloadTaskState.cancelled,
          nativePhase: DownloadNativePhase.cancelled,
          error: event.error ?? tr('已取消'),
        ),
      );
      return true;
    }
    if (event.kind != 'completed' ||
        event.path == null ||
        event.path!.isEmpty) {
      return outcome['reason'] == 'no_state_change';
    }
    if (task.state == DownloadTaskState.completed) {
      await discardIosBackgroundDownloadStagingFile(
        path: event.path,
        rootPath: musicDir.path,
      );
      return true;
    }
    final cancellation = DownloadCancellationToken();
    _cancellations[task.id] = cancellation;
    final release = _workspace?.registerAbort(cancellation.cancel);
    try {
      await _checkDownload(cancellation);
      final finalPath = await finalizeIosBackgroundDownload(
        event: event,
        taskId: task.id,
        generation: task.generation,
        requestedPath: task.filePath,
      );
      final checkpoint = _tasks[task.id];
      if (checkpoint != null && checkpoint.generation == task.generation) {
        await _update(
          checkpoint.copyWith(
            filePath: finalPath,
            transferComplete: true,
            nativePhase: checkpoint.generation == task.generation
                ? DownloadNativePhase.postprocessing
                : DownloadNativePhase.queued,
          ),
        );
      }
      await _checkDownload(cancellation);
      final postprocess = await postprocessDownloadedTrack(
        filePath: finalPath,
        track: task.track,
        bridge: _bridge,
        options: _postprocessOptions(task),
        taskLease: _workspaceManaged ? _nativeTaskLeases[cancellation]! : null,
        checkAdmission: _workspaceManaged
            ? () => _checkDownload(cancellation)
            : null,
        cancellation: cancellation,
        onConverted: (path) =>
            _conversionCheckpoint(task.id, task.generation, path),
      );
      await _checkDownload(cancellation);
      final outputPath = postprocess.filePath ?? finalPath;
      final size = await File(outputPath).length();
      await _checkDownload(cancellation);
      final current = _tasks[event.taskId];
      if (current == null || current.generation != task.generation) {
        return false;
      }
      await _update(
        current.copyWith(
          state: DownloadTaskState.completed,
          nativePhase: DownloadNativePhase.completed,
          filePath: outputPath,
          receivedBytes: size,
          totalBytes: size,
          warnings: postprocess.warnings,
          clearError: true,
        ),
      );
      await _persist();
      if (storageErrorNotifier.value == null && outputPath != finalPath) {
        await _removeConvertedInput(finalPath, cancellation);
      }
      _iosAutomaticRetries.remove(event.taskId);
      return true;
    } catch (error) {
      final current = _tasks[event.taskId];
      if (current != null && current.generation == task.generation) {
        await _update(
          current.copyWith(
            state: DownloadTaskState.failed,
            nativePhase: DownloadNativePhase.failed,
            error: error.toString(),
          ),
        );
      }
      return false;
    } finally {
      release?.call();
      if (identical(_cancellations[task.id], cancellation)) {
        _cancellations.remove(task.id);
      }
    }
  }

  Future<void> remove(String taskId, {bool deleteFiles = false}) async {
    final task = _tasks[taskId];
    if (task == null) return;
    if (!_removing.add(taskId)) {
      throw StateError('download_removal_in_progress');
    }
    try {
      // Keep completed ownership durable if deletion fails, including legacy
      // records without a transferComplete checkpoint, so a later retry can
      // still delete the same published file.
      if (task.state == DownloadTaskState.completed) {
        await _runs[taskId];
        if (deleteFiles) await _control('discardPartials', taskId);
      } else {
        await cancel(taskId, deletePartial: deleteFiles);
      }
      // Cancellation waits for the writer. Its final checkpoint may have
      // corrected an extension, allocated a unique name or converted the file.
      await _reloadNative();
      final removing = _tasks[taskId];
      if (removing == null) return;
      if (deleteFiles &&
          removing.filePath.isNotEmpty &&
          (removing.transferComplete ||
              task.state == DownloadTaskState.completed)) {
        await DownloadDirectory.requestAccess();
        await _deleteDownloadFile(removing.filePath);
        if (!removing.isVideo) {
          await _deleteDownloadFile(
            '${p.withoutExtension(removing.filePath)}.lrc',
          );
        }
      }
      await _ledger.send('remove', {
        'taskId': taskId,
        'expectedRevision': removing.revision,
      });
      _tasks.remove(taskId);
      _nativeJobs.remove(taskId);
      _taskOrder.remove(taskId);
      _notify();
    } finally {
      _removing.remove(taskId);
    }
  }

  Future<void> _deleteDownloadFile(String path) async {
    if (!p.isAbsolute(path)) {
      throw FileSystemException('download_path_unavailable', path);
    }
    try {
      // exists() also returns false for inaccessible files and directories.
      // Only a genuine missing path counts as an already completed deletion.
      await File(path).delete();
    } on FileSystemException catch (error) {
      final code = error.osError?.errorCode;
      if (code != 2 && !(Platform.isWindows && code == 3)) rethrow;
      if (await FileSystemEntity.type(path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        rethrow;
      }
    }
  }

  Future<void> clearFinished() async {
    await _clearRecords({
      DownloadTaskState.completed,
      DownloadTaskState.cancelled,
    });
  }

  /// Remove failed records without cancelling a task retried by another caller.
  /// Files and partial artifacts remain owned by the native lifecycle.
  Future<int> clearFailed() => _clearRecords({DownloadTaskState.failed});

  Future<int> _clearRecords(Set<DownloadTaskState> states) async {
    final candidates = [
      for (final id in _taskOrder)
        if (_tasks[id] case final task? when states.contains(task.state)) task,
    ];
    var removed = 0;
    for (final task in candidates) {
      await _runs[task.id];
      await _reloadNative();
      final current = _tasks[task.id];
      if (_removing.contains(task.id) ||
          current == null ||
          current.state != task.state ||
          current.generation != task.generation) {
        continue;
      }
      try {
        await _ledger.send('remove', {
          'taskId': current.id,
          'expectedRevision': current.revision,
        });
      } on DownloadCoordinatorException catch (error) {
        // A retry/dependency recheck can win after the list command returns.
        // Its native revision fence preserves the new owner without cancelling.
        if (error.code != 'revision_conflict') rethrow;
        await _reloadNative();
        _notify();
        continue;
      }
      _tasks.remove(current.id);
      _nativeJobs.remove(current.id);
      _taskOrder.remove(current.id);
      removed++;
      _notify();
    }
    return removed;
  }

  Future<int> retryFailed() async {
    final candidates = _tasks.values
        .where(
          (task) => task.state == DownloadTaskState.failed && task.canRetry,
        )
        .toList();
    var retried = 0;
    for (final task in candidates) {
      final current = _tasks[task.id];
      if (current == null ||
          current.state != DownloadTaskState.failed ||
          current.generation != task.generation) {
        continue;
      }
      if (await _retry(task.id)) retried++;
    }
    return retried;
  }

  Future<void> setConcurrentLimit(int limit) async {
    if (limit < 1 || limit > 5) {
      throw ArgumentError.value(limit, 'limit', 'must be between 1 and 5');
    }
    if (_closed) throw StateError('download_service_closed');
    final saving = _concurrencyWrites.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      try {
        if (!await prefs.setInt(_concurrentPrefsKey, limit)) {
          throw StateError('download_preferences_not_saved');
        }
        try {
          await _ledger.send('configure', {'concurrency': limit});
        } catch (_) {
          await prefs.setInt(_concurrentPrefsKey, concurrentLimit);
          rethrow;
        }
      } catch (_) {
        // Discard SharedPreferences' optimistic value before another save or
        // reopen can observe a rejected write.
        try {
          await prefs.reload();
        } catch (_) {}
        rethrow;
      }
      concurrencyNotifier.value = limit;
      _pump();
    });
    _concurrencyWrites = saving.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    await saving;
  }

  Future<void> setFileNameTemplate(String template) async {
    final validation = validateDownloadFileTemplate(template);
    if (!validation.valid) throw ArgumentError(validation.error);
    settingsNotifier.value = settingsNotifier.value.copyWith(
      fileNameTemplate: template.trim(),
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_templatePrefsKey, template.trim());
  }

  Future<void> setPreferredQuality(String quality) async {
    if (!QualityResolver.qualityChoices.containsKey(quality)) {
      throw ArgumentError.value(quality, 'quality');
    }
    final prefs = await SharedPreferences.getInstance();
    try {
      if (!await prefs.setString(_preferredQualityPrefsKey, quality)) {
        throw StateError(tr('下载音质保存失败'));
      }
    } catch (_) {
      // SharedPreferences updates its cache before the backing store commits.
      // Keep both the published setting and a later reopen on the saved value.
      try {
        await prefs.reload();
      } catch (_) {}
      rethrow;
    }
    settingsNotifier.value = settingsNotifier.value.copyWith(
      preferredQuality: quality,
    );
  }

  Future<void> setQualityPolicy(DownloadQualityPolicy policy) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_qualityPolicyPrefsKey, policy.name)) {
      throw StateError(tr("音质处理方式保存失败"));
    }
    settingsNotifier.value = settingsNotifier.value.copyWith(
      qualityPolicy: policy,
    );
  }

  Future<void> _conversionCheckpoint(
    String taskId,
    String generation,
    String path,
  ) async {
    final current = _tasks[taskId];
    if (current != null && current.generation == generation) {
      await _update(current.copyWith(filePath: path, transferComplete: true));
    }
  }

  Future<void> _removeConvertedInput(
    String path,
    DownloadCancellationToken cancellation,
  ) async {
    // The completed queue entry has already been saved with the output path.
    // If admission/persistence fails, retain the original for recovery.
    try {
      await _checkDownload(cancellation);
      if (await File(path).exists()) await File(path).delete();
    } catch (_) {}
  }

  Future<void> setPostprocessOptions(DownloadPostprocessOptions options) =>
      EmbeddedLyricPreferences.save(() => _persistPostprocessOptions(options));

  Future<void> _persistPostprocessOptions(
    DownloadPostprocessOptions options,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final values = <String, Object>{
      _metadataPrefsKey: options.writeMetadata,
      _coverPrefsKey: options.writeCover,
      _lyricsPrefsKey: options.writeLyrics,
      _lyricFilePrefsKey: options.writeLyricFile,
      _conversionPrefsKey: options.conversion.name,
      _mp3BitratePrefsKey: options.mp3Bitrate.value,
      _embeddedLyricsPrefsKey: jsonEncode(options.embeddedLyrics?.toJson()),
    };
    final previous = {for (final key in values.keys) key: prefs.get(key)};
    Future<bool> write(String key, Object? value) => switch (value) {
      null => prefs.remove(key),
      bool() => prefs.setBool(key, value),
      String() => prefs.setString(key, value),
      int() => prefs.setInt(key, value),
      double() => prefs.setDouble(key, value),
      List<String>() => prefs.setStringList(key, value),
      _ => throw StateError('invalid_download_preference'),
    };
    try {
      final results = await Future.wait([
        for (final entry in values.entries) write(entry.key, entry.value),
      ]);
      if (results.any((saved) => !saved)) {
        throw StateError('download_preferences_not_saved');
      }
    } catch (_) {
      // Keep a partially rejected group on its previous values. In particular,
      // SharedPreferences' optimistic cache must not expose a failed save.
      for (final entry in previous.entries) {
        try {
          await write(entry.key, entry.value);
        } catch (_) {}
      }
      try {
        await prefs.reload();
      } catch (_) {}
      rethrow;
    }
    settingsNotifier.value = settingsNotifier.value.copyWith(
      postprocess: options,
    );
  }

  void _notify() {
    if (_closed) return;
    tasksNotifier.value = [
      for (final id in _taskOrder)
        if (_tasks[id] != null) _tasks[id]!,
    ];
  }

  void _acceptJob(Map<String, dynamic> job, {List<String>? newTaskIds}) {
    final id = job['taskId'] as String;
    _nativeJobs[id] = job;
    final previous = _tasks[id];
    final liveTrack = _liveTracks[id];
    if (previous != null &&
        previous.revision == job['revision'] &&
        (liveTrack == null || identical(previous.track, liveTrack))) {
      return;
    }
    final req = Map<String, dynamic>.from(job['request'] as Map);
    final phase = job['phase'] as String;
    final state = switch (phase) {
      'completed' => DownloadTaskState.completed,
      'cancelled' => DownloadTaskState.cancelled,
      'failed' || 'blocked' => DownloadTaskState.failed,
      'admitting' ||
      'resolving' ||
      'transferring' ||
      'postprocessing' => DownloadTaskState.downloading,
      _ => DownloadTaskState.queued,
    };
    final nativePhase = switch (phase) {
      'completed' => DownloadNativePhase.completed,
      'cancelled' => DownloadNativePhase.cancelled,
      'failed' || 'blocked' => DownloadNativePhase.failed,
      'transferring' => DownloadNativePhase.transferring,
      'postprocessing' => DownloadNativePhase.postprocessing,
      'admitting' || 'resolving' => DownloadNativePhase.resolving,
      _ => DownloadNativePhase.queued,
    };
    final track =
        liveTrack ??
        Track.fromJson(
          Map<String, dynamic>.from(job['track'] as Map),
          providerId: (job['entity'] as Map)['providerId'] as String,
        );
    _tasks[id] = DownloadTask(
      id: id,
      track: track,
      url: previous?.url ?? '',
      quality:
          job['actualQuality'] as String? ??
          req['requestedQuality'] as String? ??
          '',
      requestedQuality: req['requestedQuality'] as String?,
      qualityLabel: req['qualityLabel'] as String?,
      isVideo: job['artifactKind'] == 'video',
      generation: job['generation'] as String,
      revision: job['revision'] as String,
      operationSeq: job['operationSeq'] as String,
      request: req,
      filePath: job['filePath'] as String? ?? req['filePath'] as String? ?? '',
      state: state,
      nativePhase: nativePhase,
      receivedBytes: (job['receivedBytes'] as num?)?.toInt() ?? 0,
      totalBytes: (job['totalBytes'] as num?)?.toInt() ?? 0,
      transferComplete: job['transferComplete'] == true,
      error: job['error'] is Map
          ? (job['error'] as Map)['code']?.toString()
          : null,
      warnings:
          (job['warnings'] as List?)?.whereType<String>().toList() ?? const [],
    );
    if (previous?.nativePhase != nativePhase || previous?.state != state) {
      AppLog.instance.record(
        '下载状态：${state.name}',
        level: state == DownloadTaskState.failed ? 'ERROR' : 'INFO',
        category: 'download',
        tag: 'Download',
        detail: jsonEncode({
          'taskId': id,
          'generation': job['generation'],
          'operationSeq': job['operationSeq'],
          'phase': phase,
          'providerId': (job['entity'] as Map)['providerId'],
          'errorCode': job['error'] is Map
              ? (job['error'] as Map)['code']
              : null,
          'entityIdBytes': utf8
              .encode(jsonEncode((job['entity'] as Map)['id']))
              .length,
        }),
      );
    }
    if (previous == null) {
      if (newTaskIds == null) {
        _taskOrder.insert(0, id);
      } else {
        newTaskIds.add(id);
      }
    }
  }

  Future<void> _reloadNative() async {
    final result = await _ledger.send('list');
    final ids = <String>{};
    final newTaskIds = <String>[];
    for (final value in result['jobs'] as List) {
      final job = Map<String, dynamic>.from(value as Map);
      ids.add(job['taskId'] as String);
      _acceptJob(job, newTaskIds: newTaskIds);
    }
    // Match repeated front insertion without shifting the whole order for each
    // restored job. Existing entries retain their positions on every reload.
    _taskOrder.insertAll(0, newTaskIds.reversed);
    _tasks.removeWhere((id, _) => !ids.contains(id));
    _nativeJobs.removeWhere((id, _) => !ids.contains(id));
    _taskOrder.removeWhere((id) => !ids.contains(id));
  }

  Future<void> _event(
    DownloadTask task,
    String phase, {
    Map<String, Object?>? patch,
    Map<String, Object?>? error,
    Map<String, Object?>? dependency,
  }) async {
    final result = await _ledger.send('event', {
      'taskId': task.id,
      'generation': task.generation,
      'operationSeq': task.operationSeq,
      'eventId':
          '${task.id}:${task.generation}:${task.operationSeq}:${DateTime.now().microsecondsSinceEpoch}:${_eventSequence++}',
      'phase': phase,
      'receivedBytes': task.receivedBytes,
      'totalBytes': task.totalBytes,
      if (patch != null) 'patch': patch,
      if (error != null) 'error': error,
      if (dependency != null) 'dependency': dependency,
    });
    if (result['job'] is Map)
      _acceptJob(Map<String, dynamic>.from(result['job'] as Map));
  }

  int _eventSequence = 0;

  // Progress can commit between reading a revision and sending a user command.
  // Re-read on CAS conflicts; never discard Rust's revision guard.
  Future<void> _control(String op, String taskId) async {
    while (true) {
      await _reloadNative();
      final current = _tasks[taskId];
      if (current == null) return;
      try {
        final result = await _ledger.send(op, {
          'taskId': taskId,
          'expectedRevision': current.revision,
        });
        _acceptJob(Map<String, dynamic>.from(result['job'] as Map));
        return;
      } on DownloadCoordinatorException catch (error) {
        if (error.code != 'revision_conflict') rethrow;
      }
    }
  }

  /// Refuse active writers before changing any durable owner. A stopped or
  /// completed artifact keeps its task ID and original on-disk file association.
  Future<void> _migrateProviderIdentities(Map<String, String> aliases) async {
    if (_closed || _identityMigrationInProgress) {
      throw StateError(tr('下载记录正在更新，请稍后重试'));
    }
    _identityMigrationInProgress = true;
    _retryWakeup?.cancel();
    try {
      // A claim already in transport must settle before inspecting writers.
      await _dispatching;
      await _dependencyRechecks;
      await _backgroundEventChain;
      if (_running.any(
        (id) => aliases.containsKey(_tasks[id]?.track.providerId),
      )) {
        throw StateError(tr('请先暂停或取消此来源的下载，等待任务停止后重试'));
      }
      final legacyRecords = <Map<String, Object?>>[];
      List<dynamic> legacy = _iosStorage?.restoredTasks ?? const [];
      if (_iosStorage == null) {
        final raw = (await SharedPreferences.getInstance()).getString(
          _tasksPrefsKey,
        );
        if (raw != null) {
          try {
            final decoded = jsonDecode(raw);
            if (decoded is List) legacy = decoded;
          } on FormatException {
            /* keep damaged recovery input untouched */
          }
        }
      }
      for (var index = 0; index < legacy.length; index++) {
        try {
          final old = DownloadTask.fromJson(
            Map<String, dynamic>.from(legacy[index] as Map),
            legacy: true,
          );
          final next = aliases[old.track.providerId];
          if (next == null) continue;
          final track = Track.fromJson({
            ...old.track.toPluginJson(),
            'providerId': next,
          }, providerId: next);
          legacyRecords.add({
            'legacyId': '$index:${old.id}',
            'oldProviderId': old.track.providerId,
            'job': _jobInput(
              track,
              quality: old.requestedQuality ?? old.quality,
              video: old.isVideo,
              qualityLabel: old.qualityLabel,
              filePath: old.filePath,
              legacyEmbeddedLyrics: true,
            ),
            'phase': old.state.name,
            'filePath': old.filePath,
          });
        } on FormatException {
          /* preserve malformed legacy records */
        } on TypeError {
          /* preserve malformed legacy records */
        } on ArgumentError {
          /* preserve invalid typed IDs */
        }
      }
      final result = await _ledger.send('migrateProviderIdentities', {
        'aliases': aliases,
        if (legacyRecords.isNotEmpty) 'legacyRecords': legacyRecords,
      });
      for (final entry in result['jobs'] as List) {
        final job = Map<String, dynamic>.from(entry as Map);
        _liveTracks.remove(job['taskId']);
        _acceptJob(job);
      }
      _notify();
    } on DownloadCoordinatorException catch (error) {
      if (error.code == 'identity_migration_workers_active') {
        throw StateError(tr('请先暂停或取消此来源的下载，等待任务停止后重试'));
      }
      rethrow;
    } finally {
      _identityMigrationInProgress = false;
      _pump();
    }
  }

  void _pump() {
    if (_pumping) {
      _pumpPending = true;
      return;
    }
    if (_closed ||
        _identityMigrationInProgress ||
        _workspaceStopFailed ||
        !_startQueue ||
        _workspaceSuspended ||
        (_workspaceManaged && !_workspace!.active))
      return;
    _pumping = true;
    _dispatching = _dispatchNative()
        .catchError((Object error) {
          if (!_closed) storageErrorNotifier.value = tr('下载记录保存失败，请检查可用空间后重试');
          _workspaceStopFailed = true;
        })
        .whenComplete(() {
          _pumping = false;
          if (_pumpPending) {
            _pumpPending = false;
            _pump();
          }
        });
    unawaited(_dispatching!);
  }

  Future<void> _dispatchNative() async {
    while (!_closed &&
        !_identityMigrationInProgress &&
        !_workspaceSuspended &&
        _running.length < concurrentLimit) {
      final claim = await _ledger.send('next');
      if (claim['job'] is! Map) {
        _scheduleWake();
        break;
      }
      final job = Map<String, dynamic>.from(claim['job'] as Map);
      _acceptJob(job);
      final task = _tasks[job['taskId']]!;
      final key = task.id;
      if (_running.contains(key)) throw StateError('download_duplicate_writer');
      _running.add(key);
      final token = DownloadCancellationToken();
      _cancellations[key] = token;
      final release = _workspace?.registerAbort(token.cancel);
      late Future<void> settled;
      settled = (() async {
        try {
          await _runOwnedTask(task, token, () async {
            await _event(task, 'resolving');
            _notify();
            if (task.isVideo) {
              await _runVideoTask(key, token);
            } else if (_useIosBackgroundDownloads && !_workspaceManaged) {
              await _runIosBackgroundTask(key, token);
            } else {
              await _runTask(key, token);
            }
          });
        } catch (error) {
          final current = _tasks[key];
          if (current != null &&
              current.generation == task.generation &&
              current.state != DownloadTaskState.cancelled) {
            final admission = error is DownloadAdmissionException
                ? error
                : null;
            final code =
                admission?.code ??
                (error is RustBridgeException
                    ? switch (error.message) {
                        'plugin_failure:temporary_unavailable' =>
                          'temporary_unavailable',
                        'plugin_failure:rate_limited' => 'rate_limited',
                        'plugin_failure:authentication_required' =>
                          'authentication_required',
                        'plugin_failure:permission_denied' =>
                          'permission_denied',
                        _ => 'download_failed',
                      }
                    : 'download_failed');
            final dependency = admission == null
                ? (_nativeJobs[key]?['sourceDependency'] as Map?)
                : {
                    'key': admission.dependencyKey,
                    'revision': admission.revision,
                  };
            final blocked =
                admission != null ||
                dependency != null &&
                    const {
                      'authentication_required',
                      'permission_denied',
                    }.contains(code);
            final temporary = const {
              'temporary_unavailable',
              'rate_limited',
            }.contains(code);
            await _event(
              task,
              blocked
                  ? 'blocked'
                  : temporary
                  ? 'waiting_retry'
                  : 'failed',
              error: {
                'code': code,
                'scope': blocked ? admission?.scope ?? 'provider' : 'job',
                'stage': admission == null ? 'execution' : 'admission',
                'retryDisposition': blocked
                    ? 'dependency_change'
                    : temporary
                    ? 'backoff'
                    : 'manual',
              },
              dependency: blocked
                  ? Map<String, Object?>.from(dependency!)
                  : null,
            );
          }
        } finally {
          await _event(task, 'drained');
          release?.call();
          _running.remove(key);
          _cancellations.remove(key);
          _runs.remove(key);
          await _reloadNative();
          _notify();
          _scheduleWake();
          scheduleMicrotask(_pump);
        }
      })();
      _runs[key] = settled;
      unawaited(
        settled.catchError((Object error) {
          if (!_closed) storageErrorNotifier.value = tr('下载记录保存失败，请检查可用空间后重试');
        }),
      );
    }
  }

  void _scheduleWake() {
    _retryWakeup?.cancel();
    if (_closed) return;
    int? earliest;
    for (final job in _nativeJobs.values) {
      if (job['phase'] != 'waiting_retry' || job['nextEligibleAt'] is! num)
        continue;
      final due = (job['nextEligibleAt'] as num).toInt();
      if (earliest == null || due < earliest) earliest = due;
    }
    if (earliest != null) {
      final delay = (earliest - DateTime.now().millisecondsSinceEpoch).clamp(
        1,
        2147483647,
      );
      _retryWakeup = Timer(Duration(milliseconds: delay), _pump);
    }
  }

  Future<void> _update(DownloadTask task) async {
    final phase = task.nativePhase == DownloadNativePhase.waitingForForeground
        ? 'transferring'
        : task.nativePhase.name;
    await _event(
      task,
      phase,
      patch: {
        'filePath': task.filePath,
        'actualQuality': task.quality,
        'transferComplete': task.transferComplete,
        'warnings': task.warnings,
      },
    );
    final current = _tasks[task.id];
    if (current != null && current.generation == task.generation)
      _tasks[task.id] = current.copyWith(url: task.url);
    _notify();
  }

  /// A running generation owns one native root until its entire runner settles.
  /// All existing resolution/transfer/postprocess checkpoints check this root.
  Future<void> _runOwnedTask(
    DownloadTask task,
    DownloadCancellationToken cancellation,
    Future<void> Function() run,
  ) async {
    String? lease;
    Future<void>? releasing;
    void Function()? unregisterAbort;
    Future<void> release() => releasing ??= (() async {
      await _bridge.callEntry('', '__workspaceDownloadTask', [
        {
          'version': 1,
          'command': {'op': 'release', 'lease': lease},
        },
      ]);
    })();
    try {
      if (_workspaceManaged) {
        final workspace = _workspace!;
        await workspace.check();
        cancellation.throwIfCancelled();
        final owned = await _bridge.callEntry('', '__workspaceDownloadTask', [
          {
            'version': 1,
            'command': {
              'op': 'start',
              'taskId': task.id,
              'generation': task.generation,
              'permit': workspace.permit.toNativeToken(),
            },
          },
        ]) as Map;
        lease = owned['lease'] as String;
        _nativeTaskLeases[cancellation] = lease;
        unregisterAbort = cancellation.registerAbort(() {
          // Revoke native I/O now, rather than waiting for its runner to finish.
          // The same Future is awaited in finally; observe errors immediately.
          unawaited(
            release().then<void>(
              (_) {},
              onError: (Object error, StackTrace stack) {},
            ),
          );
        });
        await _checkDownload(cancellation);
      }
      if (lease != null) {
        final admission = await _bridge.callEntry('', '__downloadAdmission', [
          {
            'taskLease': lease,
            'providerId': task.track.providerId,
            'kind': task.isVideo ? 'video' : 'audio',
          },
        ]) as Map;
        if (admission['ok'] != true)
          throw DownloadAdmissionException(
            (admission['error'] as Map)['code'] as String,
            admission['dependencyKey'] as String,
            admission['dependencyRevision'] as String,
            scope: (admission['error'] as Map)['scope'] as String,
          );
        await _event(
          task,
          'admitting',
          patch: {
            'sourceDependency': {
              'key': admission['dependencyKey'],
              'revision': admission['dependencyRevision'],
              'providerId': admission['providerId'],
              'resolverId': admission['resolverId'],
            },
          },
        );
      }
      await run();
    } finally {
      unregisterAbort?.call();
      _nativeTaskLeases.remove(cancellation);
      if (lease != null) await release();
    }
  }

  Future<void> _runTask(
    String taskId,
    DownloadCancellationToken cancellation, {
    ResolvedMedia? resolvedMedia,
  }) async {
    var task = _tasks[taskId]!;
    if (task.filePath.isEmpty) {
      throw const IosDownloadStorageException('download_path_unavailable');
    }
    await DownloadDirectory.requestAccess();
    await DownloadDirectory.prepare(p.dirname(task.filePath));
    cancellation.throwIfCancelled();
    final hasTransferred =
        task.transferComplete && await File(task.filePath).exists();
    await _checkDownload(cancellation);
    if (!hasTransferred && task.transferComplete) {
      task = task.copyWith(transferComplete: false);
    }
    final resolved =
        resolvedMedia ??
        (hasTransferred
            ? ResolvedMedia(
                requestedTrack: task.track,
                resolvedTrack: task.track,
                source: MediaSource(url: task.url),
                quality: task.quality,
              )
            : await resolveDownloadMedia(
                track: task.track,
                preferred:
                    task.requestedQuality ??
                    settingsNotifier.value.preferredQuality,
                policy: DownloadQualityPolicy.values.firstWhere(
                  (v) => v.name == task.request['qualityPolicy'],
                  orElse: () => DownloadQualityPolicy.skip,
                ),
                resolve: (track, quality) =>
                    _resolveForDownload(track, quality, cancellation),
                checkCancelled: cancellation.throwIfCancelled,
              ));
    cancellation.throwIfCancelled();
    // Never append bytes from a different quality after changing policy/retry.
    final qualityChanged = task.quality != resolved.quality;
    if (qualityChanged) {
      final part = File(createDownloadPartPath(task.filePath, task.id));
      if (await part.exists()) await part.delete();
      cancellation.throwIfCancelled();
    }
    // A restored task keeps its original target path so the stable task id
    // can find the existing .part even if the template changed meanwhile.
    final basePath =
        !qualityChanged && task.url.isNotEmpty && task.filePath.isNotEmpty
        ? task.filePath
        : p.join(
            p.dirname(task.filePath),
            formatDownloadFileName(
              template:
                  task.request['fileNameTemplate'] as String? ??
                  settingsNotifier.value.fileNameTemplate,
              track: task.track,
              quality: resolved.quality,
              providerName: pluginDisplayName(task.track.providerId),
            ),
          );
    task = task.copyWith(
      url: resolved.source.url,
      quality: resolved.quality,
      filePath: task.transferComplete ? task.filePath : basePath,
      nativePhase: DownloadNativePhase.transferring,
    );
    await _update(task);

    var lastProgressAt = DateTime.fromMillisecondsSinceEpoch(0);
    var lastReceived = -1, lastTotal = -1;
    final result = task.transferComplete && await File(task.filePath).exists()
        ? task.filePath
        : await downloadToFile(
            url: resolved.source.url,
            basePath: basePath,
            taskId: task.id,
            nativeBridge: _workspaceManaged ? _bridge : null,
            nativeTaskLease: _nativeTaskLeases[cancellation],
            headers: resolved.source.headers,
            cancellation: cancellation,
            checkAdmission: _workspaceManaged
                ? () => _checkDownload(cancellation)
                : null,
            onFinalized: (path) async {
              final current = _tasks[taskId];
              if (current != null && current.generation == task.generation) {
                // The bytes belong to this owner even if its epoch was suspended
                // during the final rename. Keep the checkpoint, not a completed task.
                await _update(
                  current.copyWith(filePath: path, transferComplete: true),
                );
              }
            },
            onProgress: (received, total) async {
              if (received == lastReceived && total == lastTotal) return;
              final now = DateTime.now();
              if (total > 0 &&
                  received != total &&
                  now.difference(lastProgressAt) <
                      const Duration(milliseconds: 180)) {
                return;
              }
              // Header-only progress must not suppress the first body chunk;
              // stalled responses still need an observable received checkpoint.
              if (received > 0) lastProgressAt = now;
              final current = _tasks[taskId];
              if (current != null &&
                  current.state == DownloadTaskState.downloading &&
                  current.generation == task.generation) {
                await _update(
                  current.copyWith(receivedBytes: received, totalBytes: total),
                );
              }
            },
          );
    cancellation.throwIfCancelled();

    final processing = _tasks[taskId];
    if (processing != null) {
      await _update(
        processing.copyWith(nativePhase: DownloadNativePhase.postprocessing),
      );
    }
    final postprocess = await postprocessDownloadedTrack(
      filePath: result,
      track: resolved.resolvedTrack,
      bridge: _bridge,
      options: _postprocessOptions(task),
      taskLease: _workspaceManaged ? _nativeTaskLeases[cancellation]! : null,
      requestHeaders: resolved.source.headers,
      checkAdmission: _workspaceManaged
          ? () => _checkDownload(cancellation)
          : null,
      cancellation: cancellation,
      onConverted: (path) =>
          _conversionCheckpoint(taskId, task.generation, path),
    );
    cancellation.throwIfCancelled();
    final outputPath = postprocess.filePath ?? result;
    final size = await File(outputPath).length();
    await _checkDownload(cancellation);
    final current = _tasks[taskId];
    if (current != null && current.generation == task.generation) {
      await _update(
        current.copyWith(
          state: DownloadTaskState.completed,
          nativePhase: DownloadNativePhase.completed,
          filePath: outputPath,
          receivedBytes: size,
          totalBytes: size,
          warnings: postprocess.warnings,
          clearError: true,
        ),
      );
      await _persist();
      if (storageErrorNotifier.value == null && outputPath != result) {
        await _removeConvertedInput(result, cancellation);
      }
    }
  }

  Future<void> _runVideoTask(
    String id,
    DownloadCancellationToken cancellation,
  ) async {
    var task = _tasks[id]!;
    if (task.filePath.isEmpty) {
      throw const IosDownloadStorageException('download_path_unavailable');
    }
    await DownloadDirectory.requestAccess();
    await DownloadDirectory.prepare(p.dirname(task.filePath));
    cancellation.throwIfCancelled();
    await _checkDownload(cancellation);
    if (task.transferComplete && await File(task.filePath).exists()) {
      await _finishVideoTask(task, task.filePath, cancellation);
      return;
    }
    final source = await _bridge.getMvDownloadSource(
      task.track,
      taskLease: _workspaceManaged ? _nativeTaskLeases[cancellation]! : null,
      quality: task.requestedQuality ?? task.quality,
    );
    cancellation.throwIfCancelled();
    await _checkDownload(cancellation);
    // Never silently download a fallback under the user's selected quality name.
    if (source.quality != (task.requestedQuality ?? task.quality)) {
      throw StateError(tr('所选 MV 画质暂不可下载，请选择其他档位'));
    }
    task = task.copyWith(
      url: source.url,
      quality: source.quality,
      qualityLabel: source.qualityLabel,
      nativePhase: DownloadNativePhase.transferring,
      receivedBytes: 0,
      totalBytes: 0,
    );
    await _update(task);
    final path = await downloadVideoFile(
      bridge: _bridge,
      taskLease: _nativeTaskLeases[cancellation],
      source: source,
      destination: task.filePath,
      isCancelled: () => cancellation.isCancelled,
      onFinalized: (path) async {
        final current = _tasks[id];
        if (current != null && current.generation == task.generation) {
          await _update(
            current.copyWith(filePath: path, transferComplete: true),
          );
        }
      },
      onProgress: (received, total) async {
        final current = _tasks[id];
        if (current != null &&
            current.generation == task.generation &&
            current.state == DownloadTaskState.downloading) {
          await _update(
            current.copyWith(receivedBytes: received, totalBytes: total),
          );
        }
      },
    );
    await _finishVideoTask(_tasks[id] ?? task, path, cancellation);
  }

  Future<void> _finishVideoTask(
    DownloadTask task,
    String path,
    DownloadCancellationToken cancellation,
  ) async {
    cancellation.throwIfCancelled();
    await _checkDownload(cancellation);
    await _update(
      task.copyWith(nativePhase: DownloadNativePhase.postprocessing),
    );
    final size = await File(path).length();
    if (cancellation.isCancelled) {
      cancellation.throwIfCancelled();
    }
    final current = _tasks[task.id];
    if (current != null && current.generation == task.generation) {
      await _update(
        current.copyWith(
          state: DownloadTaskState.completed,
          filePath: path,
          receivedBytes: size,
          totalBytes: size,
          clearError: true,
        ),
      );
    }
  }

  Future<void> _runIosBackgroundTask(
    String taskId,
    DownloadCancellationToken cancellation,
  ) async {
    var task = _tasks[taskId]!;
    if (task.filePath.isEmpty) {
      throw const IosDownloadStorageException('download_path_unavailable');
    }
    await DownloadDirectory.requestAccess();
    await DownloadDirectory.prepare(p.dirname(task.filePath));
    cancellation.throwIfCancelled();
    final resolved = await resolveDownloadMedia(
      track: task.track,
      preferred:
          task.requestedQuality ?? settingsNotifier.value.preferredQuality,
      policy: DownloadQualityPolicy.values.firstWhere(
        (v) => v.name == task.request['qualityPolicy'],
        orElse: () => DownloadQualityPolicy.skip,
      ),
      resolve: (track, quality) =>
          _resolveForDownload(track, quality, cancellation),
      checkCancelled: cancellation.throwIfCancelled,
    );
    cancellation.throwIfCancelled();
    final basePath = p.join(
      p.dirname(task.filePath),
      formatDownloadFileName(
        template:
            task.request['fileNameTemplate'] as String? ??
            settingsNotifier.value.fileNameTemplate,
        track: task.track,
        quality: resolved.quality,
        providerName: pluginDisplayName(task.track.providerId),
      ),
    );
    task = task.copyWith(
      url: resolved.source.url,
      quality: resolved.quality,
      filePath: basePath,
      nativePhase: DownloadNativePhase.transferring,
    );
    await _update(task);
    final stagingPath = iosBackgroundDownloadStagingPath(
      basePath: basePath,
      taskId: task.id,
      generation: task.generation,
    );
    try {
      await IosBackgroundDownload.start(
        taskId: task.id,
        generation: task.generation,
        url: resolved.source.url,
        destination: stagingPath,
        headers: resolved.source.headers,
        checkCancelled: cancellation.throwIfCancelled,
      );
    } on IosBackgroundDownloadForegroundRequired {
      cancellation.throwIfCancelled();
      // Classification is not a download failure. Preserve source/quality and
      // generation; this path still depends on the app's execution lifetime.
      await _runTask(taskId, cancellation, resolvedMedia: resolved);
    } on PlatformException catch (error) {
      // A missing or temporarily unavailable native bridge should not strand
      // a resolved task. Reuse the normal resumable downloader in the
      // foreground while preserving the current generation.
      cancellation.throwIfCancelled();
      final current = _tasks[taskId];
      if (current != null && current.generation == task.generation) {
        await _update(
          current.copyWith(
            nativePhase: DownloadNativePhase.waitingForForeground,
            error: error.message ?? error.code,
          ),
        );
      }
      await _runTask(taskId, cancellation, resolvedMedia: resolved);
    } on MissingPluginException {
      cancellation.throwIfCancelled();
      final current = _tasks[taskId];
      if (current != null && current.generation == task.generation) {
        await _update(
          current.copyWith(
            nativePhase: DownloadNativePhase.waitingForForeground,
          ),
        );
      }
      await _runTask(taskId, cancellation, resolvedMedia: resolved);
    }
  }

  Future<void> _restore() async {
    final prefs = await SharedPreferences.getInstance();
    final savedLimit = prefs.get(_concurrentPrefsKey);
    concurrencyNotifier.value =
        savedLimit is int && savedLimit >= 1 && savedLimit <= 5
        ? savedLimit
        : maxConcurrent;
    await _ledger.send('configure', {'concurrency': concurrentLimit});
    EmbeddedLyricOptions? embeddedLyrics;
    if (prefs.containsKey(_embeddedLyricsPrefsKey)) {
      try {
        final saved = prefs.get(_embeddedLyricsPrefsKey);
        embeddedLyrics = EmbeddedLyricOptions.fromJson(
          saved is String ? jsonDecode(saved) : null,
        );
      } on FormatException {
        // A corrupt current preference never resets existing output behavior.
      }
    } else {
      // The ledger is created even when users keep every download default.
      // Check its pre-open existence as well as older preference storage.
      final existing =
          _hadDownloadLedger ||
          (_iosStorage?.restoredTasks.isNotEmpty ?? false) ||
          prefs.getKeys().any((key) => key.startsWith('download.'));
      embeddedLyrics = existing ? null : const EmbeddedLyricOptions();
      // JSON null is a durable legacy sentinel, distinct from no migration.
      try {
        if (!await prefs.setString(
          _embeddedLyricsPrefsKey,
          jsonEncode(embeddedLyrics?.toJson()),
        )) {
          throw StateError('download_preferences_not_saved');
        }
      } catch (_) {
        try {
          await prefs.reload();
        } catch (_) {}
        rethrow;
      }
    }
    final template = prefs.getString(_templatePrefsKey);
    final preferredQuality = prefs.get(_preferredQualityPrefsKey);
    settingsNotifier.value = DownloadSettings(
      preferredQuality:
          preferredQuality is String &&
              QualityResolver.qualityChoices.containsKey(preferredQuality)
          ? preferredQuality
          : QualityResolver.defaultPreferredQuality,
      qualityPolicy: DownloadQualityPolicy.values.firstWhere(
        (value) => value.name == prefs.getString(_qualityPolicyPrefsKey),
        orElse: () => DownloadQualityPolicy.skip,
      ),
      fileNameTemplate:
          template != null && validateDownloadFileTemplate(template).valid
          ? template
          : defaultDownloadFileTemplate,
      postprocess: DownloadPostprocessOptions(
        embeddedLyrics: embeddedLyrics,
        writeMetadata: prefs.getBool(_metadataPrefsKey) ?? true,
        writeCover: prefs.getBool(_coverPrefsKey) ?? true,
        writeLyrics: prefs.getBool(_lyricsPrefsKey) ?? true,
        writeLyricFile: prefs.getBool(_lyricFilePrefsKey) ?? false,
        conversion: DownloadConversion.values.firstWhere(
          (v) => v.name == prefs.getString(_conversionPrefsKey),
          orElse: () => DownloadConversion.original,
        ),
        mp3Bitrate: DownloadMp3Bitrate.restore(prefs.get(_mp3BitratePrefsKey)),
      ),
    );

    await _reloadNative();
    if (_tasks.isEmpty) {
      List<dynamic> entries = _iosStorage?.restoredTasks ?? const [];
      if (_iosStorage == null) {
        final raw = prefs.getString(_tasksPrefsKey);
        if (raw != null) {
          try {
            final parsed = jsonDecode(raw);
            if (parsed is List) entries = parsed;
          } on FormatException {
            storageErrorNotifier.value = tr('下载记录读取失败，原始数据已保留');
          }
        }
      }
      final records = <Map<String, Object?>>[];
      for (var index = 0; index < entries.length; index++) {
        try {
          final raw = Map<String, dynamic>.from(entries[index] as Map);
          final task = DownloadTask.fromJson(raw, legacy: true);
          records.add({
            'legacyId': '$index:${task.id}',
            'job': _jobInput(
              task.track,
              quality: task.requestedQuality ?? task.quality,
              video: task.isVideo,
              qualityLabel: task.qualityLabel,
              filePath: task.filePath,
              legacyEmbeddedLyrics: true,
            ),
            'phase': task.state.name,
            'filePath': task.filePath,
          });
        } catch (_) {
          records.add({'legacyId': 'invalid:$index', 'job': const {}});
        }
      }
      if (records.isNotEmpty)
        await _ledger.send('import', {
          'migrationRunId': 'download.tasks.v1',
          'records': records,
        });
    }
    if (Platform.isIOS) await IosBackgroundDownload.stopActive();
    await _ledger.send('restore', {'ready': true});
    await _reloadNative();
    if (!_workspaceManaged) await _resumeNative();
  }

  void _dependenciesChanged() {
    if (_closed || !_nativeJobs.values.any((job) => job['phase'] == 'blocked'))
      return;
    _dependencyRechecks = _dependencyRechecks
        .then((_) => _recheckDependencies())
        .catchError((Object error) {
          if (!_closed) storageErrorNotifier.value = tr('来源暂不可用，请检查插件后重试');
        });
  }

  Future<void> _recheckDependencies() async {
    if (_closed || _workspaceSuspended) return;
    await _reloadNative();
    final checked = <String, Map>{};
    for (final task in _tasks.values.toList()) {
      final job = _nativeJobs[task.id];
      if (job?['phase'] != 'blocked') continue;
      final kind = task.isVideo ? 'video' : 'audio';
      final key = '${task.track.providerId}:$kind';
      final snapshot = checked[key] ??= await _bridge.callEntry(
        '',
        '__downloadDependencies',
        [
          {'providerId': task.track.providerId, 'kind': kind},
        ],
      ) as Map;
      if (snapshot['dependencyRevision'] ==
          (job!['dependency'] as Map?)?['revision'])
        continue;
      final result = await _ledger.send('recheck', {
        'taskId': task.id,
        'expectedRevision': task.revision,
        'dependencyRevision': snapshot['dependencyRevision'],
      });
      _acceptJob(Map<String, dynamic>.from(result['job'] as Map));
    }
    _notify();
    _pump();
  }

  Future<void> _resumeNative() async {
    await _reloadNative();
    for (final task in _tasks.values.toList()) {
      if (_nativeJobs[task.id]?['phase'] != 'suspended') continue;
      final result = await _ledger.send('resume', {
        'taskId': task.id,
        'expectedRevision': task.revision,
      });
      _acceptJob(Map<String, dynamic>.from(result['job'] as Map));
    }
  }

  DownloadPostprocessOptions _postprocessOptions(DownloadTask task) {
    final req = task.request;
    return DownloadPostprocessOptions(
      embeddedLyrics: EmbeddedLyricOptions.fromJson(req['embeddedLyrics']),
      writeMetadata: req['writeMetadata'] != false,
      writeCover: req['writeCover'] != false,
      writeLyrics: req['writeLyrics'] != false,
      writeLyricFile: req['writeLyricFile'] == true,
      conversion: DownloadConversion.values.firstWhere(
        (v) => v.name == req['conversion'],
        orElse: () => DownloadConversion.original,
      ),
      mp3Bitrate: DownloadMp3Bitrate.restore(req['mp3Bitrate']),
    );
  }

  Future<void> _persist() async {
    await _ledger.flush();
    await _reloadNative();
  }
}

/// Downloads to a stable hidden .part file, validates response lengths and the
/// media signature, then renames within the same directory atomically.
Future<String> downloadToFile({
  required String url,
  required String basePath,
  String? taskId,
  Map<String, String> headers = const {},
  FutureOr<void> Function(int received, int total)? onProgress,
  DownloadCancellationToken? cancellation,
  HttpClient? clientOverride,
  RustBridge? nativeBridge,
  String? nativeTaskLease,
  Future<void> Function()? checkAdmission,
  FutureOr<void> Function(String)? onFinalized,
}) async {
  await checkAdmission?.call();
  cancellation?.throwIfCancelled();
  if (nativeBridge != null || nativeTaskLease != null) {
    if (nativeBridge == null ||
        nativeTaskLease == null ||
        cancellation == null ||
        clientOverride != null) {
      throw StateError('workspace_download_invalid_native_transfer');
    }
    return downloadAudioFile(
      bridge: nativeBridge,
      taskLease: nativeTaskLease,
      url: url,
      destination: basePath,
      headers: headers,
      cancellation: cancellation,
      onProgress: onProgress ?? (_, _) {},
      onFinalized: onFinalized ?? (_) {},
    );
  }
  final partPath = createDownloadPartPath(basePath, taskId ?? url);
  final partFile = File(partPath);
  await partFile.parent.create(recursive: true);
  final existingSize = await partFile.exists() ? await partFile.length() : 0;

  final ownsClient = clientOverride == null;
  final client = clientOverride ?? HttpClient();
  client.connectionTimeout = const Duration(seconds: 20);
  final releaseAbort = cancellation?.registerAbort(
    () => client.close(force: true),
  );
  try {
    final response = await sendDownloadRequest(
      client: client,
      uri: Uri.parse(url),
      headers: {
        HttpHeaders.acceptHeader: '*/*',
        HttpHeaders.acceptEncodingHeader: 'identity',
        if (existingSize > 0) HttpHeaders.rangeHeader: 'bytes=$existingSize-',
        ...headers,
      },
      checkAdmission: checkAdmission,
      cancellation: cancellation,
    );

    final headerMap = <String, String>{};
    response.headers.forEach(
      (name, values) => headerMap[name.toLowerCase()] = values.join(', '),
    );
    final plan = createDownloadResponsePlan(
      status: response.statusCode,
      headers: headerMap,
      existingSize: existingSize,
    );
    await onProgress?.call(plan.startSize, plan.totalSize ?? 0);

    final sink = partFile.openWrite(
      mode: plan.append ? FileMode.append : FileMode.write,
    );
    var received = 0;
    try {
      await for (final chunk in response) {
        await checkAdmission?.call();
        cancellation?.throwIfCancelled();
        sink.add(chunk);
        received += chunk.length;
        await onProgress?.call(plan.startSize + received, plan.totalSize ?? 0);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    cancellation?.throwIfCancelled();

    final actualSize = await partFile.length();
    validateCompletedDownload(
      plan: plan,
      receivedBytes: received,
      fileSize: actualSize,
    );
    final signatureLength = actualSize.clamp(0, 128 * 1024);
    final signature = await partFile
        .openRead(0, signatureLength)
        .fold<BytesBuilder>(BytesBuilder(copy: false), (builder, chunk) {
          builder.add(chunk);
          return builder;
        })
        .then((builder) => builder.takeBytes());
    final resolved = resolveDownloadedFilePath(basePath, signature);
    final finalPath = await _ensureUniqueFilePath(resolved.filePath);
    await checkAdmission?.call();
    cancellation?.throwIfCancelled();
    await partFile.rename(finalPath);
    await onFinalized?.call(finalPath);
    await checkAdmission?.call();
    cancellation?.throwIfCancelled();
    return finalPath;
  } catch (error) {
    if (error is DownloadIntegrityError && await partFile.exists()) {
      await partFile.delete();
    }
    rethrow;
  } finally {
    releaseAbort?.call();
    if (ownsClient) client.close(force: true);
  }
}

Future<String> _ensureUniqueFilePath(String filePath) async {
  if (!await File(filePath).exists()) return filePath;
  final dir = p.dirname(filePath);
  final base = p.basenameWithoutExtension(filePath);
  final ext = p.extension(filePath);
  for (var index = 1; index < 10000; index++) {
    final candidate = p.join(dir, '$base ($index)$ext');
    if (!await File(candidate).exists()) return candidate;
  }
  throw DownloadIntegrityError('Unable to allocate a unique download path');
}
