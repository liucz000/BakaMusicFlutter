// BakaMusic - 播放服务（D7：平台侧播放；M2 播放核心）。
//
// 职责与边界：
// - just_audio 出声，audio_service 接系统（通知栏/锁屏/音频焦点/耳机按键）。
// - Rust owns queue order, repeat/shuffle, source resolution and listening time.
// - Dart mirrors native snapshots and forwards platform player events/commands.
// - auto-advance 用 just_audio 可靠的 ProcessingState.completed 语义，
// - 队列/模式/进度经 SharedPreferences 持久化，重启恢复（默认不自动出声）。

import 'package:baka_music/l10n/app_locale.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/model/models.dart';
import '../core/app_log.dart';
import '../plugins/plugin_display_name.dart';
import '../rust/bridge.dart';
import '../player/flowing_background.dart';
import '../player/artwork_network.dart';
import 'library_service.dart';
import 'quality_resolver.dart';
import 'local_media_resolver.dart';
import 'local_library_service.dart';
import 'media_notification.dart';
import 'media_artwork_publisher.dart';
import 'background_playback.dart';
import 'sleep_timer_service.dart';
import '../desktop_lyrics/desktop_lyric_service.dart';
import 'playback_state_persistence.dart';
import 'mixing_audio_player.dart';
import 'mv_playback_controller.dart';
import 'audio_interruption_policy.dart';
import 'audio_compatibility.dart';
import 'audio_route_policy.dart';
import 'ios_audio_route.dart';
import 'workspace_service.dart';

Uri? _artworkUri(Track track) {
  final url = artworkUrlForTrack(track);
  return url == null ? null : Uri.tryParse(url);
}

enum BakaLoopMode { off, one, all }

@immutable
class PlayerQueueSnapshot {
  const PlayerQueueSnapshot({
    this.tracks = const [],
    this.currentIndex = -1,
    this.workspace,
  });

  final List<Track> tracks;
  final int currentIndex;
  final WorkspaceMode? workspace;

  Track? get current => currentIndex >= 0 && currentIndex < tracks.length
      ? tracks[currentIndex]
      : null;
}

@immutable
class QueueInsertionResult {
  const QueueInsertionResult({this.workspace, this.intoDraft = false});
  final WorkspaceMode? workspace;
  final bool intoDraft;
}

/// audio_service 的 handler：把 just_audio 的状态镜像给系统媒体会话，
/// 并把系统控制键（通知栏上一首/下一首、耳机线控）转给 [PlayerService]。
class BakaAudioHandler extends BaseAudioHandler {
  final AudioPlayer player;
  final Duration sourceLoadTimeout;
  static const _controlTimeout = Duration(seconds: 5);

  /// 由 PlayerService 注入；系统控制键最终驱动队列。
  void Function()? onSkipNext;
  void Function()? onSkipPrevious;
  void Function()? onBeforeSeek;

  /// Presentation time while a seek is pending, then the native result.
  final seekState = ValueNotifier<({Duration position, bool pending})?>(null);
  int _seekRevision = 0;

  void _invalidateSeek() {
    _seekRevision++;
    if (!_playerClosed) seekState.value = null;
  }

  Future<void> Function()? onPersist;
  Future<void> Function()? onPlayRequested;
  void Function()? onPauseRequested;
  Future<void> Function()? onStopRequested;
  Future<void> Function()? onToggleFavorite;
  Future<void> Function(bool favorite)? onSetFavorite;
  Future<void> Function(AudioServiceRepeatMode mode)? onSetRepeatMode;
  Future<void> Function(AudioServiceShuffleMode mode)? onSetShuffleMode;
  Future<void> Function(int mode)? onSetOriginMode;
  Future<void> Function(int index)? onSkipToIndex;
  Future<void> Function()? onToggleDesktopLyrics;
  bool _favorite = false;
  String? _originLyric;
  List<Track>? _systemQueueSource;

  static String systemMediaId(Track track) =>
      'baka:${Uri.encodeComponent(track.providerId)}:${Uri.encodeComponent(track.id.toString())}';

  void publishSystemQueue(List<Track> tracks, int index) {
    if (!identical(_systemQueueSource, tracks)) {
      _systemQueueSource = tracks;
      queue.add([
        for (final track in tracks)
          MediaItem(
            id: systemMediaId(track),
            title: track.title,
            artist: track.artists.join(', '),
            album: track.album,
            duration: track.durationMs == null
                ? null
                : Duration(milliseconds: track.durationMs!),
            artUri: _artworkUri(track),
          ),
      ]);
    }
    playbackState.add(
      playbackState.value.copyWith(queueIndex: index < 0 ? null : index),
    );
  }

  void setOriginLyric(String? lyric) {
    if (_videoSuspended) return;
    _originLyric = lyric;
    final item = mediaItem.value;
    if (item != null) {
      mediaItem.add(
        item.copyWith(
          extras: {...?item.extras, '_bakaOriginLyric': lyric ?? ''},
        ),
      );
    }
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    if (_videoSuspended || index < 0 || index >= queue.value.length) return;
    await onSkipToIndex?.call(index);
  }

