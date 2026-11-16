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
import 'package:shared_preferences/shared_preferences.dart';

import '../data/model/models.dart';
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
import 'download_state_ffi.dart';
import 'file_naming.dart';
import 'ios_background_download.dart';
import 'ios_download_storage.dart';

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
/// (including LX routing), and checks cancellation between plugin requests.
Future<ResolvedMedia> resolveDownloadMedia({
  required Track track,
  required String preferred,
  required DownloadQualityPolicy policy,
  required Future<MediaSource> Function(Track, String) resolve,
  required void Function() checkCancelled,
}) async {
  Object? lastError;
  for (final quality in NativeDownloadQuality.order(preferred, policy)) {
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
    this.generation = 0,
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

  /// Requested quality survives retries/restarts; missing-quality policy is
  /// read when the task starts. `quality` records the actual resolved quality.
  final String? requestedQuality;
  final bool isVideo;
  final String? qualityLabel;
  final int generation;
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
    int? generation,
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
    'track': <String, dynamic>{
      ...track.raw,
      'id': track.id,
      'title': track.title,
      'artists': [
        for (final artist in track.artists) {'name': artist},
      ],
      if (track.album != null) 'album': {'name': track.album},
      if (track.durationMs != null) 'duration': track.durationMs,
      if (track.artwork != null) 'artwork': track.artwork,
    },
    'platform': track.platform,
    'url': url,
    'quality': quality,
    if (isVideo) 'kind': 'video',
    if (qualityLabel != null) 'qualityLabel': qualityLabel,
    if (requestedQuality != null) 'requestedQuality': requestedQuality,
    if (generation > 0) 'generation': generation,
    if (transferComplete) 'transferComplete': true,
    'nativePhase': nativePhase.name,
    'filePath': filePath,
    'state': state.name,
    'receivedBytes': receivedBytes,
    'totalBytes': totalBytes,
    if (error != null) 'error': error,
    if (warnings.isNotEmpty) 'warnings': warnings,
  };

  factory DownloadTask.fromJson(Map<String, dynamic> json) {
    final rawTrack = Map<String, dynamic>.from(json['track'] as Map);
    final stateName = json['state']?.toString() ?? '';
    final state = DownloadTaskState.values.firstWhere(
      (value) => value.name == stateName,
      orElse: () => DownloadTaskState.failed,
    );
    final phase = nativePhaseFromJson(state, json['nativePhase']?.toString());
    final parsedGeneration = (json['generation'] as num?)?.toInt() ?? 0;
    return DownloadTask(
      id: json['id'].toString(),
      track: Track.fromJson(
        rawTrack,
        platform: json['platform']?.toString() ?? 'local',
      ),
      url: json['url']?.toString() ?? '',
      quality: json['quality']?.toString() ?? '',
      requestedQuality: json['requestedQuality'] as String?,
      isVideo: json['kind'] == 'video',
      qualityLabel: json['qualityLabel'] as String?,
      generation: parsedGeneration.clamp(0, 1 << 53).toInt(),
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
  });

  final String fileNameTemplate;
  final DownloadPostprocessOptions postprocess;
  final DownloadQualityPolicy qualityPolicy;

  DownloadSettings copyWith({
    String? fileNameTemplate,
    DownloadPostprocessOptions? postprocess,
    DownloadQualityPolicy? qualityPolicy,
  }) => DownloadSettings(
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

  /// Submit a lifecycle event to the Rust contract. URLSession integration
  /// will use the same method once background callbacks are wired.
  static Future<Map<String, dynamic>> transitionNativeState({
    required String phase,
    required int generation,
    required String event,
    int? eventGeneration,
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
  static const _metadataPrefsKey = 'download.writeMetadata';
  static const _coverPrefsKey = 'download.writeCover';
  static const _lyricsPrefsKey = 'download.writeLyrics';
  static const _lyricFilePrefsKey = 'download.writeLyricFile';
  static const _conversionPrefsKey = 'download.conversion';
  static const _mp3BitratePrefsKey = 'download.mp3Bitrate';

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
  final List<String> _pendingOrder = [];
  final Set<String> _running = {};
  final Map<String, DownloadCancellationToken> _cancellations = {};

  final ValueNotifier<List<DownloadTask>> tasksNotifier = ValueNotifier(
    const [],
  );
  final ValueNotifier<DownloadSettings> settingsNotifier = ValueNotifier(
    const DownloadSettings(),
  );
  Timer? _persistTimer;
  Future<void> _pendingPersistence = Future.value();
  StreamSubscription<IosBackgroundDownloadEvent>? _backgroundEventsSubscription;
  Future<void> _backgroundEventChain = Future<void>.value();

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
    _releaseWorkspace?.call();
    _releaseWorkspace = null;
    _workspace?.close();
    for (final task in _tasks.values.toList()) {
      if (task.state != DownloadTaskState.downloading) continue;
      _tasks[task.id] = task.copyWith(
        state: DownloadTaskState.queued,
        nativePhase: DownloadNativePhase.queued,
        generation: task.generation + 1,
        clearError: true,
      );
      if (!_pendingOrder.contains(task.id)) _pendingOrder.add(task.id);
    }
    for (final token in _cancellations.values.toList()) {
      token.cancel();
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
    await service._restore();
    if (iosStorage != null) {
      // Validate every model before committing. No old preference is removed,
      // and a failed first save leaves the legacy index authoritative.
      try {
        await iosStorage.saveTasks(service._taskEntries());
        service.storageErrorNotifier.value = service._directoryWarning;
      } catch (_) {
        // Startup keeps the restored in-memory queue usable. A later mutation
        // retries the new index while the legacy preferences remain intact.
        service.storageErrorNotifier.value =
            service._directoryWarning ?? tr('下载记录保存失败，请检查可用空间后重试');
      }
    }
    onOwned?.call(service);
    service._notify(persist: iosStorage == null);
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
    _persistTimer?.cancel();
    return _persist();
  }

  @visibleForTesting
  Future<void> closeForTesting() async {
    if (_running.isNotEmpty) throw StateError('Downloads are still active');
    _releaseWorkspace?.call();
    _workspace?.close();
    _persistTimer?.cancel();
    await _pendingPersistence;
    await _backgroundEventsSubscription?.cancel();
    await _backgroundEventChain;
    await _iosStorage?.flush();
    tasksNotifier.dispose();
    directoryNotifier.dispose();
    settingsNotifier.dispose();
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
        .then((_) async => handleIosBackgroundEvent(event))
        .then<void>((_) {}, onError: (_) {});
  }

  Future<void> _reconcileIosBackgroundTasks() async {
    List<Map<String, dynamic>> remoteTasks;
    try {
      remoteTasks = await IosBackgroundDownload.tasks();
    } catch (_) {
      return;
    }
    var changed = false;
    final matchedTaskIds = <String>{};
    for (final remote in remoteTasks) {
      final taskId = remote['taskId']?.toString();
      final rawGeneration = remote['generation'];
      final generation = rawGeneration is num ? rawGeneration.toInt() : null;
      if (taskId == null || generation == null) continue;
      final current = _tasks[taskId];
      if (current == null ||
          current.isVideo ||
          current.generation != generation) {
        continue;
      }
      final rawState = remote['urlSessionState'];
      final state = rawState is num ? rawState.toInt() : null;
      if (state != 0 && state != 1) continue;
      matchedTaskIds.add(taskId);
      if (current.state != DownloadTaskState.downloading) {
        _tasks[taskId] = current.copyWith(
          state: DownloadTaskState.downloading,
          nativePhase: current.nativePhase == DownloadNativePhase.queued
              ? DownloadNativePhase.transferring
              : current.nativePhase,
        );
        changed = true;
      }
    }
    // A process can be relaunched after iOS has discarded a background task.
    // Requeue only locally active tasks with no matching native task, and
    // advance generation so a late callback cannot resurrect the orphan.
    for (final task in _tasks.values.toList()) {
      if (task.isVideo ||
          task.state != DownloadTaskState.downloading ||
          matchedTaskIds.contains(task.id)) {
        continue;
      }
      _tasks[task.id] = task.copyWith(
        state: DownloadTaskState.queued,
        nativePhase: DownloadNativePhase.queued,
        generation: task.generation + 1,
        clearError: true,
      );
      if (!_pendingOrder.contains(task.id)) _pendingOrder.add(task.id);
      changed = true;
    }
    if (changed) {
      _notify();
      _pump();
    }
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

  String _taskKey(Track track) => '${track.platform}:${jsonEncode(track.id)}';

  String _basePathFor(Track track, {String quality = ''}) {
    final name = formatDownloadFileName(
      template: settingsNotifier.value.fileNameTemplate,
      track: track,
      quality: quality,
    );
    return p.join(musicDir.path, name);
  }

  bool isDownloaded(Track track) {
    final task = _tasks[_taskKey(track)];
    if (task?.state == DownloadTaskState.completed &&
        task!.filePath.isNotEmpty &&
        File(task.filePath).existsSync()) {
      return true;
    }
    final baseName = p.basename(_basePathFor(track));
    if (!musicDir.existsSync()) return false;
    return musicDir.listSync().whereType<File>().any((file) {
      final name = p.basenameWithoutExtension(file.path);
      return name == baseName ||
          RegExp('^${RegExp.escape(baseName)} \\(\\d+\\)\$').hasMatch(name);
    });
  }

  /// Returns false when this track already has an active or completed task.
  bool enqueue(Track track, {String? quality}) =>
      _enqueue(track, quality: quality);

  /// Publish/persist once for a whole selection instead of rebuilding the
  /// entire task list for every song in a large playlist.
  ({int queued, int skipped, int failed}) enqueueBatch(
    Iterable<Track> tracks, {
    required String quality,
  }) {
    var queued = 0, skipped = 0, failed = 0;
    for (final track in tracks) {
      try {
        if (track.platform == '本地') {
          skipped++;
        } else if (_enqueue(track, quality: quality, publish: false)) {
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

  bool _enqueue(Track track, {String? quality, bool publish = true}) {
    if (_workspaceSuspended || (_workspaceManaged && !_workspace!.active)) {
      return false;
    }
    final key = _taskKey(track);
    final previous = _tasks[key];
    if (previous != null &&
        previous.state != DownloadTaskState.failed &&
        previous.state != DownloadTaskState.cancelled) {
      return false;
    }
    final task = DownloadTask(
      id: key,
      track: track,
      url: '',
      quality: quality ?? '',
      requestedQuality: quality,
      filePath: _basePathFor(track),
      state: DownloadTaskState.queued,
      receivedBytes: 0,
      totalBytes: 0,
      generation: previous == null ? 0 : previous.generation + 1,
    );
    _tasks[key] = task;
    if (!_taskOrder.contains(key)) _taskOrder.insert(0, key);
    if (!_pendingOrder.contains(key)) _pendingOrder.add(key);
    if (publish) {
      _notify();
      _pump();
    }
    return true;
  }

  static String videoTaskId(Track track, String quality) =>
      'mv:${jsonEncode([track.platform, track.raw['videoId'] ?? track.raw['mvVid'] ?? track.raw['mv'] ?? track.id, quality])}';

  DownloadTask? videoTask(Track track, String quality) =>
      _tasks[videoTaskId(track, quality)];

  /// MV downloads never share the audio task key or audio missing-quality policy.
  bool enqueueVideo(Track track, VideoQuality quality) {
    if (_workspaceSuspended || (_workspaceManaged && !_workspace!.active)) {
      return false;
    }
    final key = videoTaskId(track, quality.key);
    final previous = _tasks[key];
    if (previous != null &&
        previous.state != DownloadTaskState.failed &&
        previous.state != DownloadTaskState.cancelled &&
        !(previous.state == DownloadTaskState.completed &&
            !File(previous.filePath).existsSync())) {
      return false;
    }
    final name = formatDownloadFileName(
      template: '${settingsNotifier.value.fileNameTemplate} [MV {quality}]',
      track: track,
      quality: quality.key,
    );
    final task = DownloadTask(
      id: key,
      track: track,
      url: '',
      quality: quality.key,
      requestedQuality: quality.key,
      qualityLabel: quality.label,
      isVideo: true,
      filePath: p.join(musicDir.path, '$name.mp4'),
      state: DownloadTaskState.queued,
      receivedBytes: 0,
      totalBytes: 0,
      generation: previous == null ? 0 : previous.generation + 1,
    );
    _tasks[key] = task;
    if (!_taskOrder.contains(key)) _taskOrder.insert(0, key);
    if (!_pendingOrder.contains(key)) _pendingOrder.add(key);
    _notify();
    _pump();
    return true;
  }

  void retry(String taskId) {
    if (_workspaceSuspended || (_workspaceManaged && !_workspace!.active)) {
      return;
    }
    final task = _tasks[taskId];
    if (task == null || !task.canRetry) {
      return;
    }
    _iosAutomaticRetries.remove(taskId);
    _update(
      task.copyWith(
        state: DownloadTaskState.queued,
        nativePhase: DownloadNativePhase.queued,
        generation: task.generation + 1,
        clearError: true,
        warnings: const [],
      ),
    );
    if (!_pendingOrder.contains(taskId)) _pendingOrder.add(taskId);
    _pump();
  }

  Future<void> cancel(String taskId, {bool deletePartial = false}) async {
    final task = _tasks[taskId];
    if (task == null) return;
    _pendingOrder.remove(taskId);
    _cancellations[taskId]?.cancel();
    _update(
      task.copyWith(
        state: DownloadTaskState.cancelled,
        nativePhase: DownloadNativePhase.cancelled,
        generation: task.generation + 1,
        error: tr("已取消"),
      ),
    );
    if (Platform.isIOS) {
      try {
        await IosBackgroundDownload.cancel(taskId);
      } on PlatformException {
        // The local ledger is already cancelled; a missing bridge must not
        // turn user cancellation into an error.
      } on MissingPluginException {
        // Keep the same local cancellation semantics during plugin startup.
      }
    }
    if (deletePartial && task.filePath.isNotEmpty) {
      final partialPaths = <String>{
        createDownloadPartPath(task.filePath, task.id),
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
    if (task == null || task.isVideo) {
      if (event.kind == 'completed' ||
          event.kind == 'failed' ||
          event.kind == 'cancelled') {
        await discardIosBackgroundDownloadStagingFile(
          path: event.path,
          rootPath: musicDir.path,
        );
      }
      return false;
    }
    final outcome = await _backgroundCoordinator.accept(
      phase: task.nativePhase.name,
      generation: task.generation,
      event: event,
    );
    if (outcome['accepted'] != true) {
      if (event.kind == 'completed' ||
          event.kind == 'failed' ||
          event.kind == 'cancelled') {
        await discardIosBackgroundDownloadStagingFile(
          path: event.path,
          rootPath: musicDir.path,
        );
      }
      return false;
    }

    final phaseName = outcome['phase']?.toString();
    final phase = DownloadNativePhase.values.firstWhere(
      (value) => value.name == phaseName,
      orElse: () => task.nativePhase,
    );
    if (event.kind == 'progress') {
      _update(
        task.copyWith(
          nativePhase: phase,
          receivedBytes: event.receivedBytes ?? task.receivedBytes,
          totalBytes: event.totalBytes ?? task.totalBytes,
        ),
      );
      return true;
    }
    if (event.kind == 'failed') {
      if (isTransientIosDownloadError(event.errorCode) &&
          (_iosAutomaticRetries[event.taskId] ?? 0) < 2) {
        _iosAutomaticRetries[event.taskId] =
            (_iosAutomaticRetries[event.taskId] ?? 0) + 1;
        _update(
          task.copyWith(
            state: DownloadTaskState.queued,
            nativePhase: DownloadNativePhase.queued,
            generation: task.generation + 1,
            clearError: true,
            warnings: const [],
          ),
        );
        if (!_pendingOrder.contains(event.taskId)) {
          _pendingOrder.add(event.taskId);
        }
        _pump();
        return true;
      }
      _update(
        task.copyWith(
          state: DownloadTaskState.failed,
          nativePhase: DownloadNativePhase.failed,
          error: event.error ?? tr('后台下载失败'),
        ),
      );
      return true;
    }
    if (event.kind == 'cancelled') {
      _update(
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
      if (checkpoint != null &&
          (checkpoint.generation == task.generation ||
              (_workspaceSuspended &&
                  checkpoint.state == DownloadTaskState.queued &&
                  checkpoint.generation == task.generation + 1))) {
        _update(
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
        options: settingsNotifier.value.postprocess,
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
      _update(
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
        _update(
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
    await cancel(taskId, deletePartial: deleteFiles);
    if (deleteFiles && task.filePath.isNotEmpty) {
      final audio = File(task.filePath);
      if (await audio.exists()) await audio.delete();
      final lyric = File('${p.withoutExtension(task.filePath)}.lrc');
      if (await lyric.exists()) await lyric.delete();
    }
    _tasks.remove(taskId);
    _taskOrder.remove(taskId);
    _pendingOrder.remove(taskId);
    _notify();
  }

  Future<void> clearFinished() async {
    final ids = _taskOrder.where((id) {
      final state = _tasks[id]?.state;
      return state == DownloadTaskState.completed ||
          state == DownloadTaskState.cancelled;
    }).toList();
    for (final id in ids) {
      _tasks.remove(id);
      _taskOrder.remove(id);
    }
    _notify();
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

  Future<void> setQualityPolicy(DownloadQualityPolicy policy) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_qualityPolicyPrefsKey, policy.name)) {
      throw StateError(tr("音质处理方式保存失败"));
    }
    settingsNotifier.value = settingsNotifier.value.copyWith(
      qualityPolicy: policy,
    );
  }

  void _conversionCheckpoint(String taskId, int generation, String path) {
    final current = _tasks[taskId];
    if (current != null &&
        (current.generation == generation ||
            (_workspaceSuspended && current.generation == generation + 1))) {
      _update(current.copyWith(filePath: path, transferComplete: true));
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

  Future<void> setPostprocessOptions(DownloadPostprocessOptions options) async {
    settingsNotifier.value = settingsNotifier.value.copyWith(
      postprocess: options,
    );
    final prefs = await SharedPreferences.getInstance();
    await Future.wait([
      prefs.setBool(_metadataPrefsKey, options.writeMetadata),
      prefs.setBool(_coverPrefsKey, options.writeCover),
      prefs.setBool(_lyricsPrefsKey, options.writeLyrics),
      prefs.setBool(_lyricFilePrefsKey, options.writeLyricFile),
      prefs.setString(_conversionPrefsKey, options.conversion.name),
      prefs.setString(_mp3BitratePrefsKey, options.mp3Bitrate.value),
    ]);
  }

  void _notify({bool persist = true}) {
    tasksNotifier.value = [
      for (final id in _taskOrder)
        if (_tasks[id] != null) _tasks[id]!,
    ];
    if (persist) _schedulePersist();
  }

  void _pump() {
    if (!_startQueue ||
        _workspaceSuspended ||
        (_workspaceManaged && !_workspace!.active)) {
      return;
    }
    while (_running.length < maxConcurrent && _pendingOrder.isNotEmpty) {
      // A cancelled generation must finish before its retry can reuse the slot.
      final index = _pendingOrder.indexWhere((id) => !_running.contains(id));
      if (index < 0) return;
      final key = _pendingOrder.removeAt(index);
      final task = _tasks[key];
      if (task == null || task.state != DownloadTaskState.queued) continue;
      _running.add(key);
      final token = DownloadCancellationToken();
      _cancellations[key] = token;
      final release = _workspace?.registerAbort(token.cancel);
      _update(
        task.copyWith(
          state: DownloadTaskState.downloading,
          nativePhase: DownloadNativePhase.resolving,
          clearError: true,
        ),
      );
      final run = _runOwnedTask(
        task,
        token,
        () => task.isVideo
            ? _runVideoTask(key, token)
            : _useIosBackgroundDownloads && !_workspaceManaged
            ? _runIosBackgroundTask(key, token)
            : _runTask(key, token),
      );
      final settled = run
          .catchError((Object error) {
            final current = _tasks[key];
            if (current != null &&
                current.generation == task.generation &&
                current.state != DownloadTaskState.cancelled) {
              _update(
                current.copyWith(
                  state: DownloadTaskState.failed,
                  nativePhase: DownloadNativePhase.failed,
                  error: error.toString(),
                ),
              );
            }
          })
          .whenComplete(() {
            release?.call();
            _runs.remove(key);
            _running.remove(key);
            _cancellations.remove(key);
            _notify();
            _pump();
          });
      _runs[key] = settled;
      unawaited(settled);
    }
  }

  void _update(DownloadTask task) {
    final previous = _tasks[task.id];
    if (previous?.state != task.state) {
      AppLog.instance.record(
        '下载状态：${task.state.name}',
        level: task.state == DownloadTaskState.failed ? 'ERROR' : 'INFO',
        category: 'download',
        tag: 'Download',
        detail: task.error,
      );
    }
    _tasks[task.id] = task;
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
              'generation': task.generation.toString(),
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
                preferred: task.requestedQuality ?? _resolver.preferredQuality,
                policy: settingsNotifier.value.qualityPolicy,
                resolve: (track, quality) =>
                    _resolveForDownload(track, quality, cancellation),
                checkCancelled: cancellation.throwIfCancelled,
              ));
    cancellation.throwIfCancelled();
    // Never append bytes from a different quality after changing policy/retry.
    final qualityChanged =
        task.url.isNotEmpty && task.quality != resolved.quality;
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
            p.basename(_basePathFor(task.track, quality: resolved.quality)),
          );
    task = task.copyWith(
      url: resolved.source.url,
      quality: resolved.quality,
      filePath: task.transferComplete ? task.filePath : basePath,
      nativePhase: DownloadNativePhase.transferring,
    );
    _update(task);

    var lastProgressAt = DateTime.fromMillisecondsSinceEpoch(0);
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
            onFinalized: (path) {
              final current = _tasks[taskId];
              if (current != null &&
                  (current.generation == task.generation ||
                      (_workspaceSuspended &&
                          current.state == DownloadTaskState.queued &&
                          current.generation == task.generation + 1))) {
                // The bytes belong to this owner even if its epoch was suspended
                // during the final rename. Keep the checkpoint, not a completed task.
                _update(
                  current.copyWith(filePath: path, transferComplete: true),
                );
              }
            },
            onProgress: (received, total) {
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
                _update(
                  current.copyWith(receivedBytes: received, totalBytes: total),
                );
              }
            },
          );
    cancellation.throwIfCancelled();

    final processing = _tasks[taskId];
    if (processing != null) {
      _update(
        processing.copyWith(nativePhase: DownloadNativePhase.postprocessing),
      );
    }
    final postprocess = await postprocessDownloadedTrack(
      filePath: result,
      track: resolved.resolvedTrack,
      bridge: _bridge,
      options: settingsNotifier.value.postprocess,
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
      _update(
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
    _update(task);
    final path = await downloadVideoFile(
      bridge: _bridge,
      taskLease: _nativeTaskLeases[cancellation],
      source: source,
      destination: task.filePath,
      isCancelled: () => cancellation.isCancelled,
      onProgress: (received, total) {
        final current = _tasks[id];
        if (current != null &&
            current.generation == task.generation &&
            current.state == DownloadTaskState.downloading) {
          _update(current.copyWith(receivedBytes: received, totalBytes: total));
        }
      },
    );
    if (cancellation.isCancelled) {
      await File(path).delete();
      cancellation.throwIfCancelled();
    }
    final size = await File(path).length();
    if (cancellation.isCancelled) {
      await File(path).delete();
      cancellation.throwIfCancelled();
    }
    final current = _tasks[id];
    if (current != null && current.generation == task.generation) {
      _update(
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
      preferred: task.requestedQuality ?? _resolver.preferredQuality,
      policy: settingsNotifier.value.qualityPolicy,
      resolve: (track, quality) =>
          _resolveForDownload(track, quality, cancellation),
      checkCancelled: cancellation.throwIfCancelled,
    );
    cancellation.throwIfCancelled();
    final basePath = p.join(
      p.dirname(task.filePath),
      p.basename(_basePathFor(task.track, quality: resolved.quality)),
    );
    task = task.copyWith(
      url: resolved.source.url,
      quality: resolved.quality,
      filePath: basePath,
      nativePhase: DownloadNativePhase.transferring,
    );
    _update(task);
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
        _update(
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
        _update(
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
    final template = prefs.getString(_templatePrefsKey);
    settingsNotifier.value = DownloadSettings(
      qualityPolicy: DownloadQualityPolicy.values.firstWhere(
        (value) => value.name == prefs.getString(_qualityPolicyPrefsKey),
        orElse: () => DownloadQualityPolicy.skip,
      ),
      fileNameTemplate:
          template != null && validateDownloadFileTemplate(template).valid
          ? template
          : defaultDownloadFileTemplate,
      postprocess: DownloadPostprocessOptions(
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

    if (_iosStorage != null) {
      _restoreTasks(_iosStorage.restoredTasks);
      return;
    }
    final raw = prefs.getString(_tasksPrefsKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final entries = jsonDecode(raw) as List<dynamic>;
      _restoreTasks(entries);
    } catch (_) {
      await prefs.remove(_tasksPrefsKey);
    }
  }

  void _restoreTasks(List<dynamic> entries) {
    for (final value in entries) {
      final raw = Map<String, dynamic>.from(value as Map);
      final task = DownloadTask.fromJson(raw);
      var restored = task;
      if (_iosStorage != null && raw['pathUnavailable'] == true) {
        restored = task.copyWith(
          state: DownloadTaskState.failed,
          nativePhase: DownloadNativePhase.failed,
          filePath: '',
          error: tr('旧下载路径未识别，原文件已保留；请重新下载'),
        );
      } else if (task.state == DownloadTaskState.downloading ||
          task.state == DownloadTaskState.queued) {
        restored = task.copyWith(
          state: DownloadTaskState.queued,
          nativePhase: DownloadNativePhase.queued,
        );
        _pendingOrder.add(task.id);
      } else if (task.state == DownloadTaskState.completed &&
          !File(task.filePath).existsSync()) {
        restored = task.copyWith(
          state: DownloadTaskState.failed,
          nativePhase: DownloadNativePhase.failed,
          error: tr("下载文件已被移动或删除"),
        );
      }
      _tasks[task.id] = restored;
      _taskOrder.add(task.id);
    }
  }

  void _schedulePersist() {
    _persistTimer?.cancel();
    _persistTimer = Timer(
      const Duration(milliseconds: 120),
      () => unawaited(_persist()),
    );
  }

  List<Map<String, dynamic>> _taskEntries() => [
    for (final id in _taskOrder) _tasks[id]!.toJson(),
  ];

  Future<void> _persist() => _pendingPersistence = _pendingPersistence.then((
    _,
  ) async {
    try {
      final entries = _taskEntries();
      if (_iosStorage != null) {
        await _iosStorage.saveTasks(entries);
      } else {
        final prefs = await SharedPreferences.getInstance();
        if (!await prefs.setString(_tasksPrefsKey, jsonEncode(entries))) {
          throw const IosDownloadStorageException('download_storage_write');
        }
      }
      storageErrorNotifier.value = _directoryWarning;
    } catch (_) {
      // Keep the in-memory queue and previous saved snapshot. A later update
      // retries persistence; failure must not become an unhandled timer error.
      storageErrorNotifier.value = tr('下载记录保存失败，请检查可用空间后重试');
    }
  });
}

/// Downloads to a stable hidden .part file, validates response lengths and the
/// media signature, then renames within the same directory atomically.
Future<String> downloadToFile({
  required String url,
  required String basePath,
  String? taskId,
  Map<String, String> headers = const {},
  void Function(int received, int total)? onProgress,
  DownloadCancellationToken? cancellation,
  HttpClient? clientOverride,
  RustBridge? nativeBridge,
  String? nativeTaskLease,
  Future<void> Function()? checkAdmission,
  void Function(String)? onFinalized,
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
    onProgress?.call(plan.startSize, plan.totalSize ?? 0);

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
        onProgress?.call(plan.startSize + received, plan.totalSize ?? 0);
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
    onFinalized?.call(finalPath);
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