  @override
  Future<void> playFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) async {
    final index = queue.value.indexWhere((item) => item.id == mediaId);
    if (index >= 0) await skipToQueueItem(index);
  }

  /// Identity of the source actually installed in the system media session.
  final metadataTrack = ValueNotifier<Track?>(null);
  final audioInfo = ValueNotifier<Map<String, dynamic>>(const {});
  String? _bluetoothLyric;

  void setBluetoothLyric(String? line) {
    if (_videoSuspended) return;
    _bluetoothLyric = line;
    final item = mediaItem.value;
    final track = metadataTrack.value;
    if (item == null || track == null) return;
    final title = line == null || line.isEmpty ? track.title : line;
    if (item.title != title) {
      mediaItem.add(
        item.copyWith(
          title: title,
          extras: {...?item.extras, '_bakaOriginalTitle': track.title},
        ),
      );
    }
  }

  DesktopLyricsNotificationState _lyricsState =
      DesktopLyricsNotificationState.off;

  void setDesktopLyricsState({required bool enabled, required bool locked}) {
    final next = !enabled
        ? DesktopLyricsNotificationState.off
        : locked
        ? DesktopLyricsNotificationState.locked
        : DesktopLyricsNotificationState.enabled;
    if (_lyricsState == next) return;
    _lyricsState = next;
    _broadcastState(player.playerState);
  }

  bool _videoSuspended = false;
  MvPlaybackController? _video;
  Track? _videoTrack;
  // Keep presentation identity available while metadataTrack awaits source load.
  Track? _publishedMusicTrack;
  MediaItem? _musicMediaItem;
  ValueNotifier<int>? _sourceCatalog;
  bool _mediaMetadataClosed = false;

  void _observeSourceCatalog() {
    if (_mediaMetadataClosed || _sourceCatalog != null || !RustBridge.isReady) {
      return;
    }
    _sourceCatalog = RustBridge.instance.catalogRevision
      ..addListener(_refreshSourceDisplayNames);
  }

  void _closeSourceCatalog() {
    _mediaMetadataClosed = true;
    _sourceCatalog?.removeListener(_refreshSourceDisplayNames);
    _sourceCatalog = null;
  }

  void _refreshSourceDisplayNames() {
    final musicTrack = metadataTrack.value ?? _publishedMusicTrack;
    final musicItem = _videoSuspended ? _musicMediaItem : mediaItem.value;
    if (musicTrack != null && musicTrack.album == null && musicItem != null) {
      final name = pluginDisplayName(musicTrack.providerId);
      if (musicItem.album != name) {
        final updated = musicItem.copyWith(album: name);
        if (_videoSuspended) {
          _musicMediaItem = updated;
        } else {
          mediaItem.add(updated);
        }
      }
    }
    final videoTrack = _videoTrack;
    final videoItem = mediaItem.value;
    if (_videoSuspended &&
        videoTrack != null &&
        videoTrack.album == null &&
        videoItem != null) {
      final name = pluginDisplayName(videoTrack.providerId);
      if (videoItem.album != name) {
        mediaItem.add(videoItem.copyWith(album: name));
      }
    }
  }

  final Future<Directory> Function()? mediaArtworkDirectory;

  late final _musicArtwork = MediaArtworkPublisher(
    temporaryDirectory: mediaArtworkDirectory,
    current: () => _videoSuspended ? _musicMediaItem : mediaItem.value,
    publish: (item) {
      if (_videoSuspended) {
        _musicMediaItem = item;
      } else {
        mediaItem.add(item);
      }
    },
  );
  late final _videoArtwork = MediaArtworkPublisher(
    temporaryDirectory: mediaArtworkDirectory,
    current: () => _videoSuspended ? mediaItem.value : null,
    publish: (item) {
      if (_videoSuspended) mediaItem.add(item);
    },
  );

  // Keep late music metadata separate while the video owns the media session.
  void publishMusicMediaItem(MediaItem item) => _musicArtwork.update(
    item.copyWith(
      rating: Rating.newHeartRating(_favorite),
      extras: {...?item.extras, '_bakaOriginLyric': _originLyric ?? ''},
    ),
  );

  /// Application owner shutdown, after native policy revocation. Ordinary pause
  /// or stop keeps the bounded artifacts for the next notification update.
  Future<void> closeMediaArtwork() async {
    _closeSourceCatalog();
    await Future.wait([_musicArtwork.close(), _videoArtwork.close()]);
  }

  void attachVideo(MvPlaybackController video, Track track) {
    assert(_videoSuspended);
    _observeSourceCatalog();
    _video?.removeListener(_broadcastVideoState);
    _video = video;
    _videoTrack = track;
    video.addListener(_broadcastVideoState);
    _broadcastVideoState();
  }

  void _broadcastVideoState() {
    final video = _video;
    final track = _videoTrack;
    if (!_videoSuspended || video == null || track == null) return;
    final value = video.player?.value;
    final duration = value?.isInitialized == true ? value!.duration : null;
    final id =
        'video:${track.providerId}:${track.raw['videoId'] ?? track.raw['mv'] ?? track.id}';
    final previous = mediaItem.value;
    if (previous?.id != id || previous?.duration != duration) {
      final artwork = track.isLocal
          ? artworkUrlForTrack(track)
          : track.artwork ?? track.raw['coverImg']?.toString();
      _videoArtwork.update(
        MediaItem(
          id: id,
          title: track.title,
          artist: track.artists.join(', '),
          album: track.album ?? pluginDisplayName(track.providerId),
          artUri: artwork == null ? null : Uri.tryParse(artwork),
          artHeaders: kArtworkRequestHeaders,
          duration: duration,
        ),
      );
    }
    final playing = value?.isPlaying ?? false;
    playbackState.add(
      PlaybackState(
        controls: [
          playing ? MediaControl.pause : MediaControl.play,
          MediaControl.stop,
        ],
        androidCompactActionIndices: const [0, 1],
        systemActions: const {MediaAction.seek},
        processingState:
            video.error != null && (value == null || value.hasError)
            ? AudioProcessingState.error
            : video.busy
            ? AudioProcessingState.loading
            : value?.isCompleted == true
            ? AudioProcessingState.completed
            : value?.isBuffering == true
            ? AudioProcessingState.buffering
            : value?.isInitialized == true
            ? AudioProcessingState.ready
            : AudioProcessingState.idle,
        playing: playing,
        updatePosition: value?.position ?? Duration.zero,
        bufferedPosition: value != null && value.buffered.isNotEmpty
            ? value.buffered.last.end
            : Duration.zero,
        speed: video.speed,
      ),
    );
  }

  String? _playbackLease;
  bool _playerClosed = false;

  Future<void> _releasePlaybackLease(String? lease) async {
    if (lease == null) return;
    try {
      await RustBridge.instance.callEntry('', '__releasePlaybackSource', [
        lease,
      ]);
    } catch (_) {
      // Engine shutdown owns any remaining leases. Cleanup cannot fail playback.
    }
  }

  Future<void> _installPlaybackLease(String? lease) async {
    if (_playerClosed && lease != null) {
      await _releasePlaybackLease(lease);
      return;
    }
    final previous = _playbackLease;
    _playbackLease = lease;
    if (previous != lease) await _releasePlaybackLease(previous);
  }

  bool _loadingSource = false;
  int _sourceEpoch = 0;
  bool _recoveringCompatibility = false;
  Future<bool> Function(PlayerException)? _compatibilityRecovery;

  Future<bool> recoverAudioCompatibility(PlayerException error) async {
    if (_recoveringCompatibility) return true;
    return await _compatibilityRecovery?.call(error) ?? false;
  }

  bool _selectionPending = false;
  bool _selectionPlaying = false;

  void setSelectionState({required bool pending, required bool playing}) {
    if (pending && !_selectionPending) _invalidateSeek();
    _selectionPending = pending;
    _selectionPlaying = playing;
    _broadcastState(player.playerState);
  }

  Future<void> cancelPendingLoad() async {
    if (_loadingSource) await player.stop().timeout(_controlTimeout);
  }

  void setVideoSuspended(bool value) {
    if (_videoSuspended == value) return;
    _invalidateSeek();
    if (value) {
      _musicMediaItem = mediaItem.value;
    } else {
      _video?.removeListener(_broadcastVideoState);
      _video = null;
      _videoTrack = null;
      mediaItem.add(_musicMediaItem);
      _musicMediaItem = null;
    }
    _videoSuspended = value;
    _broadcastState(player.playerState);
  }

  void setFavorite(bool value) {
    if (_favorite == value) return;
    _favorite = value;
    final item = _videoSuspended ? _musicMediaItem : mediaItem.value;
    if (item != null) {
      final updated = item.copyWith(rating: Rating.newHeartRating(value));
      if (_videoSuspended) {
        _musicMediaItem = updated;
      } else {
        mediaItem.add(updated);
      }
    }
    _broadcastState(player.playerState);
  }

  BakaAudioHandler({
    AudioPlayer? audioPlayer,
    this.mediaArtworkDirectory,
    this.sourceLoadTimeout = const Duration(seconds: 30),
  }) : player = audioPlayer ?? MixingAudioPlayer() {
    player.playingStream.listen((playing) {
      if (_videoSuspended && playing) {
        unawaited(player.pause());
      }
    });
    player.playerStateStream.listen(
      _broadcastState,
      onDone: () {
        // just_audio closes this stream after disposing its native players.
        // Outstanding preparations must never republish a lease after shutdown.
        _invalidateSeek();
        _playerClosed = true;
        seekState.dispose();
        _closeSourceCatalog();
        _sourceEpoch++;
        _compatibilityRecovery = null;
        unawaited(_installPlaybackLease(null));
      },
    );
    player.playbackEventStream.listen(
      (_) => _broadcastState(player.playerState),
    );
    player.durationStream.listen((duration) {
      final item = _videoSuspended ? _musicMediaItem : mediaItem.value;
      if (item != null &&
          duration != null &&
          duration > Duration.zero &&
          item.duration != duration) {
        publishMusicMediaItem(item.copyWith(duration: duration));
      }
    });
  }

  void refreshLocalizedControls() => _broadcastState(player.playerState);

  void _broadcastState(PlayerState state) {
    if (_videoSuspended && _video != null) {
      _broadcastVideoState();
      return;
    }
    playbackState.add(
      playbackState.value.copyWith(
        controls: _videoSuspended
            ? const []
            : mediaNotificationControls(
                playing: _selectionPending ? _selectionPlaying : state.playing,
                favorite: _favorite,
                lyricsState: _lyricsState,
              ),
        androidCompactActionIndices: _videoSuspended
            ? const []
            : const [1, 2, 3],
        systemActions: _videoSuspended
            ? const {}
            : const {MediaAction.seek, MediaAction.setRating},
        processingState: _selectionPending
            ? AudioProcessingState.loading
            : switch (state.processingState) {
                ProcessingState.idle => AudioProcessingState.idle,
                ProcessingState.loading => AudioProcessingState.loading,
                ProcessingState.buffering => AudioProcessingState.buffering,
                ProcessingState.ready => AudioProcessingState.ready,
                ProcessingState.completed => AudioProcessingState.completed,
              },
        playing: _selectionPending ? _selectionPlaying : state.playing,
        updatePosition: player.position,
        bufferedPosition: player.bufferedPosition,
        speed: player.speed,
      ),
    );
  }

  void publishQueueModes({
    required BakaLoopMode repeat,
    required bool shuffle,
  }) {
    final repeatMode = switch (repeat) {
      BakaLoopMode.off => AudioServiceRepeatMode.none,
      BakaLoopMode.one => AudioServiceRepeatMode.one,
      BakaLoopMode.all => AudioServiceRepeatMode.all,
    };
    final shuffleMode = shuffle
        ? AudioServiceShuffleMode.all
        : AudioServiceShuffleMode.none;
    final state = playbackState.value;
    if (state.repeatMode == repeatMode && state.shuffleMode == shuffleMode) {
      return;
    }
    playbackState.add(
      state.copyWith(repeatMode: repeatMode, shuffleMode: shuffleMode),
    );
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    if (_videoSuspended || repeatMode == AudioServiceRepeatMode.group) return;
    await onSetRepeatMode?.call(repeatMode);
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    if (_videoSuspended || shuffleMode == AudioServiceShuffleMode.group) return;
    await onSetShuffleMode?.call(shuffleMode);
  }

  // OEM media surfaces can send a standard heart rating instead of our custom action.
  @override
  Future<void> setRating(Rating rating, [Map<String, dynamic>? extras]) async {
    AppLog.instance.record(
      'System rating command received',
      category: 'playback',
      tag: 'MediaFavorite',
      detail:
          'style=${rating.getRatingStyle()}; rated=${rating.isRated()}; video=$_videoSuspended',
    );
    if (_videoSuspended ||
        !rating.isRated() ||
        rating.getRatingStyle() != RatingStyle.heart) {
      return;
    }
    await onSetFavorite?.call(rating.hasHeart());
  }

  @override
  Future<dynamic> customAction(
    String name, [
    Map<String, dynamic>? extras,
  ]) async {
    if (name == '_bakaMediaDiagnostic') {
      final message = extras?['message'];
      if (message is String) {
        AppLog.instance.record(
          message,
          category: 'platform',
          tag: 'BakaMediaSession',
        );
      }
      return null;
    }
    if (_videoSuspended) return null;
    if (name == 'vivomusicmix.media.action.PLAY_MODE') {
      final mode = extras?['vivomusicmix.media.metadata.LOOP_MODE'];
      if (mode is int && mode >= 1 && mode <= 3) {
        await onSetOriginMode?.call(mode);
      }
      return null;
    }
    if (name == lyricsNotificationAction) {
      await onToggleDesktopLyrics?.call();
      return {'available': onToggleDesktopLyrics != null};
    }
    if (name == favoriteNotificationAction) {
      AppLog.instance.record(
        'System favorite toggle received',
        category: 'playback',
        tag: 'MediaFavorite',
      );
      await onToggleFavorite?.call();
      return null;
    }
    return super.customAction(name, extras);
  }

  void updateTrackMetadata(Track track) {
    final item = _videoSuspended ? _musicMediaItem : mediaItem.value;
    if (item == null) return;
    _observeSourceCatalog();
    _publishedMusicTrack = track;
    publishMusicMediaItem(
      item.copyWith(
        title: _bluetoothLyric ?? track.title,
        extras: {...?item.extras, '_bakaOriginalTitle': track.title},
        artist: track.artists.join(', '),
        album: track.album ?? pluginDisplayName(track.providerId),
        artUri: _artworkUri(track),
        artHeaders: kArtworkRequestHeaders,
      ),
    );
    metadataTrack.value = track;
  }

  /// 播一条插件解析出的地址。headers 必须带上（bilibili 缺 Referer 403）。
  Future<void> playTrack(
    Track track,
    MediaSource source, {
    Duration? initialPosition,
    bool autoPlay = true,
    bool Function()? isCurrent,
    bool Function()? shouldPlay,
    void Function(MediaSource)? onSourceLoaded,
  }) async {
    String? preparedLease = source.playbackLease;
    try {
      if (_playerClosed) throw StateError('audio_player_closed');
      final sourceEpoch = ++_sourceEpoch;
      _invalidateSeek();
      _compatibilityRecovery = null;
      _recoveringCompatibility = false;
      await player.pause().timeout(_controlTimeout);
      if (isCurrent != null && !isCurrent()) return;
      _observeSourceCatalog();
      _publishedMusicTrack = track;
      final item = MediaItem(
        id: systemMediaId(track),
        extras: {'_bakaOriginalTitle': track.title},
        title: track.title,
        artist: track.artists.join(', '),
        album: track.album ?? pluginDisplayName(track.providerId),
        artUri: _artworkUri(track),
        artHeaders: kArtworkRequestHeaders,
        duration: track.durationMs == null || track.durationMs! <= 0
            ? null
            : Duration(milliseconds: track.durationMs!),
      );
      _bluetoothLyric = null;
      _originLyric = null;
      metadataTrack.value = null;
      publishMusicMediaItem(item);
      _loadingSource = true;
      var preparedSource = source;
      if (Uri.tryParse(source.url)?.scheme == 'file') {
        final prepared = await RustBridge.instance.callEntry(
          '',
          '__preparePlaybackSource',
          [
            {
              'url': source.url,
              'headers': source.headers,
              'audioInfo': source.audioInfo,
              'softwareFlac': preferSoftwareFlac,
            },
          ],
        );
        preparedSource = MediaSource.fromJson(
          (prepared as Map).cast<String, dynamic>(),
        );
        preparedLease = preparedSource.playbackLease;
        if (isCurrent != null && !isCurrent()) return;
      }
      final selected = await loadWithAudioCompatibility(
        source: preparedSource,
        isCurrent: () =>
            !_playerClosed &&
            sourceEpoch == _sourceEpoch &&
            (isCurrent?.call() ?? true),
        onAttempt: (attempt, reason) {
          audioInfo.value = {
            ...attempt.audioInfo,
            'stage': 'preparing',
            'compatibilityReason': ?reason,
          };
        },
        load: (attempt) async {
          final seekAfterPrepare =
              defaultTargetPlatform == TargetPlatform.android &&
              attempt.audioInfo['decoder'] == 'baka-dtsx-rust' &&
              (initialPosition ?? Duration.zero) > Duration.zero;
          try {
            await (() async {
              // Let the progressive WAV publish its seek map before requesting
              // an interior position. An initial reset can otherwise keep the
              // first HTTP read at zero until the source-load deadline.
              await player.setAudioSource(
                AudioSource.uri(
                  Uri.parse(attempt.url),
                  headers: attempt.headers,
                ),
                initialPosition: seekAfterPrepare
                    ? Duration.zero
                    : initialPosition,
              );
              if (seekAfterPrepare &&
                  sourceEpoch == _sourceEpoch &&
                  (isCurrent?.call() ?? true)) {
                await player.seek(initialPosition);
              }
            })().timeout(sourceLoadTimeout);
          } on TimeoutException {
            // Future.timeout does not cancel native work. Invalidate this
            // source before releasing the native player and the serial tail.
            if (sourceEpoch == _sourceEpoch) {
              _sourceEpoch++;
              _invalidateSeek();
              try {
                await player.stop().timeout(_controlTimeout);
              } catch (_) {
                // Preserve the load timeout; a stuck stop must not hold the
                // queue forever either. A later selection can try again.
              }
            }
            rethrow;
          }
          if (sourceEpoch != _sourceEpoch || !(isCurrent?.call() ?? true)) {
            return;
          }
          await _installPlaybackLease(preparedLease);
        },
      );
      if (selected == null) return;
      onSourceLoaded?.call(selected);
      audioInfo.value = {...audioInfo.value, 'stage': 'ready'};
      final fallback = selected.compatibilitySource;
      if (fallback != null) {
        // Some assets become ready before the first compressed frame is decoded.
        // Keep the same one-shot fallback available for that late format error.
        _compatibilityRecovery = (error) async {
          if (!isAudioFormatFailure(fallback, error.code) ||
              sourceEpoch != _sourceEpoch ||
              !(isCurrent?.call() ?? true)) {
            return false;
          }
          _compatibilityRecovery = null;
          _recoveringCompatibility = true;
          final position = player.position;
          try {
            await player.pause();
            if (sourceEpoch != _sourceEpoch || !(isCurrent?.call() ?? true)) {
              return true;
            }
            audioInfo.value = {
              ...fallback.audioInfo,
              'stage': 'preparing',
              'compatibilityReason': error.code,
            };
            await player.setAudioSource(
              AudioSource.uri(
                Uri.parse(fallback.url),
                headers: fallback.headers,
              ),
              initialPosition: position,
            );
            if (sourceEpoch != _sourceEpoch || !(isCurrent?.call() ?? true)) {
              return true;
            }
            onSourceLoaded?.call(fallback);
            audioInfo.value = {...audioInfo.value, 'stage': 'ready'};
            if ((shouldPlay?.call() ?? autoPlay) && !_videoSuspended) {
              unawaited(player.play().catchError((Object _) {}));
            }
            return true;
          } catch (_) {
            if (sourceEpoch != _sourceEpoch || !(isCurrent?.call() ?? true)) {
              return true;
            }
            audioInfo.value = {...audioInfo.value, 'stage': 'failed'};
            return false;
          } finally {
            if (sourceEpoch == _sourceEpoch) _recoveringCompatibility = false;
          }
        };
      }
    } catch (_) {
      if (isCurrent?.call() ?? true) {
        audioInfo.value = {...audioInfo.value, 'stage': 'failed'};
      }
      rethrow;
    } finally {
      if (preparedLease != _playbackLease) {
        await _releasePlaybackLease(preparedLease);
      }
      _loadingSource = false;
    }
    if (isCurrent != null && !isCurrent()) return;
    // just_audio 的 play() Future 会到暂停/停止/播完才结束。播放命令必须在
    // 已发给平台后立即返回，否则搜索页 loading、历史记录和持久化都会一直
    // 等到整首歌结束。运行期错误由 PlayerService 的 errorStream 订阅呈现。
    metadataTrack.value = track;
    if ((shouldPlay?.call() ?? autoPlay) && !_videoSuspended) {
      unawaited(player.play().catchError((Object _) {}));
    }
  }

  @override
  Future<void> play() async {
    if (SleepTimerService.instance.busy) return;
    if (_videoSuspended) {
      await _video?.play();
      return;
    }
    if (onPlayRequested != null) {
      await onPlayRequested!();
    } else {
      await player.play();
    }
  }

  @override
  Future<void> pause() async {
    AppLog.instance.record(
      'Pause command received',
      category: 'playback',
      tag: 'MediaTransport',
      detail: 'video=$_videoSuspended; playing=${player.playing}',
    );
    if (_videoSuspended && _video != null) {
      await _video!.pauseForInterruption();
      return;
    }
    onPauseRequested?.call();
    await player.pause();
    await onPersist?.call();
  }

  @override
  Future<void> stop({bool includeVideo = false}) async {
    if (_videoSuspended && !includeVideo) {
      await _video?.pauseForInterruption();
      await _video?.seek(Duration.zero);
      return;
    }
    final stopped = onStopRequested?.call();
    if (includeVideo) await _video?.pauseForInterruption();
    _sourceEpoch++;
    _invalidateSeek();
    _compatibilityRecovery = null;
    _recoveringCompatibility = false;
    await player.stop();
    await stopped;
    await onPersist?.call();
    await super.stop();
  }

  @override
  Future<void> seek(Duration position) async {
    if (_videoSuspended) {
      await _video?.seek(position);
      return;
    }
    if (_selectionPending) return;
    if (_playerClosed) return;
    onBeforeSeek?.call();
    final revision = ++_seekRevision;
    final sourceEpoch = _sourceEpoch;
    seekState.value = (position: position, pending: true);
    try {
      await player.seek(position);
    } finally {
      // Old native completions must not move a newer seek or another source.
      // Reconcile failures too, so an optimistic lyric time cannot stay stuck.
      if (!_playerClosed &&
          revision == _seekRevision &&
          sourceEpoch == _sourceEpoch) {
        seekState.value = (position: player.position, pending: false);
      }
    }
    if (_playerClosed ||
        revision != _seekRevision ||
        sourceEpoch != _sourceEpoch) {
      return;
    }
    await onPersist?.call();
  }

  @override
  Future<void> skipToNext() async {
    if (!_videoSuspended) onSkipNext?.call();
  }

  @override
  Future<void> skipToPrevious() async {
    if (!_videoSuspended) onSkipPrevious?.call();
  }
}

enum TrackTapBehavior { playList, playSingle }

/// 全局播放门面 + 队列编排。
class PlayerService {
  PlayerService._(
    this.handler,
    this._resolver, {
    this.prepareLocalPlayback,
    this.persistenceKey = PlaybackStatePersistence.prefsKey,
    this.localOnlyRestore = false,
    this.workspaceQueues = false,
    this.workspace,
    Stream<IosAudioRouteChange>? audioRouteEvents,
    Stream<AudioInterruptionEvent>? audioInterruptionEvents,
  }) {
    _workspaceEpoch = workspace?.snapshot?.epoch;
    workspace?.addPlaybackBoundary(_workspaceChanged);
    // 播完自动接续（completed 是 just_audio 的可靠结束语义）。
    handler.player.processingStateStream.listen((state) {
      if (state == ProcessingState.completed) _onTrackEnded();
    });
    playbackError.addListener(() {
      final error = playbackError.value;
      if (error != null) {
        AppLog.instance.record(
          error,
          level: 'ERROR',
          category: 'playback',
          tag: 'Player',
        );
      }
    });
    handler.player.errorStream.listen((error) async {
      if (_pendingPlaybackToken != null || _needsSelectedSource) {
        // A ready item can reject its first frame before the selection's load
        // future finishes. Recovery itself checks source identity/generation.
        await handler.recoverAudioCompatibility(error);
        return;
      }
      final failedToken = _playToken;
      if (await handler.recoverAudioCompatibility(error) ||
          failedToken != _playToken) {
        return;
      }
      unawaited(_recordNativeAudioFailure(failedToken));
      if (_scheduleLiveReconnect()) return;
      if (_liveSource != null) {
        _needsSelectedSource = true;
        _setDesiredPlaying(false);
      }
      playbackError.value = error.message ?? error.toString();
      if (workspace != null && _selectedTrack?.isLocal == false) {
        unawaited(stop().catchError(_onAudioSessionError));
      }
    });
    handler.player.positionStream.listen(_onStatsPosition);
    handler.player.playingStream.listen(_onStatsPlayingChanged);
    // iOS uses native before/after output snapshots, including first disconnect.
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      (audioRouteEvents ?? IosAudioRoute.events).listen(
        (event) => unawaited(
          _routePolicy.handle(event).catchError(_onAudioSessionError),
        ),
        onError: _onAudioSessionError,
      );
    }
    AudioSession.instance.then((session) {
      if (defaultTargetPlatform != TargetPlatform.iOS) {
        session.becomingNoisyEventStream.listen((_) {
          handler.pause();
        });
      }
      final interruptions =
          audioInterruptionEvents ?? session.interruptionEventStream;
      interruptions.listen((event) {
        // MV owns new interruptions, but a music interruption that began before
        // opening MV still needs its end event to clear the active state.
        if (_videoActive && event.begin) return;
        unawaited(
          _interruptionPolicy.handle(event).catchError(_onAudioSessionError),
        );
      });
    });
    handler.onSkipNext = () => next();
    handler.onSkipPrevious = () => previous();
    handler.onBeforeSeek = _onBeforeStatsSeek;
    _persistence = PlaybackStatePersistence(
      write: (encoded) async {
        final prefs = await SharedPreferences.getInstance();
        final envelope = jsonDecode(encoded) as Map;
        for (final write in envelope['writes'] as List) {
          final key = write['key'] as String;
          if (key != PlaybackStatePersistence.localPrefsKey &&
              key != PlaybackStatePersistence.prefsKey &&
              key != PlaybackStatePersistence.queueOwnerPrefsKey &&
              key != PlaybackStatePersistence.progressPrefsKey &&
              key != PlaybackStatePersistence.localProgressPrefsKey) {
            throw StateError('invalid_workspace_queue_storage');
          }
          if (!await prefs.setString(key, write['encoded'] as String)) {
            throw StateError('workspace_queue_not_saved');
          }
        }
        RustBridge.instance.playbackQueue({
          'command': workspaceQueues
              ? 'workspacePersistAck'
              : 'queuePersistAck',
          if (workspaceQueues) 'checkpoints': envelope['checkpoints'],
          if (!workspaceQueues) 'checkpoint': envelope['checkpoint'],
        });
      },
      snapshot: _persistenceSnapshot,
      playingStream: handler.player.playingStream,
    );
    handler.onPersist = _persist;
    RustBridge.instance.identityMigrationGuard = _guardIdentityMigration;
    RustBridge.instance.migratedProviderIdentities.addListener(
      _pluginIdentitiesMigrated,
    );
    handler.onPlayRequested = _requestPlay;
    handler.onPauseRequested = () {
      _interruptionPolicy.userPaused();
      _setDesiredPlaying(false);
    };
    handler.onStopRequested = () {
      _interruptionPolicy.userStopped();
      _invalidatePlayback();
      return _workspaceRefresh;
    };
    handler.player.playingStream.listen((_) => _playingChanges.add(isPlaying));
    handler.onToggleFavorite = _toggleNotificationFavorite;
    handler.onSetFavorite = (value) => _toggleNotificationFavorite(value);
    handler.onSetRepeatMode = (mode) => _applyQueueAction(
      _queueCommand('repeat', {
        'mode': switch (mode) {
          AudioServiceRepeatMode.one => 'one',
          AudioServiceRepeatMode.all => 'all',
          _ => 'off',
        },
      }),
    );
    handler.onSetShuffleMode = (mode) => _applyQueueAction(
      _queueCommand('shuffle', {
        'enabled': mode == AudioServiceShuffleMode.all,
      }),
    );
    handler.onSetOriginMode = (mode) =>
        _applyQueueAction(_queueCommand('originMode', {'mode': mode}));
    handler.onSkipToIndex = playAt;
    currentTrack.addListener(_refreshNotificationFavorite);
    currentTrack.addListener(() {
      final track = currentTrack.value;
      unawaited(
        FlowingBackground.preload(
          track == null ? null : artworkUrlForTrack(track),
        ),
      );
    });
    LibraryService.instance.favoritesRevision.addListener(
      _refreshNotificationFavorite,
    );
  }

  int _favoriteRevision = 0;
  bool _favoriteBusy = false;

  Future<void> _refreshNotificationFavorite() async {
    final revision = ++_favoriteRevision;
    final track = currentTrack.value;
    handler.setFavorite(false);
    if (track == null) return;
    try {
      final favorite = await LibraryService.instance.isFavorite(track);
      if (revision == _favoriteRevision) handler.setFavorite(favorite);
    } catch (error) {
      AppLog.instance.record(
        'System favorite state read failed',
        category: 'playback',
        tag: 'MediaFavorite',
        level: 'WARN',
        error: error,
      );
    }
  }

  Future<void> _toggleNotificationFavorite([bool? desired]) async {
    final track = currentTrack.value;
    AppLog.instance.record(
      'System favorite request',
      category: 'playback',
      tag: 'MediaFavorite',
      detail:
          'track=${track != null}; local=${track?.isLocal}; busy=$_favoriteBusy; target=$desired',
    );
    if (track == null || _favoriteBusy) return;
    _favoriteBusy = true;
    try {
      final library = LibraryService.instance;
      if (desired == null || await library.isFavorite(track) != desired) {
        await library.toggleFavorite(track);
      }
      await _refreshNotificationFavorite();
      AppLog.instance.record(
        'System favorite request completed',
        category: 'playback',
        tag: 'MediaFavorite',
        detail: 'favorite=${await library.isFavorite(track)}',
      );
    } catch (error) {
      AppLog.instance.record(
        'System favorite request failed',
        category: 'playback',
        tag: 'MediaFavorite',
        level: 'ERROR',
        error: error,
      );
      playbackError.value = tr("收藏失败：{0}", [error]);
    } finally {
      _favoriteBusy = false;
    }
  }

  final BakaAudioHandler handler;
  final QualityResolver _resolver;
  late final AudioInterruptionPolicy _interruptionPolicy =
      AudioInterruptionPolicy(
        () => isPlaying,
        _pauseForInterruption,
        _resumeAfterInterruption,
      );
  late final AudioRoutePolicy _routePolicy = AudioRoutePolicy(
    pause: () => _videoActive ? Future<void>.value() : handler.pause(),
    cancelAutomaticResume: () {
      _routeRevision++;
      _interruptionPolicy.userPaused();
    },
  );
  int _routeRevision = 0;

  Future<void> _recordNativeAudioFailure(int token) async {
    if (defaultTargetPlatform != TargetPlatform.iOS) return;
    try {
      final native = await handler.player.audioDiagnostics();
      if (token != _playToken || native.isEmpty || native['failure'] == null) {
        return;
      }
      AppLog.instance.record(
        'Native audio playback failed',
        level: 'ERROR',
        category: 'playback',
        tag: 'NativeAudio',
        detail: jsonEncode(native),
      );
    } catch (_) {
      // Observations must never replace the actual playback error or retry.
    }
  }

  void _onAudioSessionError(Object error) {
    playbackError.value = error.toString();
  }

  Future<void> _pauseForInterruption() {
    // Cancel autoplay of a source still resolving without discarding the
    // interruption policy's saved intent. User pause uses handler.pause instead.
    _setDesiredPlaying(false);
    return handler.player.pause();
  }

  Future<void> _resumeAfterInterruption() async {
    if (_videoActive) return;
    // just_audio play() completes at the END of playback, not command dispatch.
    // Waiting for it would block all subsequent interruption events.
    unawaited(handler.play().catchError(_onAudioSessionError));
  }

  static PlayerService? _instance;

  /// 播放队列与索引。_order 是播放顺序（队列下标的排列），随机模式时
  /// 与队列顺序不同；_orderPos 是 _order 里「当前」的位置。
  // Replace on membership/artwork changes; index-only snapshots retain this
  // immutable list so previous UI snapshots remain stable without recopying it.
  List<Track> _queue = const [];
  int _queueIndex = -1;
  int? _automaticNextIndex;
  int? _nativePlayToken;
  int get lyricPlaybackToken => RustBridge.instance.currentPlaybackRequest();
  Future<void> _sourceTail = Future<void>.value();

  BakaLoopMode _loopMode = BakaLoopMode.off;
  bool _shuffle = false;

  /// 防止并发解析互相踩（快速连点、auto-advance 与手动切歌竞态）。
  int _playToken = 0;
  int? _pendingPlaybackToken;
  bool _desiredPlaying = false;
  bool _needsSelectedSource = true;
  MediaSource? _liveSource;
  Timer? _liveReconnectTimer;
  int _liveReconnectAttempts = 0;
  Duration _liveStablePosition = Duration.zero;
  final _playingChanges = StreamController<bool>.broadcast();

  void _setDesiredPlaying(bool value) {
    if (!value) {
      _liveReconnectTimer?.cancel();
      _liveReconnectTimer = null;
    }
    _desiredPlaying = value;
    _publishPlaybackIntent();
  }

  void _publishPlaybackIntent() {
    handler.setSelectionState(
      pending: _pendingPlaybackToken != null || _liveReconnectTimer != null,
      playing: _desiredPlaying,
    );
    _playingChanges.add(isPlaying);
  }

  void _invalidatePlayback() {
    ++_playToken;
    _pendingPlaybackToken = null;
    localArtworkPending.value = false;
    _needsSelectedSource = true;
    _setDesiredPlaying(false);
    _beginNativeSelection();
    _finishListeningSession();
  }

  final WorkspaceService? workspace;
  String? _workspaceEpoch;
  Future<void> _workspaceRefresh = Future<void>.value();
  Future<void> _workspacePause = Future<void>.value();

  bool get _remotePlaybackAllowed =>
      workspace == null ||
      (workspace!.operational && workspace!.snapshot!.networkAllowed);

  Track? get _selectedTrack => _queueIndex >= 0 && _queueIndex < _queue.length
      ? _queue[_queueIndex]
      : currentTrack.value;

  bool get continuingCurrentInLocal {
    final policy = workspace;
    final lease = policy?.snapshot?.currentStream;
    final track = _selectedTrack;
    return policy != null &&
        policy.operational &&
        policy.snapshot!.activeMode == WorkspaceMode.local &&
        lease != null &&
        track != null &&
        !track.isLocal &&
        !_needsSelectedSource &&
        _pendingPlaybackToken == null &&
        lease.playbackSession == _nativePlayToken?.toString() &&
        lease.providerId == track.providerId &&
        lease.trackId == track.id;
  }

  /// Identity for a native-installed remote source; never exposes its permit.
  String? get continuablePlaybackSession =>
      workspace?.operational == true &&
          isPlaying &&
          !_videoActive &&
          _selectedTrack?.isLocal == false &&
          !_needsSelectedSource &&
          _pendingPlaybackToken == null
      ? _nativePlayToken?.toString()
      : null;

  /// The native owner selects the installed chain; callers never supply a permit.
  Future<void> continueCurrentInLocalWorkspace() async {
    if (continuingCurrentInLocal) return;
    final session = continuablePlaybackSession;
    if (session == null) {
      throw StateError('playback_current_stream_unavailable');
    }
    await workspace!.continueCurrent(session);
  }

  int _beginNativeSelection() {
    final hadLease = workspace?.snapshot?.currentStream != null;
    final token = RustBridge.instance.beginPlaybackRequest();
    _nativePlayToken = null;
    if (hadLease && workspace!.operational) {
      _workspaceRefresh = workspace!.refresh();
      // Most callers await this at their next boundary. Keep synchronous stop
      // callbacks safe too, while preserving the original Future's failure.
      unawaited(_workspaceRefresh.catchError(_onAudioSessionError));
    }
    return token;
  }

  Future<void> _workspaceChanged() {
    final epoch = workspace?.snapshot?.epoch;
    final changed = epoch != _workspaceEpoch || !_remotePlaybackAllowed;
    _workspaceEpoch = epoch;
    final track = _selectedTrack;
    if (continuingCurrentInLocal) return _workspacePause;
    if (!changed || track == null || track.isLocal) return _workspacePause;
    final savedPosition = position;
    // This executes before yielding to the platform pause. Late provider/load
    // callbacks cannot install or start a source from the previous workspace.
    _invalidatePlayback();
    _nativePlayToken = null;
    _resumePositionMs = savedPosition;
    _workspacePause = _workspacePause.then((_) async {
      await _silenceForSelection();
      await _persist();
    });
    return _workspacePause;
  }

  Future<void> _requestPlay() async {
    if (SleepTimerService.instance.busy) return;
    final token = _playToken;
    await _workspacePause;
    if (token != _playToken || SleepTimerService.instance.busy) return;
    if (_selectedTrack?.isLocal == false &&
        !_remotePlaybackAllowed &&
        !continuingCurrentInLocal) {
      _setDesiredPlaying(false);
      return;
    }
    if (_pendingPlaybackToken != null) {
      _setDesiredPlaying(true);
      return; // Never resume an old installed source while selecting another.
    }
    if (currentTrack.value == null) return;
    if (_needsSelectedSource ||
        handler.player.processingState == ProcessingState.idle) {
      await _playCurrent(seekTo: _resumePositionMs);
    } else {
      await handler.player.play();
    }
  }

  Future<void> _silenceForSelection() => Future.wait<void>([
    handler.player.pause().timeout(BakaAudioHandler._controlTimeout),
    handler.cancelPendingLoad(),
  ]);
  bool _videoActive = false;

  /// The returned release function is idempotent and owns only this music state.
  Future<Future<void> Function(bool resume)> suspendForVideo() async {
    if (_videoActive) throw StateError('MV is already open');
    _videoActive = true;
    final wasPlaying = isPlaying;
    final track = currentTrack.value;
    final token = _playToken;
    final routeRevision = _routeRevision;
    handler.setVideoSuspended(true);
    try {
      await handler.pause();
    } catch (_) {
      _videoActive = false;
      handler.setVideoSuspended(false);
      rethrow;
    }
    var released = false;
    return (bool resume) async {
      if (released) return;
      released = true;
      _videoActive = false;
      handler.setVideoSuspended(false);
      if (resume &&
          wasPlaying &&
          routeRevision == _routeRevision &&
          token == _playToken &&
          currentTrack.value == track) {
        unawaited(
          handler.play().catchError((Object error) {
            playbackError.value = error.toString();
          }),
        );
      }
    };
  }

  Duration? _resumePositionMs;
  bool _restored = false;
  late final PlaybackStatePersistence _persistence;

  /// 当前听歌统计会话。position 只累计正常向前推进的小差值；seek 会显式
  /// 跳过下一次位置事件。每累计 15 秒落库一次，避免进程被回收时丢整段时长。
  Future<void> _statsWriteTail = Future<void>.value();
  bool _migratingPluginIdentities = false;

  Future<void> _guardIdentityMigration(Future<void> Function() action) async {
    _finishListeningSession();
    _migratingPluginIdentities = true;
    try {
      await _persistence.flush();
      await _statsWriteTail;
      await action();
    } finally {
      _migratingPluginIdentities = false;
      final track = currentTrack.value;
      if (track != null) _beginListeningSession(track);
      await _persist();
    }
  }

  void _pluginIdentitiesMigrated() {
    final aliases = RustBridge.instance.migratedProviderIdentities.value;
    // Native queues were converted in place, including inactive workspace drafts.
    _queueCommand('snapshot');
    Track? updated(Track? track) {
      if (track == null || !aliases.containsKey(track.providerId)) return track;
      return Track.fromJson({
        ...track.toPluginJson(),
        'providerId': aliases[track.providerId]!,
      }, providerId: aliases[track.providerId]!);
    }

    currentTrack.value = updated(currentTrack.value);
    resolvedTrack.value = updated(resolvedTrack.value);
    handler.metadataTrack.value = updated(handler.metadataTrack.value);
    LibraryService.notifyPluginIdentitiesMigrated();
  }

  // ---- UI 绑定点 ----
  final ValueNotifier<Track?> currentTrack = ValueNotifier(null);
  final ValueNotifier<bool> localArtworkPending = ValueNotifier(false);

  /// Increments when the lyric source for any queued track changes.
  /// Lyric views listen separately because the track identity stays the same.
  final ValueNotifier<int> lyricSourceRevision = ValueNotifier(0);

  /// Provider metadata for the actual source, separate from library identity.
  final ValueNotifier<Track?> resolvedTrack = ValueNotifier(null);
  final ValueNotifier<BakaLoopMode> loopModeNotifier = ValueNotifier(
    BakaLoopMode.off,
  );
  final ValueNotifier<bool> shuffleNotifier = ValueNotifier(false);
  final ValueNotifier<bool> autoPlayOnStartupNotifier = ValueNotifier(false);
  static const autoPlayOnStartupKey = 'playback.autoPlayOnStartup';
  static const trackTapBehaviorKey = 'playback.trackTapBehavior';
  final trackTapBehaviorNotifier = ValueNotifier(TrackTapBehavior.playList);
  final ValueNotifier<String?> playbackError = ValueNotifier(null);
  final activeQualityNotifier = ValueNotifier<String?>(null);

  /// Last successfully loaded remote quality for the selected queue identity.
  /// Restoring this presentation value never prepares an audio source.
  final lastPlayedQualityNotifier = ValueNotifier<String?>(null);

  final ValueNotifier<String> preferredQualityNotifier = ValueNotifier(
    QualityResolver.defaultPreferredQuality,
  );
  final ValueNotifier<PlayerQueueSnapshot> queueNotifier = ValueNotifier(
    const PlayerQueueSnapshot(),
  );

  /// Lazily opens the platform library for a local playback request.
  /// The application owner deduplicates concurrent opens and permits retries.
  final Future<void> Function()? prepareLocalPlayback;
  final String persistenceKey;

  /// Ask Rust to reject saved queues containing non-local or unstable identities.
  final bool localOnlyRestore;
  final bool workspaceQueues;
  bool _startupAutoplayPending = false;
  Duration? _queueResumePosition;
  WorkspaceMode? _queueWorkspace;
  QueueInsertionResult _insertion = const QueueInsertionResult();

  static void init(
    BakaAudioHandler handler,
    RustBridge bridge, {
    QualityResolver? resolver,
    String persistenceKey = PlaybackStatePersistence.prefsKey,
    bool localOnlyRestore = false,
    bool workspaceQueues = false,
    WorkspaceService? workspace,
    Future<void> Function()? prepareLocalPlayback,
    Stream<IosAudioRouteChange>? audioRouteEvents,
    Stream<AudioInterruptionEvent>? audioInterruptionEvents,
  }) {
    if (_instance != null) return;
    if (workspaceQueues && workspace == null) {
      throw StateError('workspace_queue_policy_required');
    }
    _instance = PlayerService._(
      handler,
      resolver ?? QualityResolver(bridge),
      prepareLocalPlayback: prepareLocalPlayback,
      persistenceKey: persistenceKey,
      localOnlyRestore: localOnlyRestore,
      workspaceQueues: workspaceQueues,
      workspace: workspace,
      audioRouteEvents: audioRouteEvents,
      audioInterruptionEvents: audioInterruptionEvents,
    );
    AppLocale.instance.addListener(handler.refreshLocalizedControls);
    SleepTimerService.instance.onElapsed = _instance!._stopForSleep;
  }

  static PlayerService get instance {
    final service = _instance;
    if (service == null) {
      throw StateError('PlayerService.init() has not been called');
    }
    return service;
  }

  /// Bind/unbind the explicitly opened local library. Queue URIs are resolved
  /// anew at playback; changing workspace does not touch the installed source.
  void setLocalMediaResolver(LocalMediaResolver? resolver) {
    final changed = !identical(_resolver.localResolver, resolver);
    _resolver.localResolver = resolver;
    LibraryService.bindLocalLibrary(resolver?.library);
    RustBridge.instance.localLyricLoader = resolver?.resolveLyrics;
    if (changed) {
      if (currentTrack.value?.isLocal == true) lyricSourceRevision.value++;
      unawaited(_restoreLocalPresentation());
    }
  }

  // Restore presentation independently of audio admission. The library may be
  // bound before or after the saved queue; never resolve/load a source here.
  Future<void> _restoreLocalPresentation() async {
    final track = currentTrack.value;
    final resolver = _resolver.localResolver;
    final assetId = track?.raw['assetId'];
    if (track == null ||
        !track.isLocal ||
        resolver == null ||
        assetId is! String ||
        assetId.isEmpty ||
        !_needsSelectedSource ||
        _pendingPlaybackToken != null) {
      return;
    }
    final token = _playToken;
    bool isCurrent() =>
        token == _playToken &&
        identical(resolver, _resolver.localResolver) &&
        identical(track, currentTrack.value) &&
        _needsSelectedSource &&
        _pendingPlaybackToken == null;
    try {
      final asset = await resolver.library.asset(assetId);
      if (!isCurrent() ||
          asset.id != assetId ||
          asset.trackId != track.id ||
          !asset.available) {
        return;
      }
      LocalAudioMetadata? metadata;
      try {
        metadata = await resolver.library.resolveMetadata(assetId);
      } catch (_) {
        // Retain saved tags when an original cannot currently be inspected.
      }
      if (!isCurrent()) return;
      var artwork = track.artwork;
      try {
        artwork = await resolver.library.resolveArtwork(assetId);
      } catch (_) {
        // An unavailable cover must not discard successfully restored tags.
      }
      if (!isCurrent()) return;
      currentTrack.value = Track.fromJson({
        ...track.toPluginJson(),
        if (metadata?.status == 'parsed') ...{
          'title': metadata!.title ?? track.title,
          'artists': metadata.artists,
          'album': metadata.album ?? track.album,
          'localQuality': metadata.quality,
          if (metadata.durationMs != null)
            'duration': metadata.durationMs! / 1000,
        },
        'artwork': artwork,
      }, providerId: track.providerId);
    } catch (_) {
      // Missing art or unavailable original files do not block silent restore.
    }
  }

  // ---- 队列操作 ----

  final lyricOffsetMs = ValueNotifier<int>(0);

  int lyricOffsetFor(Track track) =>
      RustBridge.instance.playbackQueue({
            'command': 'lyricOffsetGet',
            'providerId': track.providerId,
            'kind': 'music',
            'id': track.id,
          })['offsetMs']
          as int;

  Future<void> setLyricOffset(Track track, int offsetMs) async {
    _queueCommand('lyricOffset', {
      'providerId': track.providerId,
      'kind': 'music',
      'id': track.id,
      'offsetMs': offsetMs,
    });
    await _persist();
  }

  Future<void> updateLyricSource(Track track, Track? source) async {
    _queueCommand('lyricSource', {
      'providerId': track.providerId,
      'kind': 'music',
      'id': track.id,
      'source': source == null ? null : _nativeTrack(source),
    });
    lyricSourceRevision.value++;
    final current = currentTrack.value;
    if (current?.providerId == track.providerId && current?.id == track.id) {
      final resolved = resolvedTrack.value ?? current!;
      resolvedTrack.value = Track.fromJson(
        resolved.toPluginJson(),
        providerId: resolved.providerId,
      );
    }
    await _persist();
  }

  Future<void> updateArtwork(
    Track track,
    String? url, {
    bool reset = false,
  }) async {
    _queueCommand(reset ? 'artworkReset' : 'artwork', {
      'providerId': track.providerId,
      'kind': 'music',
      'id': track.id,
      'artwork': url,
    });
    if (_queueIndex >= 0 && _queueIndex < _queue.length) {
      currentTrack.value = _queue[_queueIndex];
      final item = _videoActive
          ? handler._musicMediaItem
          : handler.mediaItem.value;
      final current = currentTrack.value!;
      if (item != null &&
          current.providerId == track.providerId &&
          current.id == track.id) {
        handler.publishMusicMediaItem(
          item.copyWith(artUri: _artworkUri(current)),
        );
      }
    }
    await _persist();
  }

  Future<void> playById(String pluginId, String input) async {
    final bridge = RustBridge.instance;
    var token = ++_playToken;
    _pendingPlaybackToken = token;
    localArtworkPending.value = false;
    _needsSelectedSource = true;
    _setDesiredPlaying(true);
    _beginNativeSelection();
    try {
      await _silenceForSelection();
      if (token != _playToken) return;
      final result =
          (await bridge
                      .callEntry(pluginId, '__playById', [
                        input,
                        [
                          for (final track in _queue)
                            {
                              ...track.toPluginJson(),
                              'providerId': track.providerId,
                              'kind': 'music',
                            },
                        ],
                      ])
                      .timeout(const Duration(seconds: 30))
                  as Map)
              .cast<String, dynamic>();
      if (token != _playToken) return;
      final track = Track.fromJson(
        (result['track'] as Map).cast<String, dynamic>(),
        providerId: pluginId,
      );
      _queueCommand('selectTrack', {'track': _nativeTrack(track)});
      // Carry pause/resume intent through the ID lookup into source resolution.
      final playback = _playCurrent(autoPlay: _desiredPlaying);
      token = _playToken;
      await playback;
      if (token == _playToken && playbackError.value != null) {
        throw StateError(playbackError.value!);
      }
    } catch (error) {
      if (token != _playToken) return;
      _setDesiredPlaying(false);
      playbackError.value = error.toString();
      rethrow;
    } finally {
      if (_pendingPlaybackToken == token) {
        _pendingPlaybackToken = null;
        _publishPlaybackIntent();
      }
    }
  }

  /// A song-row tap respects the preference; explicit play-all bypasses it.
  /// Queue mutations and playback selection still run through the Rust queue.
  Future<void> playFromList(List<Track> tracks, {int startIndex = 0}) async {
    if (tracks.isEmpty) return;
    final index = startIndex.clamp(0, tracks.length - 1);
    if (trackTapBehaviorNotifier.value == TrackTapBehavior.playList) {
      await playQueue(tracks, startIndex: index);
      return;
    }
    await _applyQueueAction(
      _queueCommand('selectTrack', {'track': _nativeTrack(tracks[index])}),
    );
  }

  Future<void> setTrackTapBehavior(TrackTapBehavior behavior) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(trackTapBehaviorKey, behavior.name)) {
      throw StateError('Failed to persist track tap behavior');
    }
    trackTapBehaviorNotifier.value = behavior;
  }

  /// 用一份列表替换整个队列并从 [startIndex] 播，不受点歌偏好影响。
  Future<void> playQueue(List<Track> tracks, {int startIndex = 0}) async {
    if (tracks.isEmpty) return;
    await _applyQueueAction(
      _queueCommand('replace', {
        'tracks': tracks.map(_nativeTrack).toList(),
        'index': startIndex.clamp(0, tracks.length - 1),
      }),
    );
  }

  /// Explicitly adopt a saved draft. A workspace view switch never calls this.
  Future<void> playWorkspaceDraft(
    WorkspaceMode mode, {
    int? index,
    Track? expectedTrack,
  }) async {
    if (!workspaceQueues) throw StateError('workspace_queues_not_enabled');
    await _applyQueueAction(
      _queueCommand('workspaceActivate', {
        'workspace': mode.name,
        'index': ?index,
        if (expectedTrack != null) 'expectedTrack': _nativeTrack(expectedTrack),
      }),
    );
  }

  /// A saved queue keeps the shared dock reachable without adopting playback.
  /// Never expose an online draft before the user has enabled online music.
  bool hasSavedQueue(WorkspaceMode mode) {
    if (mode == WorkspaceMode.online &&
        workspace != null &&
        workspace!.snapshot?.onlineUnlocked != true) {
      return false;
    }
    return workspaceQueues
        ? workspaceDraft(mode).tracks.isNotEmpty
        : queueNotifier.value.tracks.isNotEmpty;
  }

  PlayerQueueSnapshot workspaceDraft(WorkspaceMode mode) {
    if (!workspaceQueues) throw StateError('workspace_queues_not_enabled');
    final state = RustBridge.instance.playbackQueue({
      'command': 'workspaceDraft',
      'workspace': mode.name,
    });
    return PlayerQueueSnapshot(
      tracks: [
        for (final item in state['tracks'] as List)
          Track.fromSnapshot((item as Map).cast<String, dynamic>()),
      ],
      currentIndex: state['index'] as int,
      workspace: mode,
    );
  }

  /// 下一首播放：排到当前曲目之后，不打断播放；空队列则直接开始播放。
  Future<QueueInsertionResult> insertNext(Track track) async {
    final action = _queueCommand('insert', {'track': _nativeTrack(track)});
    final result = _insertion;
    await _applyQueueAction(action);
    return result;
  }

  Future<void> removeAt(
    int queueIndex, {
    WorkspaceMode? workspace,
    Track? expectedTrack,
  }) async {
    final tracks = workspace == null
        ? _queue
        : workspaceDraft(workspace).tracks;
    if (queueIndex < 0 || queueIndex >= tracks.length) return;
    await _applyQueueAction(
      _queueCommand('remove', {
        'index': queueIndex,
        if (workspace != null) 'workspace': workspace.name,
        if (expectedTrack != null) 'expectedTrack': _nativeTrack(expectedTrack),
      }),
    );
  }

  /// 从队列页点选指定曲目。
  Future<void> playAt(int queueIndex) => _playAt(queueIndex);

  /// 将 [oldIndex] 的曲目移动到移除后的 [newIndex]。
  Future<void> reorder(
    int oldIndex,
    int newIndex, {
    WorkspaceMode? workspace,
    Track? expectedTrack,
  }) async {
    final tracks = workspace == null
        ? _queue
        : workspaceDraft(workspace).tracks;
    if (oldIndex < 0 || oldIndex >= tracks.length) return;
    if (newIndex < 0 || newIndex >= tracks.length || oldIndex == newIndex) {
      return;
    }
    await _applyQueueAction(
      _queueCommand('move', {
        'index': oldIndex,
        'to': newIndex,
        if (workspace != null) 'workspace': workspace.name,
        if (expectedTrack != null) 'expectedTrack': _nativeTrack(expectedTrack),
      }),
    );
  }

  Future<void> clearQueue({WorkspaceMode? workspace}) async {
    if (workspace != null && !workspaceQueues) {
      throw StateError('workspace_queues_not_enabled');
    }
    await _applyQueueAction(
      _queueCommand('clear', {
        if (workspace != null) 'workspace': workspace.name,
      }),
    );
  }

  /// 随机开关。开启时保持当前曲不动，打乱其余的播放顺序。
  Future<void> toggleShuffle() async {
    await _applyQueueAction(_queueCommand('shuffle'));
  }

  Future<void> cycleLoopMode() async {
    await _applyQueueAction(_queueCommand('repeat'));
  }

  /// Sequential, repeat all, repeat one, then shuffle; native commits both flags.
  Future<void> cyclePlaybackMode() async {
    await _applyQueueAction(_queueCommand('playMode'));
  }

  BakaLoopMode get loopMode => _loopMode;
  bool get shuffle => _shuffle;

  /// 偏好音质（设置页读写）。
  String get preferredQuality => _resolver.preferredQuality;
  Future<void> setAutoPlayOnStartup(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(autoPlayOnStartupKey, enabled)) {
      throw StateError(tr("启动播放设置保存失败"));
    }
    autoPlayOnStartupNotifier.value = enabled;
  }

  Future<void> setPreferredQuality(String quality) async {
    _resolver.preferredQuality = quality;
    preferredQualityNotifier.value = quality;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('playback.preferredQuality', quality);
    } catch (_) {}
  }

  final _localOriginalMutations = <String, Future<void>>{};

  /// Quiesce original readers while a provider edits its file in place.
  Future<T> withLocalOriginalMutation<T>(
    Track target,
    Future<T> Function() operation,
  ) async {
    final assetId = target.raw['assetId'];
    if (!target.isLocal || assetId is! String) {
      throw StateError('local_media_invalid_identity');
    }
    if (_localOriginalMutations.containsKey(assetId)) {
      throw StateError('local_media_write_in_progress');
    }
    final barrier = Completer<void>();
    _localOriginalMutations[assetId] = barrier.future;
    bool selected() {
      final current = currentTrack.value;
      return current?.providerId == target.providerId &&
          current?.id == target.id &&
          current?.raw['assetId'] == assetId;
    }

    final resumePosition = position;
    final quality = activeQualityNotifier.value;
    int? restoreToken;
    var failed = false;
    try {
      if (selected() && _videoActive) {
        throw StateError('local_media_video_active');
      }
      if (selected()) {
        final wasPlaying = _desiredPlaying;
        final stopping = handler.stop();
        restoreToken = _playToken;
        _pendingPlaybackToken = restoreToken;
        _resumePositionMs = resumePosition;
        _setDesiredPlaying(wasPlaying);
        await stopping;
      }
      return await operation();
    } catch (_) {
      failed = true;
      rethrow;
    } finally {
      _localOriginalMutations.remove(assetId);
      barrier.complete();
      if (restoreToken != null && restoreToken == _playToken && selected()) {
        try {
          await _playCurrent(
            seekTo: _resumePositionMs ?? resumePosition,
            autoPlay: _desiredPlaying,
            preferredQuality: quality,
          );
        } catch (_) {
          if (!failed) rethrow;
        }
      }
    }
  }

  /// Recreate the decoder/sink while retaining selection, position and pause.
  Future<void> reloadAudioEffects() async {
    if (currentTrack.value == null ||
        _queueIndex < 0 ||
        _videoActive ||
        _pendingPlaybackToken != null ||
        continuingCurrentInLocal) {
      return;
    }
    final loading = _playCurrent(
      seekTo: position,
      autoPlay: isPlaying,
      preferredQuality: activeQualityNotifier.value,
    );
    final token = _playToken;
    await loading;
    // Normal selection failures stay in playbackError. Settings activation must
    // also fail its awaited operation so the effect panel can offer a retry.
    if (token == _playToken && playbackError.value != null) {
      throw StateError(playbackError.value!);
    }
  }

  Future<void> switchQuality(
    String quality, {
    Track? track,
    int? expectedPlaybackToken,
  }) async {
    if (!QualityResolver.qualityChoices.containsKey(quality)) {
      throw ArgumentError.value(quality, 'quality');
    }
    final current = currentTrack.value;
    final position = this.position;
    final wasPlaying = isPlaying;
    if (current == null ||
        current.isLocal ||
        (track != null &&
            (track.providerId != current.providerId ||
                track.id != current.id)) ||
        (expectedPlaybackToken != null &&
            expectedPlaybackToken != lyricPlaybackToken) ||
        _queueIndex < 0) {
      return;
    }
    if (track != null) {
      _queueCommand('updateTrack', {'track': _nativeTrack(track)});
    }
    await _playCurrent(
      seekTo: position,
      autoPlay: wasPlaying,
      preferredQuality: quality,
      freshSource: true,
    );
  }

  int get queueLength => _queue.length;
  Track? trackAt(int queueIndex) =>
      queueIndex >= 0 && queueIndex < _queue.length ? _queue[queueIndex] : null;

  // ---- 播放控制 ----

  Future<void> togglePlayPause() async {
    if (isPlaying) {
      await handler.pause();
    } else {
      await handler.play();
    }
  }

  Future<void> next({bool auto = false}) async {
    if (auto && continuingCurrentInLocal) {
      await stop();
      return;
    }
    final next = _automaticNextIndex;
    if (auto &&
        !_remotePlaybackAllowed &&
        next != null &&
        next >= 0 &&
        next < _queue.length &&
        !_queue[next].isLocal) {
      await stop();
      return; // Rust owns nextIndex; retain selection rather than crossing modes.
    }
    await _applyQueueAction(_queueCommand(auto ? 'ended' : 'next'));
  }

  Future<void> previous() async {
    await _applyQueueAction(_queueCommand('previous'));
  }

  Future<void> stop({Duration? resumePosition}) async {
    _resumePositionMs = resumePosition ?? position;
    await handler.stop();
    await _persist();
  }

  Future<void> _stopForSleep() async {
    _resumePositionMs = position;
    await handler.stop(includeVideo: true);
    await _persist();
    try {
      await DesktopLyricService.instance.hideForSleep();
    } finally {
      await BackgroundPlayback.finishForSleep();
    }
  }

  /// 解析当前曲并出声。整个异步过程挂 [_playToken] 下，过期即弃。
  Future<void> _playCurrent({
    Duration? seekTo,
    bool autoPlay = true,
    String? preferredQuality,
    bool reconnectLive = false,
    bool freshSource = false,
  }) async {
    if (SleepTimerService.instance.busy) return;
    _liveReconnectTimer?.cancel();
    _liveReconnectTimer = null;
    if (!reconnectLive) {
      _liveSource = null;
      _liveReconnectAttempts = 0;
    }
    if (autoPlay) unawaited(BackgroundPlayback.requestNotificationPermission());
    final token = ++_playToken;
    _pendingPlaybackToken = token;
    final nativeToken = _beginNativeSelection();
    final track = _queue[_queueIndex];
    final requestQuality =
        preferredQuality ??
        (track.isLocal ? null : lastPlayedQualityNotifier.value);
    var displayTrack = track;
    final previous = currentTrack.value;
    // Silent restore enriches presentation without rewriting the queue seed.
    // Keep its known file tier until this same original finishes resolving.
    if (track.isLocal &&
        previous?.isLocal == true &&
        previous!.id == track.id &&
        track.raw['assetId'] is String &&
        track.raw['assetId'] == previous.raw['assetId'] &&
        track.raw['localQuality'] == null &&
        previous.raw['localQuality'] != null) {
      displayTrack = Track.fromJson({
        ...track.toPluginJson(),
        'localQuality': previous.raw['localQuality'],
      }, providerId: track.providerId);
    }
    localArtworkPending.value = track.isLocal;
    // Pause events can persist immediately: never save the old source position
    // against the queue selection that has already changed.
    _resumePositionMs = seekTo ?? Duration.zero;
    _needsSelectedSource = true;
    _setDesiredPlaying(autoPlay);
    final started = Stopwatch()..start();
    // These events also run in release builds. Never include URLs, headers or
    // plugin payloads; native Resolver events share the same request number.
    Future<T> timed<T>(String stage, Future<T> Function() action) async {
      final timer = Stopwatch()..start();
      var ok = false;
      try {
        final result = await action();
        ok = true;
        return result;
      } finally {
        AppLog.instance.record(
          '播放阶段结束',
          category: 'playback',
          tag: 'PlayerTiming',
          detail:
              'request=$nativeToken; selection=$token; '
              'source=${track.isLocal ? "local" : "online"}; stage=$stage; '
              'ms=${timer.elapsedMilliseconds}; elapsedMs=${started.elapsedMilliseconds}; '
              'ok=$ok; current=${token == _playToken}',
        );
      }
    }

    Future<ResolvedMedia> resolve({bool fresh = false}) => timed(
      fresh ? 'resolveFreshSource' : 'resolveSource',
      () => _resolver.resolveDetailed(
        track,
        preferred: requestQuality,
        token: nativeToken,
        fresh: fresh || freshSource || reconnectLive,
        fallback: !reconnectLive,
        softwareFlac: preferSoftwareFlac,
      ),
    );

    try {
      await _workspacePause;
      if (token != _playToken) return;
      if (!track.isLocal && !_remotePlaybackAllowed) {
        throw StateError('playback_workspace_local_only');
      }
      await _silenceForSelection();
      if (token != _playToken) return;
      unawaited(_persist());
      resolvedTrack.value = null;
      Future<ResolvedMedia>? localResolution;
      if (track.isLocal) {
        try {
          if (_resolver.localResolver == null) {
            await prepareLocalPlayback?.call();
            if (token != _playToken) return;
          }
          final originalMutation =
              _localOriginalMutations[track.raw['assetId']];
          if (originalMutation != null) {
            await originalMutation;
            if (token != _playToken) return;
          }
        } catch (_) {
          if (token == _playToken) currentTrack.value = displayTrack;
          rethrow;
        }
        // Reserve original access before synchronous track listeners can queue
        // optional lyrics on the same serial adapter. Publish without waiting
        // for native preparation, then await this one resolution below.
        localResolution = resolve();
      }
      currentTrack.value = displayTrack;
      // Start lyrics independently, even when the player page is closed.
      unawaited(
        RustBridge.instance
            .getLyric(track, playbackToken: nativeToken)
            .then<void>((_) {}, onError: (Object e, StackTrace st) {}),
      );
      playbackError.value = null;
      activeQualityNotifier.value = null;
      handler.audioInfo.value = const {};
      var sourceLoaded = false;
      var presentationEnriched = false;
      void applyMetadata(Track info) {
        if (token != _playToken ||
            info.providerId != track.providerId ||
            info.id != track.id) {
          return;
        }
        _queueCommand('updateTrack', {'track': _nativeTrack(info)});
        displayTrack = _queue[_queueIndex];
        currentTrack.value = displayTrack;
        if (sourceLoaded) handler.updateTrackMetadata(displayTrack);
        unawaited(_persist());
      }

      // This updates presentation only; source resolution always uses `track`.
      if (!track.isLocal) {
        unawaited(
          RustBridge.instance
              .getMusicInfo(
                track,
                playbackToken: nativeToken,
                cachePolicy: freshSource || reconnectLive
                    ? CachePolicy.refresh
                    : CachePolicy.preferCache,
              )
              .then((info) {
                if (identical(info, track)) return;
                presentationEnriched = true;
                applyMetadata(info);
              })
              .catchError((Object _) {}),
        );
      }
      var resolved = await (localResolution ?? resolve());
      if (token != _playToken) {
        await LocalMediaResolver.releasePlaybackLease(
          resolved.source.playbackLease,
        );
        return;
      }
      if (track.isLocal) {
        displayTrack = resolved.resolvedTrack;
        currentTrack.value = displayTrack;
        localArtworkPending.value = false;
      } else if (!presentationEnriched) {
        applyMetadata(resolved.resolvedTrack);
      }
      playbackError.value = null;
      _finishListeningSession();
      Future<void> load() {
        final next = timed('waitForPreviousLoad', () => _sourceTail).then((
          _,
        ) async {
          if (token != _playToken) {
            await LocalMediaResolver.releasePlaybackLease(
              resolved.source.playbackLease,
            );
            return;
          }
          await timed(
            'loadSource',
            () => handler.playTrack(
              displayTrack,
              resolved.source,
              initialPosition: seekTo,
              autoPlay: autoPlay,
              shouldPlay: () => _desiredPlaying,
              isCurrent: () => token == _playToken,
              onSourceLoaded:
                  !track.isLocal &&
                      workspace != null &&
                      RustBridge.instance.playbackPermitProvider != null
                  ? (source) => RustBridge.instance.acknowledgePlaybackSource(
                      track,
                      source,
                      token: nativeToken,
                    )
                  : null,
            ),
          );
        });
        _sourceTail = next.catchError((Object _) {});
        return next;
      }

      try {
        await load();
      } catch (_) {
        if (token != _playToken) return;
        if (resolved.diagnostics['cacheHit'] != true) rethrow;
        resolved = await resolve(fresh: true);
        if (token != _playToken) {
          await LocalMediaResolver.releasePlaybackLease(
            resolved.source.playbackLease,
          );
          return;
        }
        await load();
      }
      if (token != _playToken) return;
      if (!track.isLocal) {
        _queueCommand('qualityRecord', {
          'track': _nativeTrack(track),
          'quality': resolved.quality,
        });
      }
      AppLog.instance.record(
        '播放源已载入',
        category: 'playback',
        tag: 'Player',
        detail:
            'request=$nativeToken; selection=$token; source=${track.isLocal ? "local" : "online"}; route=${resolved.diagnostics["providerKind"]}; requestedQuality=${resolved.diagnostics["requestedQuality"]}; quality=${resolved.quality}; decoder=${handler.audioInfo.value["decoder"]}; elapsedMs=${started.elapsedMilliseconds}; cache=${resolved.diagnostics["cacheHit"]}; resolveMs=${resolved.diagnostics["elapsedMs"]}',
      );
      sourceLoaded = true;
      _liveSource = resolved.source.isLive ? resolved.source : null;
      _liveStablePosition = handler.player.position;
      _needsSelectedSource = false;
      handler.updateTrackMetadata(displayTrack);
      if (kDebugMode) {
        debugPrint(
          'Playback source loaded: ${started.elapsedMilliseconds}ms; '
          'resolve=${resolved.diagnostics['elapsedMs']}ms; '
          'cache=${resolved.diagnostics['cacheHit']}; '
          'stages=${resolved.diagnostics['timings']}',
        );
      }
      playbackError.value = null;
      activeQualityNotifier.value = resolved.quality;
      _nativePlayToken = track.isLocal ? null : nativeToken;
      resolvedTrack.value = resolved.resolvedTrack;
      _beginListeningSession(track.isLocal ? displayTrack : track);
      _resumePositionMs = null;
      _pendingPlaybackToken = null;
      _publishPlaybackIntent();
      // 历史是旁路能力：本地库写失败时，已经开始的音频不能被标成播放失败。
      try {
        await Future.wait([
          LibraryService.instance.recordPlayed(displayTrack),
          LibraryService.instance.recordPlayStarted(displayTrack),
        ]);
      } catch (_) {}
      await _persist();
    } catch (error) {
      if (token != _playToken) return;
      unawaited(_recordNativeAudioFailure(token));
      if (!reconnectLive) _setDesiredPlaying(false);
      playbackError.value = error.toString();
      // Keep the selected track visible on failure or timeout.
    } finally {
      if (token == _playToken) localArtworkPending.value = false;
      if (_pendingPlaybackToken == token) {
        _pendingPlaybackToken = null;
        _publishPlaybackIntent();
      }
      if (token == _playToken && reconnectLive && _needsSelectedSource) {
        if (!_scheduleLiveReconnect()) _setDesiredPlaying(false);
      }
    }
  }

  Future<void> _playAt(int queueIndex, {Duration? seekTo}) async {
    if (queueIndex < 0 || queueIndex >= _queue.length) return;
    _queueCommand('play', {'index': queueIndex});
    await _playCurrent(seekTo: seekTo);
  }

  void _onTrackEnded() {
    if (_videoActive || _pendingPlaybackToken != null || _needsSelectedSource) {
      return;
    }
    if (_liveSource?.isLive == true) {
      if (!_scheduleLiveReconnect()) {
        _needsSelectedSource = true;
        _setDesiredPlaying(false);
      }
      return;
    }
    unawaited(next(auto: true));
  }

  // Platform events stay in Dart; fresh URL resolution/permits stay in Rust.
  bool _scheduleLiveReconnect() {
    if (_liveSource?.reconnect != true ||
        !_desiredPlaying ||
        _videoActive ||
        !_remotePlaybackAllowed ||
        SleepTimerService.instance.busy) {
      return false;
    }
    if (_liveReconnectTimer != null) return true;
    if (_liveReconnectAttempts >= 3) return false;
    final token = _playToken;
    final delay = Duration(
      milliseconds: 1500 * (1 << _liveReconnectAttempts++),
    );
    _needsSelectedSource = true;
    _liveReconnectTimer = Timer(delay, () {
      _liveReconnectTimer = null;
      if (token != _playToken ||
          !_desiredPlaying ||
          _videoActive ||
          !_remotePlaybackAllowed ||
          SleepTimerService.instance.busy) {
        return;
      }
      unawaited(_playCurrent(reconnectLive: true));
    });
    _publishPlaybackIntent();
    return true;
  }

  Future<void> _repeatCurrentTrack() async {
    final token = _playToken;
    final track = currentTrack.value;
    if (track == null) return;
    _finishListeningSession();
    await handler.seek(Duration.zero);
    if (token != _playToken) return;
    _beginListeningSession(track);
    unawaited(handler.play().catchError((Object _) {}));
    _onStatsPlayingChanged(true);
    try {
      await Future.wait([
        LibraryService.instance.recordPlayed(track),
        LibraryService.instance.recordPlayStarted(track),
      ]);
    } catch (_) {}
  }

  // ---- 听歌统计 ----

  void _beginListeningSession(Track track) {
    _listeningEvent('begin', {
      'track': _nativeTrack(track),
      'playing': handler.player.playing,
    });
  }

  void _onStatsPosition(Duration position) {
    if (_liveSource != null &&
        !_needsSelectedSource &&
        _pendingPlaybackToken == null &&
        handler.player.playing &&
        position - _liveStablePosition >= const Duration(seconds: 30)) {
      _liveReconnectAttempts = 0;
      _liveStablePosition = position;
    }
    final nativeToken = _nativePlayToken;
    if (nativeToken != null && _remotePlaybackAllowed) {
      RustBridge.instance.playbackProgress(
        token: nativeToken,
        positionMs: position.inMilliseconds,
        durationMs: handler.player.duration?.inMilliseconds ?? 0,
        playing: handler.player.playing,
        preferred: preferredQuality,
        softwareFlac: preferSoftwareFlac,
      );
    }
    _listeningEvent('position', {'positionMs': position.inMilliseconds});
  }

  void _onStatsPlayingChanged(bool playing) {
    _listeningEvent('playing', {'playing': playing});
  }

  void _onBeforeStatsSeek() {
    _listeningEvent('seek');
  }

  void _finishListeningSession() {
    _listeningEvent('finish');
  }

  void _listeningEvent(String event, [Map<String, dynamic> args = const {}]) {
    if (_migratingPluginIdentities) return;
    final result = RustBridge.instance.playbackListening({
      'event': event,
      'positionMs': handler.player.position.inMilliseconds,
      ...args,
    });
    if (result == null) return;
    final item = result['track'] as Map;
    final track = Track.fromSnapshot(item.cast<String, dynamic>());
    final milliseconds = result['milliseconds'] as int;
    _statsWriteTail = _statsWriteTail.then((_) async {
      try {
        await LibraryService.instance.addListenedDuration(track, milliseconds);
      } catch (_) {
        // 统计写入是旁路能力，不打断播放。
      }
    });
  }

  static Map<String, dynamic> _nativeTrack(Track track) => track.toPluginJson();

  String _queueCommand(String command, [Map<String, dynamic> args = const {}]) {
    final state = RustBridge.instance.playbackQueue({
      'command': command,
      'compact': true,
      if (workspaceQueues)
        'positionMs': _queue.isEmpty ? 0 : position.inMilliseconds,
      ...args,
    });
    if (state['workspace'] != null) {
      _queueWorkspace = WorkspaceMode.values.byName(
        state['workspace'] as String,
      );
    }
    _insertion = QueueInsertionResult(
      workspace: state['queuedWorkspace'] == null
          ? null
          : WorkspaceMode.values.byName(state['queuedWorkspace'] as String),
      intoDraft: state['queuedIntoDraft'] == true,
    );
    _queueResumePosition = state['resumePositionMs'] == null
        ? null
        : Duration(milliseconds: state['resumePositionMs'] as int);
    final tracks = state['tracks'] as List?;
    if (tracks != null) {
      _queue = List<Track>.unmodifiable(
        tracks.map(
          (item) => Track.fromSnapshot((item as Map).cast<String, dynamic>()),
        ),
      );
    }
    _queueIndex = state['index'] as int;
    final lastPlayedQuality = state['lastPlayedQuality'];
    lastPlayedQualityNotifier.value =
        lastPlayedQuality is String &&
            QualityResolver.qualityChoices.containsKey(lastPlayedQuality)
        ? lastPlayedQuality
        : null;
    _automaticNextIndex = state['nextIndex'] as int?;
    lyricOffsetMs.value = state['lyricOffsetMs'] as int? ?? 0;
    _shuffle = state['shuffle'] as bool;
    _loopMode = BakaLoopMode.values.byName(state['loopMode'] as String);
    handler.publishQueueModes(repeat: _loopMode, shuffle: _shuffle);
    shuffleNotifier.value = _shuffle;
    loopModeNotifier.value = _loopMode;
    _publishQueue();
    return state['action'] as String;
  }

  Future<void> _applyQueueAction(String action) async {
    switch (action) {
      case 'play':
        await _playCurrent(seekTo: _queueResumePosition);
      case 'repeat':
        await _repeatCurrentTrack();
      case 'seekStart':
        await handler.seek(Duration.zero);
      case 'stop':
        await stop(resumePosition: _queueResumePosition);
        if (_queue.isNotEmpty) return;
        _resumePositionMs = null;
        resolvedTrack.value = null;
        currentTrack.value = null;
      default:
        await _persist();
    }
  }

  void _publishQueue() {
    handler.publishSystemQueue(_queue, _queueIndex);
    queueNotifier.value = PlayerQueueSnapshot(
      tracks: _queue,
      currentIndex: _queueIndex,
      workspace: _queueWorkspace,
    );
  }

  // ---- 持久化 ----

  Future<void> _persist() => _persistence.save();

  Map<String, dynamic>? _persistenceSnapshot() {
    if (!_restored || _migratingPluginIdentities) return null;
    return RustBridge.instance.playbackQueue({
      'command': workspaceQueues ? 'workspacePersist' : 'queuePersist',
      if (!workspaceQueues) 'key': persistenceKey,
      'positionMs': _queue.isEmpty ? 0 : position.inMilliseconds,
    });
  }

  /// Restore saved state. Opt-in playback resolves in the background so
  /// a slow/unavailable source never holds up application startup.
  /// Presentation tags and artwork also hydrate in the background after the
  /// required local library setup, without delaying queue readiness or autoplay.
  Future<void> restoreFromPrefs() async {
    var restoredQueue = false;
    var startupAutoplayAllowed = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      autoPlayOnStartupNotifier.value = prefs.get(autoPlayOnStartupKey) == true;
      trackTapBehaviorNotifier.value =
          prefs.get(trackTapBehaviorKey) == TrackTapBehavior.playSingle.name
          ? TrackTapBehavior.playSingle
          : TrackTapBehavior.playList;
      final savedQuality = prefs.get('playback.preferredQuality');
      if (savedQuality is String) {
        _resolver.preferredQuality = savedQuality;
        preferredQualityNotifier.value = savedQuality;
      }
      if (workspaceQueues) {
        _queueCommand('workspaceRestore', {
          'version': 1,
          'local': prefs.get(PlaybackStatePersistence.localPrefsKey),
          'online': prefs.get(PlaybackStatePersistence.prefsKey),
          'localProgress': prefs.get(
            PlaybackStatePersistence.localProgressPrefsKey,
          ),
          'onlineProgress': prefs.get(
            PlaybackStatePersistence.progressPrefsKey,
          ),
          'owner': prefs.get(PlaybackStatePersistence.queueOwnerPrefsKey),
          'startupWorkspace': workspace?.snapshot?.startupTarget.name,
          'onlineUnlocked': workspace?.snapshot?.onlineUnlocked == true,
        });
        _needsSelectedSource = true;
        _resumePositionMs = _queueResumePosition ?? Duration.zero;
        await _prepareRestoredLocalLibrary();
        currentTrack.value = _queue.isEmpty ? null : _queue[_queueIndex];
        _publishQueue();
        unawaited(_restoreLocalPresentation());
        _startupAutoplayPending =
            _queue.isNotEmpty &&
            RustBridge.instance.playbackQueue({
                  'command': 'snapshot',
                })['startupAutoplayAllowed'] ==
                true;
        return; // Both drafts restore without network, source loading or autoplay.
      }
      final raw = prefs.getString(persistenceKey);
      if (raw == null) return;
      _queueCommand('queueRestore', {
        'stored': raw,
        'progress': prefs.get(
          persistenceKey == PlaybackStatePersistence.localPrefsKey
              ? PlaybackStatePersistence.localProgressPrefsKey
              : PlaybackStatePersistence.progressPrefsKey,
        ),
        'localOnly': localOnlyRestore,
      });
      _needsSelectedSource = true;
      final policy = RustBridge.instance.playbackQueue({'command': 'snapshot'});
      startupAutoplayAllowed = policy['startupAutoplayAllowed'] == true;
      final posMs = policy['resumeFromStart'] == true
          ? 0
          : (_queueResumePosition?.inMilliseconds ?? 0);
      _resumePositionMs = Duration(milliseconds: posMs < 0 ? 0 : posMs);

      loopModeNotifier.value = _loopMode;
      shuffleNotifier.value = _shuffle;
      await _prepareRestoredLocalLibrary();
      currentTrack.value = _queue.isEmpty ? null : _queue[_queueIndex];
      _publishQueue();
      unawaited(_restoreLocalPresentation());
      restoredQueue = _queue.isNotEmpty;
    } catch (_) {
      // 坏档不阻塞启动。
    } finally {
      _restored = true;
    }
    if (restoredQueue &&
        startupAutoplayAllowed &&
        autoPlayOnStartupNotifier.value) {
      unawaited(
        _playCurrent(seekTo: _resumePositionMs).catchError((Object error) {
          playbackError.value = error.toString();
        }),
      );
    }
  }

  Future<void> _prepareRestoredLocalLibrary() async {
    if (_queueIndex < 0 ||
        _queueIndex >= _queue.length ||
        !_queue[_queueIndex].isLocal ||
        _resolver.localResolver != null) {
      return;
    }
    try {
      await prepareLocalPlayback?.call();
    } catch (_) {
      // Preserve the saved queue; explicit playback or the library can retry.
    }
  }

  void autoplayAfterWorkspaceStartup() {
    final pending = _startupAutoplayPending;
    _startupAutoplayPending = false;
    if (!pending ||
        !autoPlayOnStartupNotifier.value ||
        workspace?.operational != true ||
        (_selectedTrack?.isLocal != true && !_remotePlaybackAllowed) ||
        !_needsSelectedSource ||
        _pendingPlaybackToken != null ||
        _queue.isEmpty) {
      return;
    }
    unawaited(
      _playCurrent(seekTo: _resumePositionMs).catchError((Object error) {
        playbackError.value = error.toString();
      }),
    );
  }

  // ---- UI 读数 ----
  bool get isPlaying =>
      _pendingPlaybackToken != null || _liveReconnectTimer != null
      ? _desiredPlaying
      : !_needsSelectedSource && handler.player.playing;
  Stream<bool> get playingStream => _playingChanges.stream;
  // Keep stream identity stable across UI rebuilds. Read the resume override
  // for each event so restore/stop updates do not require a new subscription.
  late final Stream<Duration> positionStream = handler.player.positionStream
      .map((value) => _resumePositionMs ?? value);
  Stream<Duration?> get durationStream => handler.player.durationStream;
  Duration get position => _resumePositionMs ?? handler.player.position;
  Duration? get duration => handler.player.duration;
}
