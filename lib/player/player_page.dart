import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
// BakaMusic - 播放页（M4）。
//
// 歌词管线：Rust getLyric → 原生解析结果 → LyricViewport（真滚动，
// 约 8 行窗口的第 4 行锚点）→ 每行 KaraokeFill（ShaderMask 填充 + 重绘阈值节流）。
// 时间源：LyricClock 单 notifier，整页共享。
// 进度条：拖动时本地预览，松手后提交 seek。
// 歌词点按直接跳转；拖动浏览后 5 秒无操作自动回弹。

import 'package:baka_music/l10n/app_locale.dart';

import 'dart:async';

import '../ui/system_bars.dart';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart' show PositionDiscontinuityReason;

import '../data/lyric/lyric_line.dart';
import '../lyric/karaoke_text.dart';
import '../lyric/native_lyric_timeline.dart';
import '../lyric/lyric_scroll_motion.dart';
import '../lyric/lyric_browse_scroll_controller.dart';
import '../lyric/lyric_group_view.dart';
import '../lyric/lyric_line_scale.dart';
import '../lyric/lyric_group_effect.dart';
import '../lyric/lyric_viewport_edge_blur.dart';
import '../lyric/lyric_subline_opacity.dart';
import '../lyric/lyric_interlude_dots.dart';

import 'immersive_controls_controller.dart';
import '../lyric/lyric_clock.dart';
import '../lyric/lyric_viewport.dart';
import '../data/model/models.dart';
import '../features/queue/player_queue_presenter.dart';
import '../features/queue/player_queue_page.dart';
import '../features/comments/music_comments_page.dart';
import '../widgets/quality_abbreviation.dart';
import '../rust/bridge.dart';
import '../services/player_service.dart';
import '../services/sleep_timer_service.dart';
import '../features/settings/sleep_timer_page.dart';
import '../widgets/track_quality_picker.dart';
import '../widgets/audio_playback_details.dart';
import '../widgets/track_artwork.dart';
import '../widgets/music_video_badge.dart';
import '../widgets/track_actions.dart';
import '../widgets/baka_menu.dart';
import 'player_progress.dart';
import 'player_bottom_actions.dart';
import '../features/audio_effects/audio_effects_sheet.dart';
import 'scrolling_song_title.dart';
import '../services/library_service.dart';
import 'flowing_background.dart';
import 'player_visualization.dart';
import 'player_visualization_settings.dart';
import 'player_appearance_settings.dart';
import 'immersive_player_cover.dart';
import 'immersive_lyrics_header.dart';
import 'artwork_network.dart';
import '../features/settings/player_cover_preferences.dart';
import '../features/settings/player_background_preferences.dart';
import '../features/settings/player_visualization_preferences.dart';
import 'lyric_palette.dart';
import 'lyric_display_settings.dart';
import 'now_playing_layout.dart';
import 'mini_lyric_preview.dart';
import 'landscape_song_details.dart';
import 'realtime_pv_surface.dart';

import 'package:flutter/services.dart';

class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key, this.localWorkspace = false});
  final bool localWorkspace;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> with TickerProviderStateMixin {
  static const _actionColor = Colors.white60;
  static const _disabledActionColor = Colors.white38;

  late final LyricClock _clock = LyricClock(
    onDiscontinuity: _onLyricTimingChanged,
  );
  final ValueNotifier<int> _activeLine = ValueNotifier(-1);
  final ValueNotifier<int> _previewLine = ValueNotifier(-1);
  final _controls = ImmersiveControlsController();
  final _playerSettingsAnchor = GlobalKey();
  LyricDisplayOptions _lyricDisplay = const LyricDisplayOptions();
  bool _playerPanelOpen = false;
  Color _particleColor = const Color(0xff392d4b);
  bool _landscapeQueueOpen = false;
  bool _landscapeArtworkVisible = true;
  bool get _coverVisualizationVisible =>
      _landscape ? _landscapeArtworkVisible : !_showLyrics;
  bool get _immersiveCover =>
      PlayerCoverSettings.instance.value == PlayerCoverStyle.immersive;
  bool get _realtimePv =>
      PlayerCoverSettings.instance.value == PlayerCoverStyle.realtimePv;
  bool get _landscape => NowPlayingLayout.usesSplit(MediaQuery.of(context));
  int _displayRevision = 0;
  Future<void> _displaySave = Future.value();

  Future<void> _restoreLyricDisplay() async {
    final revision = _displayRevision;
    final options = await LyricDisplayOptions.restore();
    if (mounted && revision == _displayRevision) {
      setState(() => _lyricDisplay = options);
    }
  }

  void _changeLyricDisplay(LyricDisplayOptions options) {
    setState(() {
      _lyricDisplay = options;
      _displayRevision++;
      _lastAutoScrollIndex = -1;
    });
    _displaySave = _displaySave.then((_) => options.save()).catchError((
      Object error,
    ) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tr("歌词设置保存失败"))));
      }
    });
  }

  Future<void> _openPlayerSettings() async {
    if (_playerPanelOpen) return;
    final centered = _immersiveCover || _landscape || _realtimePv;
    final box = centered
        ? null
        : _playerSettingsAnchor.currentContext?.findRenderObject()
              as RenderBox?;
    final bottom = box?.localToGlobal(Offset(0, box.size.height)).dy ?? 0;
    _playerPanelOpen = true;
    _controls.setEnabled(false);
    try {
      await showDialog<void>(
        context: context,
        barrierColor: Colors.black26,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, refresh) {
            return SafeArea(
              child: Align(
                alignment: centered ? Alignment.center : Alignment.topCenter,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    centered
                        ? 16
                        : (bottom - MediaQuery.paddingOf(dialogContext).top + 8)
                              .clamp(0, 100),
                    16,
                    16,
                  ),
                  child: SizedBox(
                    width: 320,
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          LyricDisplayPanel(
                            onClose: () =>
                                Navigator.of(dialogContext).maybePop(),
                            footer: const Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                PlayerCoverPreferences(embedded: true),
                                Divider(height: 32),
                                PlayerBackgroundPreferences(embedded: true),
                                Divider(height: 32),
                                PlayerVisualizationPreferences(embedded: true),
                              ],
                            ),
                            options: _lyricDisplay,
                            hasTranslation: _lines.any(
                              (line) => line.translation?.isNotEmpty == true,
                            ),
                            hasRomaji: _lines.any(
                              (line) => line.romanization?.isNotEmpty == true,
                            ),
                            onChanged: (options) {
                              _changeLyricDisplay(options);
                              refresh(() {});
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      );
    } finally {
      _playerPanelOpen = false;
      if (mounted) {
        _syncControlsPolicy();
      }
    }
  }

  StreamSubscription<bool>? _controlsPlaying;

  void _onControlsChanged() {
    if (mounted) setState(() {});
  }

  void _syncControlsPolicy() {
    _controls.setEnabled(
      _showLyrics &&
          !_immersiveCover &&
          !_realtimePv &&
          PlayerControlsSettings.instance.value &&
          !_playerPanelOpen &&
          !MediaQuery.accessibleNavigationOf(context) &&
          !_landscape,
    );
  }

  void _onCoverChanged() {
    if (!mounted) return;
    _controls.activity();
    _syncControlsPolicy();
    _needsLyricTimelineSeek = true;
    if (_realtimePv) {
      _clock.setLyricsVisible(true);
      _needsLyricTimelineSeek = true;
    }
    setState(() {});
  }

  final _nativeTimeline = NativeLyricFollowTimeline();
  late final AnimationController _lyricSpring;
  final _lyricScrollTarget = ValueNotifier<LyricScrollTarget?>(null);
  Set<int> _hotLines = {};
  NativeLyricSpringParameters _lyricSpringParameters =
      const NativeLyricSpringParameters();
  bool _needsLyricTimelineSeek = true;
  bool _interludeRestartRequested = false;
  NativeLyricInterlude? _interlude;
  late final _interludePresence = LyricInterludePresence(vsync: this);
  bool _reducedInterludeMotion = false;
  int _lyricResumeRevision = 0;
  bool _needsLyricResumePosition = false;

  void _onLyricsVisibilityChanged(bool visible) {
    visible =
        visible ||
        _realtimePv ||
        _immersiveCover ||
        NowPlayingLayout.usesSplit(MediaQuery.of(context));
    if (!mounted || _clock.lyricsVisible == visible) return;
    if (visible) _lyricResumeRevision++;
    if (visible) _needsLyricTimelineSeek = true;
    _clock.setLyricsVisible(visible);
    if (visible) {
      // Catch up before exposing retained rows. Never replay old line-release
      // animations or scroll through all the lines skipped while on the cover.
      _needsLyricResumePosition = !_manualMode;
      setState(() {});
    } else {
      _lyricSpring.stop();
      _autoScrollRevision++;
      _measurementCorrection?.cancel();
    }
  }

  void _onLyricTick() {
    if (_realtimePv) return;
    final snapInterlude =
        _needsLyricTimelineSeek ||
        !_clock.lyricsVisible ||
        _reducedInterludeMotion;
    final state = _nativeTimeline.at(
      _clock.lyricPosition.value,
      seeking: _needsLyricTimelineSeek,
      restartInterlude: _interludeRestartRequested,
    );
    _needsLyricTimelineSeek = false;
    _previewLine.value = state.currentLine;
    _interludeRestartRequested = false;
    _interludePresence.update(
      state.interlude,
      position: _clock.lyricPosition.value,
      snap: snapInterlude,
    );
    final buffered = state.active;
    final changedSpring = _lyricSpringParameters != state.spring;
    final changedInterlude = _interlude != state.interlude;
    if (changedSpring ||
        changedInterlude ||
        _hotLines.length != buffered.length ||
        !_hotLines.containsAll(buffered)) {
      setState(() {
        _hotLines = buffered;
        _interlude = state.interlude;
        _lyricSpringParameters = state.spring;
        if (changedSpring || changedInterlude) _lastAutoScrollIndex = -1;
      });
    }
    if (_activeLine.value != state.groupAnchor) {
      _activeLine.value = state.groupAnchor;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedInterludeMotion = MediaQuery.disableAnimationsOf(context);
    if (_reducedInterludeMotion) {
      _interludePresence.update(
        _interlude,
        position: _clock.lyricPosition.value,
        snap: true,
      );
    }
    // Rotation/reflow can expose a previously hidden lyric pane during layout.
    // Prime it here, before building; the layout reports full occlusion again
    // after the frame if it still ends up on the narrow cover page.
    if (_realtimePv || NowPlayingLayout.usesSplit(MediaQuery.of(context))) {
      _onLyricsVisibilityChanged(true);
    }
    _syncControlsPolicy();
  }

  final _scrollController = LyricBrowseScrollController();
  double _followOffset = 0;
  final LyricViewportMetrics _viewportMetrics = LyricViewportMetrics();
  double _lyricViewportHeight = 0;
  double _lyricTopPadding = 0;
  int _viewportRevision = 0;

  List<LyricLine> _lines = const [];
  List<NativeLyricGroup> _groups = const [];
  final List<double> _lineHeights = [];
  final Map<int, double> _groupBeforeHeights = {};
  final _lyricGeometry = LyricGeometryRevision();
  bool _loadingLyric = true;
  String? _lyricError;
  String? _loadedForTrackKey;
  int _lyricRequest = 0;
  bool? _lyricsOverride;
  bool get _showLyrics => _lyricsOverride ?? false;
  set _showLyrics(bool value) {
    if (_showLyrics == value) return;
    _lyricsOverride = value;
    // Each page entry starts with reachable controls and a fresh idle period.
    _controls.activity();
    _syncControlsPolicy();
  }

  bool _favorite = false;
  bool _favoriteBusy = false;

  // 手动模式状态机
  bool _manualMode = false;
  Timer? _manualExitTimer;

  PlayerService get _player => PlayerService.instance;

  @override
  void initState() {
    super.initState();
    unawaited(
      PlayerVisualizationSettings.instance.initialize().catchError((
        Object error,
      ) {
        debugPrint('Player visualization preference unavailable: $error');
      }),
    );
    unawaited(_restoreLyricDisplay());
    PlayerCoverSettings.instance.addListener(_onCoverChanged);
    PlayerControlsSettings.instance.addListener(_syncControlsPolicy);
    PlayerLyricsHeaderSettings.instance.addListener(_onControlsChanged);
    unawaited(
      PlayerLyricsHeaderSettings.instance.initialize().catchError((
        Object error,
      ) {
        debugPrint('Player lyric header preference unavailable: $error');
      }),
    );
    unawaited(
      PlayerControlsSettings.instance.initialize().catchError((Object error) {
        debugPrint('Player controls preference unavailable: $error');
      }),
    );
    unawaited(
      PlayerCoverSettings.instance.initialize().catchError((Object _) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(tr('播放页外观读取失败，请重试'))));
        }
      }),
    );
    _lyricSpring = AnimationController.unbounded(vsync: this)
      ..addListener(() {
        if (_scrollController.hasClients) {
          _applyFollowOffset(_lyricSpring.value);
        }
      });
    _clock.bind(
      offsetMs: _player.lyricOffsetMs,
      speedStream: _player.handler.player.speedStream,
      initialSpeed: _player.handler.player.speed,
      positionStream: _player.positionStream,
      seekState: _player.handler.seekState,
      seekStream: _player.handler.player.positionDiscontinuityStream
          .where((event) => event.reason == PositionDiscontinuityReason.seek)
          .map((event) => event.event.updatePosition),
      playingStream: _player.playingStream,
      initialPosition: _player.position,
      initialPlaying: _player.isPlaying,
    );
    _clock.lyricPosition.addListener(_onLyricTick);
    _clock.start(this);
    _controls.addListener(_onControlsChanged);
    _controls.setPlaying(_player.isPlaying);
    _controlsPlaying = _player.playingStream.listen((playing) {
      _controls.setPlaying(playing);
      if (!mounted) return;
      if (_clock.lyricsVisible) _onLyricTick();
      setState(() {});
    });
    _player.currentTrack.addListener(_onTrackChanged);
    _player.lyricSourceRevision.addListener(_onLyricSourceChanged);
    LibraryService.instance.favoritesRevision.addListener(_onFavoritesChanged);
    _onTrackChanged();
  }

  @override
  void dispose() {
    PlayerCoverSettings.instance.removeListener(_onCoverChanged);
    PlayerControlsSettings.instance.removeListener(_syncControlsPolicy);
    PlayerLyricsHeaderSettings.instance.removeListener(_onControlsChanged);
    _player.currentTrack.removeListener(_onTrackChanged);
    _player.lyricSourceRevision.removeListener(_onLyricSourceChanged);
    LibraryService.instance.favoritesRevision.removeListener(
      _onFavoritesChanged,
    );
    _lyricRequest++;
    _manualExitTimer?.cancel();
    _measurementCorrection?.cancel();
    _lyricGeometry.dispose();
    _autoScrollRevision++;
    _nativeTimeline.dispose();
    _interludePresence.dispose();
    _lyricSpring.dispose();
    _lyricScrollTarget.dispose();
    _scrollController.dispose();
    _clock.lyricPosition.removeListener(_onLyricTick);
    _clock.dispose();
    _activeLine.dispose();
    _previewLine.dispose();
    _controlsPlaying?.cancel();
    _controls.removeListener(_onControlsChanged);
    _controls.dispose();
    super.dispose();
  }

  String _trackKey(Track? t) => t == null ? '' : '${t.providerId}:${t.id}';

  void _onTrackChanged() {
    final track = _player.currentTrack.value;
    final key = _trackKey(track);
    if (key == _loadedForTrackKey) {
      setState(() {});
      return;
    }
    _loadedForTrackKey = key;
    _lyricRequest++;
    _autoScrollRevision++;
    _measurementCorrection?.cancel();
    _manualExitTimer?.cancel();
    _manualMode = false;
    _activeLine.value = -1;
    _previewLine.value = -1;
    _controls.activity();
    setState(() {
      _loadingLyric = track != null;
      _lyricError = null;
      _lines = const [];
      _groups = const [];
      _interlude = null;
      _interludePresence.update(null, position: Duration.zero, snap: true);
      _interludeRestartRequested = false;
      _lineHeights.clear();
      _groupBeforeHeights.clear();
      _needsLyricTimelineSeek = true;
      _nativeTimeline.setLines(_lines);
      _lyricSpring.stop();
      _favorite = false;
      _viewportMetrics.reset(0);
      _initialLyricPositioned = false;
      _hotLines = {};
      _lastAutoScrollIndex = -1;
    });
    if (track == null) return;
    _loadLyric(track);
    _refreshFavorite(track);
  }

  Future<void> _refreshFavorite(Track track) async {
    try {
      final favorite = await LibraryService.instance.isFavorite(track);
      if (mounted && _trackKey(track) == _loadedForTrackKey) {
        setState(() => _favorite = favorite);
      }
    } catch (_) {
      /* The favorite action reports database failures on use. */
    }
  }

  void _onFavoritesChanged() {
    final track = _player.currentTrack.value;
    if (track != null) _refreshFavorite(track);
  }

  void _onLyricSourceChanged() {
    final track = _player.currentTrack.value;
    if (track != null) unawaited(_loadLyric(track));
  }

  Future<void> _loadLyric(
    Track track, {
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async {
    final request = ++_lyricRequest;
    setState(() {
      _loadingLyric = true;
      _lyricError = null;
    });
    try {
      final text = await RustBridge.instance.getLyric(
        track,
        playbackToken: _player.lyricPlaybackToken,
        cachePolicy: cachePolicy,
      );
      if (!mounted || request != _lyricRequest) return;
      final lines =
          text.parsedLines ??
          (throw StateError('Native lyric parser returned no result'));
      _nativeTimeline.setLines(lines);
      _viewportMetrics.reset(_nativeTimeline.groups.length);
      _needsLyricTimelineSeek = true;
      setState(() {
        _lines = lines;
        _groups = _nativeTimeline.groups;
        _loadingLyric = false;
      });
      _onLyricTick();
    } catch (e) {
      if (!mounted || request != _lyricRequest) return;
      setState(() {
        _loadingLyric = false;
        _lyricError = e.toString();
      });
    }
  }

  // ---- 手动模式 ----

  void _applyFollowOffset(double value) {
    final next = value.clamp(0.0, _scrollController.position.maxScrollExtent);
    final delta = next - _followOffset;
    _followOffset = next;
    if (_manualMode) {
      _scrollController.shiftForPlayback(delta);
    } else {
      _scrollController.jumpTo(next);
    }
  }

  void _scrollToLine(int index, {bool animate = true}) {
    if (index < 0 ||
        index >= _viewportMetrics.lineCount ||
        !_scrollController.hasClients ||
        _lyricViewportHeight <= 0) {
      return;
    }
    final target = _viewportMetrics.offsetFor(
      index: index,
      viewportHeight: _lyricViewportHeight,
      topPadding: _lyricTopPadding,
    );
    final safeTarget = target.clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );
    retargetLyricScroll(
      scroll: _scrollController,
      spring: _lyricSpring,
      target: _lyricScrollTarget,
      offset: safeTarget,
      anchor: index,
      parameters: _lyricSpringParameters,
      followOffset: _manualMode ? _followOffset : null,
      onSettled: _manualMode ? _applyFollowOffset : null,
      animate: animate && !MediaQuery.disableAnimationsOf(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);

    final track = _player.currentTrack.value;
    const palette = LyricPalette(
      current: Colors.white,
      normal: Color(0x88FFFFFF),
      translation: Color(0x99FFFFFF),
    );
    final darkTheme = ThemeData.dark().copyWith(
      scaffoldBackgroundColor: const Color(0xFF17191D),
      iconTheme: const IconThemeData(color: Colors.white),
      sliderTheme: const SliderThemeData(
        trackHeight: 4,
        activeTrackColor: Colors.white70,
        inactiveTrackColor: Colors.white24,
        thumbColor: Colors.white,
        overlayColor: Colors.white10,
        thumbShape: RoundSliderThumbShape(enabledThumbRadius: 5),
      ),
    );
    if (_realtimePv) {
      return Theme(
        data: darkTheme,
        child: StreamBuilder<Duration?>(
          stream: _player.durationStream,
          initialData: _player.duration,
          builder: (context, snapshot) => RealtimePvSurface(
            lines: _lines,
            position: _clock.lyricPosition,
            audioPosition: _clock.position,
            seed: _trackKey(track),
            title: track?.title ?? tr('正在播放'),
            duration:
                snapshot.data ?? Duration(milliseconds: track?.durationMs ?? 0),
            playing: _player.isPlaying,
            loading: _loadingLyric,
            lyricError: _lyricError != null,
            translation: _lyricDisplay.translation,
            romanization: _lyricDisplay.romaji,
            progressBuilder: (foreground) =>
                _progress(labelColor: foreground.withValues(alpha: .65)),
            onTogglePlay: track == null ? null : _player.togglePlayPause,
            onPrevious: track == null ? null : _player.previous,
            onNext: track == null ? null : _player.next,
            onSettings: _openPlayerSettings,
            onQueue: () =>
                openPlayerQueue(context, localWorkspace: widget.localWorkspace),
            onExit: () => Navigator.of(context).maybePop(),
            onRetryLyrics: () {
              if (track != null) {
                unawaited(_loadLyric(track, cachePolicy: CachePolicy.refresh));
              }
            },
          ),
        ),
      );
    }
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: bakaSystemBarStyle(Brightness.dark),
      child: Theme(
        data: darkTheme,
        child: Scaffold(
          body: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => _controls.pointerDown(),
            onPointerUp: (_) {
              _controls.pointerUp();
              if (!_controls.visible) _controls.activity();
            },
            onPointerCancel: (_) => _controls.pointerUp(),
            onPointerSignal: (_) => _controls.activity(),
            child: Stack(
              fit: StackFit.expand,
              children: [
                RepaintBoundary(
                  child: StreamBuilder<bool>(
                    stream: _player.playingStream,
                    initialData: _player.isPlaying,
                    builder: (context, snapshot) =>
                        ValueListenableBuilder<PlayerBackgroundStyle>(
                          valueListenable: PlayerAppearanceSettings.instance,
                          builder: (context, style, _) => FlowingBackground(
                            artworkUrl: track?.artwork,
                            isPlaying: snapshot.data ?? false,
                            style: style,
                            onAccentChanged: (color) {
                              if (_particleColor != color) {
                                setState(() => _particleColor = color);
                              }
                            },
                          ),
                        ),
                  ),
                ),
                const ColoredBox(color: Color(0x66000000)),
                _bottomVisualization(),
                SafeArea(
                  top:
                      !_immersiveCover ||
                      NowPlayingLayout.usesSplit(MediaQuery.of(context)),
                  child: NowPlayingLayout(
                    onArtworkVisibilityChanged: (visible) {
                      if (mounted && _landscapeArtworkVisible != visible) {
                        setState(() => _landscapeArtworkVisible = visible);
                      }
                    },
                    immersiveCover: _immersiveCover
                        ? _withCoverVisualization(
                            ImmersivePlayerCover(
                              artworkUrl: track == null
                                  ? null
                                  : artworkUrlForTrack(track),
                            ),
                          )
                        : null,
                    coverPreview:
                        _immersiveCover ||
                            NowPlayingLayout.usesSplit(MediaQuery.of(context))
                        ? _coverLyricPreview(
                            compact: NowPlayingLayout.usesSplit(
                              MediaQuery.of(context),
                            ),
                          )
                        : null,
                    landscapeDetailsBuilder: (showCover) =>
                        _landscapeDetails(track, showCover),
                    landscapeQueue: PlayerQueuePage(
                      sidePanel: true,
                      embedded: true,
                      interceptBack:
                          _landscapeQueueOpen &&
                          !_showLyrics &&
                          NowPlayingLayout.usesSplit(MediaQuery.of(context)),
                      localWorkspace: widget.localWorkspace,
                      onClose: () =>
                          setState(() => _landscapeQueueOpen = false),
                    ),
                    queueOpen: _landscapeQueueOpen,
                    onQueueChanged: (value) =>
                        setState(() => _landscapeQueueOpen = value),
                    headerBuilder: (split, compact) =>
                        _playerHeader(track, split: split, compact: compact),
                    immersiveLyricsHeader:
                        _immersiveCover &&
                            PlayerLyricsHeaderSettings.instance.value
                        ? ImmersiveLyricsHeader(
                            title: track?.title ?? tr('未在播放'),
                            artist: track?.artists.join(' / ') ?? '',
                            artworkUrl: track == null
                                ? null
                                : artworkUrlForTrack(track),
                            favorite: _favorite,
                            onFavorite: track == null || _favoriteBusy
                                ? null
                                : () => _toggleFavorite(track),
                            onMore:
                                track != null &&
                                    (!widget.localWorkspace || track.isLocal)
                                ? () => _showPlayerActions(track)
                                : null,
                            onShowCover: () =>
                                setState(() => _showLyrics = false),
                          )
                        : null,
                    coverBuilder: (size) => _largeCover(track, size),
                    songInfo: _songInfo(track),
                    transport: _transport(),
                    compactSongInfo: _songInfo(track, compact: true),
                    compactTransport: _transport(compact: true),
                    landscapeProgress: _progress(),
                    landscapeControlsBuilder: (compact) =>
                        _withParticles(_playbackControls(compact: compact)),
                    actions: _bottomActions(),
                    lyrics: _lyrics(palette),
                    showLyrics: _showLyrics,
                    onPageChanged: (value) =>
                        setState(() => _showLyrics = value),
                    onLyricsVisibilityChanged: _onLyricsVisibilityChanged,
                    controlsVisible: _immersiveCover || _controls.visible,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _playerHeader(
    Track? track, {
    required bool split,
    required bool compact,
  }) {
    final title = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          tr("正在播放"),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            letterSpacing: 2,
            color: Colors.white70,
          ),
        ),
        if ((!split || !compact) && track?.album?.isNotEmpty == true)
          Text(
            track!.album!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: Colors.white54),
          ),
      ],
    );
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: split ? 0 : 12, vertical: 4),
      child: Row(
        children: [
          IconButton(
            tooltip: tr("收起播放器"),
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          Expanded(
            child: _immersiveCover
                ? const SizedBox.shrink()
                : InkWell(
                    key: _playerSettingsAnchor,
                    borderRadius: BorderRadius.circular(12),
                    onTap: _openPlayerSettings,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Semantics(
                        button: true,
                        label: tr("播放页设置"),
                        child: title,
                      ),
                    ),
                  ),
          ),
          if (!_immersiveCover &&
              (!widget.localWorkspace || track?.isLocal == true))
            IconButton(
              tooltip: tr("歌曲选项"),
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: const Icon(Icons.more_vert_rounded),
              onPressed: track == null ? null : () => _showPlayerActions(track),
            ),
        ],
      ),
    );
  }

  void _openQueue() {
    if (NowPlayingLayout.usesSplit(MediaQuery.of(context))) {
      setState(() {
        _showLyrics = false;
        _landscapeQueueOpen = true;
      });
      return;
    }
    unawaited(openPlayerQueue(context, localWorkspace: widget.localWorkspace));
  }

  Future<void> _showPlayerActions(Track track) => showTrackActions(
    context,
    track,
    fromPlayer: true,
    allowLocalSearch: !widget.localWorkspace,
    extraItems: [
      BakaMenuItem(
        'sleepTimer',
        tr('定时停止'),
        icon: Icons.timer_outlined,
        summary: sleepTimerLabel(SleepTimerService.instance),
        enabled: !SleepTimerService.instance.busy,
      ),
    ],
    onExtraAction: (action) async {
      if (action == 'sleepTimer' && mounted) await openSleepTimerPage(context);
    },
  );

  Widget _landscapeDetails(Track? track, VoidCallback showCover) =>
      LandscapeSongDetails(
        track: track,
        audioInfo: _player.handler.audioInfo,
        onShowCover: showCover,
        onSettings: _openPlayerSettings,
        onPlaybackDetails: () => showAudioPlaybackDetails(
          context,
          details: AudioPlaybackDetails(
            source: _player.handler.audioInfo,
            inspect: _player.handler.player.audioDiagnostics,
          ),
        ),
        onMore: track != null && (!widget.localWorkspace || track.isLocal)
            ? () => _showPlayerActions(track)
            : null,
      );

  Widget _lyrics(LyricPalette palette) => LayoutBuilder(
    builder: (context, constraints) => ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (rect) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.transparent,
          Colors.white,
          Colors.white,
          Colors.transparent,
        ],
        stops: [0, .1, .88, 1],
      ).createShader(rect),
      child: LyricViewportEdgeBlur(
        enabled:
            !_manualMode &&
            (constraints.maxWidth < 600 ||
                MediaQuery.sizeOf(context).shortestSide < 600),
        child: _buildLyricViewport(palette),
      ),
    ),
  );

  Widget _largeCover(Track? track, double size) => StreamBuilder<bool>(
    stream: _player.playingStream,
    initialData: _player.isPlaying,
    builder: (context, playing) => AnimatedScale(
      scale: _landscape || playing.data == true ? 1 : .9,
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeOutCubic,
      child: _withCoverVisualization(
        TrackArtwork(url: track?.artwork, size: size, radius: 18),
      ),
    ),
  );

  Future<void> _toggleFavorite(Track track) async {
    setState(() => _favoriteBusy = true);
    try {
      final added = await LibraryService.instance.toggleFavorite(track);
      if (!mounted) return;
      if (_trackKey(track) == _loadedForTrackKey) {
        setState(() => _favorite = added);
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr("收藏失败：{0}", [error]))));
    } finally {
      if (mounted) setState(() => _favoriteBusy = false);
    }
  }

  Widget _songInfo(Track? track, {bool compact = false}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Expanded(child: _songTitle(track, compact: compact)),
          SizedBox(width: compact ? 4 : 12),
          IconButton(
            tooltip: _favorite ? tr("取消收藏") : tr("收藏歌曲"),
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: track == null || _favoriteBusy
                ? null
                : () => _toggleFavorite(track),
            icon: Icon(
              _favorite
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              color: Colors.white70,
            ),
          ),
          if (_immersiveCover &&
              !_landscape &&
              (!widget.localWorkspace || track?.isLocal == true))
            IconButton(
              tooltip: tr('歌曲选项'),
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: const Icon(Icons.more_horiz_rounded),
              onPressed: track == null ? null : () => _showPlayerActions(track),
            ),
        ],
      ),
      const SizedBox(height: 2),
      Row(
        children: [
          if (track != null && !widget.localWorkspace)
            MusicVideoBadge(track: track, color: Colors.white60),
          Expanded(
            child: Text(
              track?.artists.join(' / ') ?? tr("选择一首歌，开始聆听"),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: compact ? 14 : (_landscape ? 15 : 17),
                color: Colors.white60,
              ),
            ),
          ),
        ],
      ),
      if (_immersiveCover &&
          !_landscape &&
          !compact &&
          track?.album?.isNotEmpty == true) ...[
        const SizedBox(height: 4),
        Text(
          track!.album!,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13, color: Colors.white54),
        ),
      ],
    ],
  );

  Widget _songTitle(Track? track, {required bool compact}) {
    final title = ScrollingSongTitle(
      track?.title ?? tr('未在播放'),
      style: TextStyle(
        fontSize: compact
            ? 18
            : (_landscape ? 22 : (_immersiveCover ? 28 : 24)),
        fontWeight: _landscape ? FontWeight.w500 : FontWeight.w700,
        color: Colors.white,
        height: 1.2,
      ),
    );
    if (!_immersiveCover || _landscape) return title;
    return Tooltip(
      message: tr('播放页设置'),
      child: InkWell(
        key: _playerSettingsAnchor,
        borderRadius: BorderRadius.circular(8),
        onTap: _openPlayerSettings,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Semantics(button: true, label: tr('播放页设置'), child: title),
          ),
        ),
      ),
    );
  }

  Widget _coverLyricPreview({required bool compact}) =>
      ValueListenableBuilder<int>(
        valueListenable: _previewLine,
        builder: (context, active, _) {
          final reserveSpace = compact && _landscape;
          if (_groups.isEmpty && !reserveSpace) {
            return const SizedBox.shrink();
          }
          final index = _lines.isEmpty ? 0 : active.clamp(0, _lines.length - 1);
          return MiniLyricPreview(
            key: const ValueKey('player-cover-lyric-preview'),
            onTap: () => setState(() => _showLyrics = true),
            lines: _lines,
            lineIndex: index,
            position: _clock.lyricPosition,
            active: active >= 0,
            nonDynamic: _nativeTimeline.isNonDynamic,
            interlude: _interlude,
            display: _lyricDisplay,
            compact: compact,
            reserveSpace: reserveSpace,
          );
        },
      );

  Widget _visualization(PlayerVisualizationOptions options) =>
      StreamBuilder<bool>(
        stream: _player.playingStream,
        initialData: _player.isPlaying,
        builder: (context, playing) => StreamBuilder<int?>(
          stream: _player.handler.player.androidAudioSessionIdStream,
          initialData: _player.handler.player.androidAudioSessionId,
          builder: (context, session) => PlayerVisualization(
            options: options,
            isPlaying: playing.data ?? false,
            session: session.data,
            color: _particleColor,
            background: PlayerAppearanceSettings.instance.value,
          ),
        ),
      );

  Widget _bottomVisualization() =>
      ValueListenableBuilder<PlayerVisualizationOptions>(
        valueListenable: PlayerVisualizationSettings.instance,
        builder: (context, options, _) {
          if (options.style == PlayerVisualizationStyle.off ||
              options.style == PlayerVisualizationStyle.wave ||
              options.style == PlayerVisualizationStyle.cover) {
            return const SizedBox.shrink();
          }
          return Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height:
                MediaQuery.sizeOf(context).height * .25 * options.height / 100,
            child: _visualization(options),
          );
        },
      );

  Widget _withCoverVisualization(Widget child) =>
      ValueListenableBuilder<PlayerVisualizationOptions>(
        valueListenable: PlayerVisualizationSettings.instance,
        child: child,
        builder: (context, options, child) => Stack(
          fit: StackFit.passthrough,
          children: [
            child!,
            if (options.style == PlayerVisualizationStyle.cover &&
                _coverVisualizationVisible)
              Positioned.fill(
                child: LayoutBuilder(
                  builder: (context, bounds) => Align(
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      width: bounds.maxWidth,
                      height: bounds.maxWidth.clamp(0.0, bounds.maxHeight),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(
                          _immersiveCover ? 0 : 18,
                        ),
                        child: _visualization(options),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );

  Widget _withParticles(
    Widget child,
  ) => ValueListenableBuilder<PlayerBackgroundStyle>(
    valueListenable: PlayerAppearanceSettings.instance,
    child: child,
    builder: (context, style, child) =>
        ValueListenableBuilder<PlayerVisualizationOptions>(
          valueListenable: PlayerVisualizationSettings.instance,
          builder: (context, options, _) => LayoutBuilder(
            builder: (context, bounds) => Stack(
              clipBehavior: Clip.none,
              children: [
                if (options.style == PlayerVisualizationStyle.wave)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height:
                        (bounds.maxWidth * 400 / 750).clamp(80, 168) *
                        options.height /
                        100,
                    child: StreamBuilder<bool>(
                      stream: _player.playingStream,
                      initialData: _player.isPlaying,
                      builder: (context, snapshot) => TickerMode(
                        enabled:
                            (_immersiveCover || _controls.visible) &&
                            (!_immersiveCover || _landscape || !_showLyrics),
                        child: StreamBuilder<int?>(
                          stream: _player
                              .handler
                              .player
                              .androidAudioSessionIdStream,
                          initialData:
                              _player.handler.player.androidAudioSessionId,
                          builder: (context, session) => PlayerVisualization(
                            options: options,
                            isPlaying: snapshot.data ?? false,
                            session: session.data,
                            color: _particleColor,
                            background: style,
                          ),
                        ),
                      ),
                    ),
                  ),
                child!,
              ],
            ),
          ),
        ),
  );

  Widget _transport({bool compact = false}) => _withParticles(
    Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(height: compact ? 0 : 12),
        _progress(),
        SizedBox(height: compact ? 4 : 8),
        _playbackControls(compact: compact),
      ],
    ),
  );

  Widget _progress({Color? labelColor}) => ValueListenableBuilder(
    valueListenable: _player.currentTrack,
    builder: (context, track, _) => StreamBuilder<Duration?>(
      stream: _player.durationStream,
      initialData: _player.duration,
      builder: (context, snapshot) => PlayerProgress(
        identity: track == null
            ? null
            : (track.providerId, track.id, track.isLocal),
        position: _clock.position,
        duration: snapshot.data ?? Duration.zero,
        onSeek: _seekFromProgress,
        labelColor: labelColor,
      ),
    ),
  );

  void _seekFromProgress(Duration position) {
    _onLyricTimingChanged();
    unawaited(
      _player.handler.seek(position).then((_) {
        if (!mounted) return;
        _needsLyricTimelineSeek = true;
        _interludeRestartRequested = true;
        if (_clock.lyricsVisible) _onLyricTick();
      }),
    );
  }

  void _onLyricTimingChanged() {
    if (!mounted) return;
    _needsLyricTimelineSeek = true;
    _interludeRestartRequested = true;
    _lyricSpring.stop();
    _manualExitTimer?.cancel();
    _autoScrollRevision++;
    _measurementCorrection?.cancel();
    setState(() {
      _manualMode = false;
      _lastAutoScrollIndex = -1;
    });
  }

  Widget _playbackControls({bool compact = false}) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
    children: [
      IconButton(
        tooltip: tr("上一首"),
        iconSize: compact ? 30 : (_landscape ? 36 : 42),
        padding: _landscape ? EdgeInsets.zero : const EdgeInsets.all(8),
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        icon: const Icon(Icons.skip_previous_rounded),
        onPressed: _player.currentTrack.value == null ? null : _player.previous,
      ),
      StreamBuilder<bool>(
        stream: _player.playingStream,
        initialData: _player.isPlaying,
        builder: (context, snapshot) => IconButton(
          tooltip: snapshot.data == true ? tr("暂停") : tr("播放"),
          iconSize: compact ? 40 : (_landscape ? 56 : 64),
          padding: _landscape ? EdgeInsets.zero : const EdgeInsets.all(8),
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          icon: Icon(
            snapshot.data == true
                ? Icons.pause_rounded
                : Icons.play_arrow_rounded,
          ),
          onPressed: _player.currentTrack.value == null
              ? null
              : _player.togglePlayPause,
        ),
      ),
      IconButton(
        tooltip: tr("下一首"),
        iconSize: compact ? 30 : (_landscape ? 36 : 42),
        padding: _landscape ? EdgeInsets.zero : const EdgeInsets.all(8),
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        icon: const Icon(Icons.skip_next_rounded),
        onPressed: _player.currentTrack.value == null ? null : _player.next,
      ),
    ],
  );

  Widget _qualityButton() => ValueListenableBuilder<String?>(
    valueListenable: _player.activeQualityNotifier,
    builder: (context, actual, _) => ValueListenableBuilder<String>(
      valueListenable: _player.preferredQualityNotifier,
      builder: (context, preferred, _) => ValueListenableBuilder<String?>(
        valueListenable: _player.lastPlayedQualityNotifier,
        builder: (context, lastPlayed, _) => IconButton(
          tooltip: tr(
            _player.currentTrack.value?.isLocal == true || widget.localWorkspace
                ? "文件音质"
                : "播放音质",
          ),
          constraints: const BoxConstraints.tightFor(width: 48, height: 48),
          onPressed: _player.currentTrack.value == null
              ? null
              : () async {
                  final track = _player.currentTrack.value!;
                  final playbackToken = _player.lyricPlaybackToken;
                  if (track.isLocal) {
                    await showLocalTrackQualityDetails(context, track);
                    return;
                  }
                  final choice = await showTrackQualityPicker(
                    context,
                    track,
                    title: tr("播放音质"),
                    selected: actual ?? lastPlayed ?? preferred,
                    playbackDetails: AudioPlaybackDetails(
                      source: _player.handler.audioInfo,
                      inspect: _player.handler.player.audioDiagnostics,
                    ),
                  );
                  if (choice == null ||
                      !context.mounted ||
                      _player.lyricPlaybackToken != playbackToken) {
                    return;
                  }
                  try {
                    await _player.switchQuality(
                      choice.$2,
                      track: choice.$1,
                      expectedPlaybackToken: playbackToken,
                    );
                    if (!context.mounted) return;
                    final error = _player.playbackError.value;
                    if (error != null) {
                      ScaffoldMessenger.of(context)
                          .showSnackBar(SnackBar(content: Text(error)));
                    }
                  } catch (error) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(tr("音质切换失败：{0}", [error]))),
                      );
                    }
                  }
                },
          icon: SizedBox(
            width: 32,
            height: 24,
            child: Center(
              child: Text(
                _player.currentTrack.value?.isLocal == true
                    ? localQualityAbbreviation(
                            _player.currentTrack.value!.raw['localQuality'],
                          ) ??
                          '--'
                    : qualityAbbreviation(actual ?? lastPlayed ?? preferred),
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  color: _player.currentTrack.value == null
                      ? _disabledActionColor
                      : _actionColor,
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                  height: 1,
                  letterSpacing: 0,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  void _openComments() {
    final track = _player.currentTrack.value;
    if (track == null) return;
    Navigator.of(context).push(
      AdaptivePageRoute<void>(builder: (_) => MusicCommentsPage(track: track)),
    );
  }

  Widget _bottomActions() => PlayerBottomActions(
    quality: _qualityButton(),
    loopMode: _player.loopModeNotifier,
    shuffle: _player.shuffleNotifier,
    onCycleMode: _player.cyclePlaybackMode,
    onEffects: () => showAudioEffectsSheet(context),
    onSecondary: widget.localWorkspace
        ? () => openSleepTimerPage(context)
        : _player.currentTrack.value == null
        ? null
        : _openComments,
    onQueue: _openQueue,
    localWorkspace: widget.localWorkspace,
  );

  // ---- 歌词视口 ----

  Widget _buildLyricViewport(LyricPalette palette) =>
      _buildLyricViewportContent(palette);

  Widget _buildLyricViewportContent(LyricPalette palette) {
    if (_loadingLyric) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_lyricError != null) {
      return Center(
        child: Text(tr("歌词加载失败"), style: TextStyle(color: palette.normal)),
      );
    }
    if (_lines.isEmpty) {
      return Center(
        child: Text(tr("暂无歌词"), style: TextStyle(color: palette.normal)),
      );
    }

    return AnimatedBuilder(
      animation: Listenable.merge([_activeLine, _interludePresence]),
      builder: (context, _) {
        final currentIndex = _activeLine.value;
        if (currentIndex >= 0) {
          // 每帧调用 animateTo 会打断手势，只在行切换时滚动。
          _scheduleAutoScroll(currentIndex);
        }
        return LayoutBuilder(
          builder: (context, constraints) {
            // Capture the reader's visual line before invalidating old heights.
            // This is Flutter typography geometry, not lyric timeline logic.
            final manualAnchor = _manualMode && _scrollController.hasClients
                ? _viewportMetrics.anchorAt(
                    offset: _scrollController.offset,
                    viewportHeight: _lyricViewportHeight,
                    topPadding: _lyricTopPadding,
                  )
                : null;
            final mobileLyrics =
                constraints.maxWidth < 600 ||
                MediaQuery.sizeOf(context).shortestSide < 600;
            var latestBufferedGroup = _activeLine.value;
            for (
              var groupIndex = 0;
              groupIndex < _groups.length;
              groupIndex++
            ) {
              if (_hotLines.contains(_groups[groupIndex].main)) {
                latestBufferedGroup = groupIndex;
              }
            }
            final resized =
                (_lyricViewportHeight - constraints.maxHeight).abs() > .5;
            _lyricViewportHeight = constraints.maxHeight;
            final interlude = _interludePresence.interval;
            final dotsGeometry = LyricInterludeGeometry(
              fontSize: MediaQuery.textScalerOf(context)
                  .scale(_lyricDisplay.fontSize),
              windowHeight: MediaQuery.sizeOf(context).height,
              contentWidth: constraints.maxWidth,
            );
            final dotsHeight =
                dotsGeometry.height * _interludePresence.visibility;
            if (_viewportMetrics.setInterludeSpace(
              interlude?.nextGroup ?? -1,
              interlude == null ? 0 : dotsHeight,
              shiftPrevious: interlude != null && interlude.nextGroup > 0,
            )) {
              _lyricGeometry.invalidate();
              _lastAutoScrollIndex = -1;
            }
            final scale = MediaQuery.textScalerOf(context).scale(1);
            final layoutChanged = _viewportMetrics.updateLayoutSignature(
              '${constraints.maxWidth.toStringAsFixed(1)}@'
              '${scale.toStringAsFixed(3)}@${_lyricDisplay.fontSize}@'
              '${_lyricDisplay.translation}@${_lyricDisplay.romaji}@${_lyricDisplay.alignment}',
            );
            if (layoutChanged || _measuredLines != _lines) {
              _measuredLines = _lines;
              // Measure once per content/width/font change, not while animating.
              // Exact prefix heights avoid repeated estimate/correction jumps.
              _lineHeights.clear();
              _groupBeforeHeights.clear();
              for (var i = 0; i < _lines.length; i++) {
                final line = _lines[i];
                final originalSize = LyricFont.originalSize(
                  _lyricDisplay.fontSize,
                  background: line.isBG,
                );
                double height(String text, TextStyle style) {
                  return measureNativeLyric(
                    text: text,
                    style: style,
                    direction: Directionality.of(context),
                    textScaler: MediaQuery.textScalerOf(context),
                    width: constraints.maxWidth - 16,
                  ).height;
                }

                _lineHeights.add(
                  32 +
                      height(
                        line.text,
                        LyricFont.lineStyle(
                          originalSize,
                          palette.current,
                        ).copyWith(
                          height:
                              line.words?.any((w) => w.ruby.isNotEmpty) == true
                              ? 1.95
                              : 1.4,
                        ),
                      ) +
                      (_lyricDisplay.translation &&
                              line.translation?.isNotEmpty == true
                          ? 2 +
                                height(
                                  line.translation!,
                                  LyricFont.translationStyle(
                                    originalSize,
                                    palette.translation,
                                  ),
                                )
                          : 0) +
                      (_lyricDisplay.romaji &&
                              line.romanization?.isNotEmpty == true
                          ? height(
                              line.romanization!,
                              LyricFont.romanizationStyle(
                                originalSize,
                                palette.translation,
                              ),
                            )
                          : 0),
                );
              }
            }
            for (
              var groupIndex = 0;
              groupIndex < _groups.length;
              groupIndex++
            ) {
              final group = _groups[groupIndex];
              final active = _hotLines.contains(group.main);
              final snapGeometry =
                  _needsLyricResumePosition ||
                  MediaQuery.disableAnimationsOf(context);
              final beforeTotal = group.backgrounds
                  .where((row) => row.before)
                  .fold<double>(0, (sum, row) => sum + _lineHeights[row.line]);
              final beforeHeight = snapGeometry
                  ? (active || !_player.isPlaying ? beforeTotal : 0.0)
                  : (_groupBeforeHeights[groupIndex] ??
                        (active || !_player.isPlaying ? beforeTotal : 0.0));
              final height =
                  _lineHeights[group.main] +
                  beforeHeight +
                  (active
                      ? group.backgrounds
                            .where((row) => !row.before)
                            .fold<double>(
                              0,
                              (sum, row) => sum + _lineHeights[row.line],
                            )
                      : 0.0);
              _onLineMeasured(groupIndex, height);
            }
            _lyricTopPadding = _viewportMetrics.topPaddingFor(
              _lyricViewportHeight,
            );

            if (_needsLyricResumePosition &&
                _clock.lyricsVisible &&
                !_manualMode &&
                currentIndex >= 0 &&
                _scrollController.hasClients) {
              // Use the NEW measured geometry before laying out/painting the
              // retained list. Clamping to last frame's scroll extent or
              // jumping in a post-frame callback exposes stale rows on resize.
              final target = _viewportMetrics.offsetFor(
                index: currentIndex,
                viewportHeight: _lyricViewportHeight,
                topPadding: _lyricTopPadding,
              );
              _lyricSpring.stop();
              _autoScrollRevision++;
              _scrollController.position.correctBy(
                target - _scrollController.offset,
              );
              _lyricScrollTarget.value = LyricScrollTarget(
                target,
                currentIndex,
                false,
              );
              _lastAutoScrollIndex = currentIndex;
              _initialLyricPositioned = true;
              _needsLyricResumePosition = false;
            }
            if (resized || layoutChanged) {
              _measurementCorrection?.cancel();
              _lyricSpring.stop();
              final revision = ++_viewportRevision;
              final lines = _lines;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted ||
                    revision != _viewportRevision ||
                    lines != _lines ||
                    !_scrollController.hasClients) {
                  return;
                }
                if (_manualMode && manualAnchor != null) {
                  final target = _viewportMetrics.offsetForAnchor(
                    anchor: manualAnchor,
                    viewportHeight: _lyricViewportHeight,
                    topPadding: _lyricTopPadding,
                  );
                  _followOffset = _viewportMetrics.offsetFor(
                    index: _activeLine.value,
                    viewportHeight: _lyricViewportHeight,
                    topPadding: _lyricTopPadding,
                  );
                  _scrollController.jumpTo(
                    target.clamp(
                      0.0,
                      _scrollController.position.maxScrollExtent,
                    ),
                  );
                } else if (!_manualMode && _clock.lyricsVisible) {
                  _scrollToLine(_activeLine.value, animate: false);
                }
              });
            }
            return NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification is ScrollStartNotification &&
                    notification.dragDetails != null) {
                  _enterManualDrag();
                } else if (notification is ScrollEndNotification &&
                    _manualMode) {
                  _scheduleBrowseReturn();
                }
                return false;
              },
              child: Stack(
                children: [
                  ValueListenableBuilder<int>(
                    valueListenable: _lyricGeometry,
                    builder: (context, revision, child) {
                      _lyricTopPadding = _viewportMetrics.topPaddingFor(
                        _lyricViewportHeight,
                      );
                      return ListView.builder(
                        controller: _scrollController,
                        addRepaintBoundaries: !mobileLyrics,
                        itemExtentBuilder: (index, _) =>
                            _viewportMetrics.heightAt(index),

                        padding: EdgeInsets.only(
                          top: _lyricTopPadding,
                          bottom: _viewportMetrics.bottomPaddingFor(
                            _lyricViewportHeight,
                          ),
                        ),
                        itemCount: _groups.length,
                        itemBuilder: (context, groupIndex) {
                          final group = _groups[groupIndex];
                          final sourceLines = _lines;
                          final groupActive = _hotLines.contains(group.main);
                          Widget row(int index) => GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _seekToLyricLine(index),
                            child: LyricLineTile(
                              line: _lines[index],
                              clock: _clock,
                              palette: palette,
                              isActive: _hotLines.contains(index),
                              nonDynamic: _nativeTimeline.isNonDynamic,
                              presentationActive: groupActive,
                              browsing: false,
                              alignmentOverride: _lines[group.main].isDuet
                                  ? TextAlign.right
                                  : TextAlign.left,
                              resumeRevision: _lyricResumeRevision,
                              display: _lyricDisplay,
                            ),
                          );
                          final lyricGroup = LyricScrollMotion(
                            key: ObjectKey(_lines[group.main]),
                            scroll: _scrollController,
                            target: _lyricScrollTarget,
                            index: groupIndex,
                            enabled:
                                !_manualMode &&
                                !MediaQuery.disableAnimationsOf(context),
                            child: LyricGroupEffect(
                              opacity: NativeLyricMath.groupOpacity(
                                _nativeTimeline.isNonDynamic,
                                groupActive,
                              ),
                              blurEnabled: !mobileLyrics,
                              blur: mobileLyrics
                                  ? 0
                                  : NativeLyricMath.groupBlur(
                                      groupIndex,
                                      _activeLine.value,
                                      latestBufferedGroup,
                                      groupActive,
                                      _manualMode,
                                      MediaQuery.sizeOf(context).width <= 1024,
                                    ),
                              resumeRevision: _lyricResumeRevision,
                              child: LyricGroupView(
                                group: group,
                                heights: _lineHeights,
                                alignment:
                                    _lyricDisplay.alignment ??
                                    (_lines[group.main].isDuet
                                        ? TextAlign.right
                                        : TextAlign.left),
                                onHeightChanged: (height) => _onGroupMeasured(
                                  groupIndex,
                                  sourceLines,
                                  height,
                                  groupActive,
                                ),
                                onUnmount: () => _forgetGroupMeasurement(
                                  groupIndex,
                                  sourceLines,
                                ),
                                lineBuilder: row,
                                active: groupActive,
                                playing: _player.isPlaying,
                                motionEnabled: !MediaQuery.disableAnimationsOf(
                                  context,
                                ),
                                parameters: _lyricSpringParameters,
                                resumeRevision: _lyricResumeRevision,
                              ),
                            ),
                          );
                          final waitingHere =
                              interlude?.nextGroup == groupIndex;
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (waitingHere)
                                LyricInterludeSpace(
                                  presence: _interludePresence,
                                  position: _clock.lyricPosition,
                                  geometry: dotsGeometry,
                                  color: palette.current,
                                  alignment:
                                      _lyricDisplay.alignment ??
                                      (_lines[interlude!.nextLine].isDuet
                                          ? TextAlign.right
                                          : TextAlign.left),
                                ),
                              lyricGroup,
                            ],
                          );
                        },
                      );
                    },
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  List<LyricLine>? _measuredLines;
  bool _initialLyricPositioned = false;
  int _lastAutoScrollIndex = -1;
  int _autoScrollRevision = 0;
  Timer? _measurementCorrection;

  void _onGroupMeasured(
    int index,
    List<LyricLine> source,
    double height,
    bool reportedActive,
  ) {
    if (!mounted || source != _lines) return;
    final group = _groups[index];
    final after = reportedActive
        ? group.backgrounds
              .where((row) => !row.before)
              .fold<double>(0, (sum, row) => sum + _lineHeights[row.line])
        : 0.0;
    _groupBeforeHeights[index] = (height - _lineHeights[group.main] - after)
        .clamp(0, double.infinity);
    final currentAfter = _hotLines.contains(group.main)
        ? group.backgrounds
              .where((row) => !row.before)
              .fold<double>(0, (sum, row) => sum + _lineHeights[row.line])
        : 0.0;
    _onLineMeasured(
      index,
      _lineHeights[group.main] + _groupBeforeHeights[index]! + currentAfter,
    );
  }

  void _forgetGroupMeasurement(int index, List<LyricLine> source) {
    if (!mounted ||
        source != _lines ||
        index >= _groups.length ||
        _lineHeights.isEmpty) {
      return;
    }
    _groupBeforeHeights.remove(index);
    final group = _groups[index];
    final active = _hotLines.contains(group.main);
    final height =
        _lineHeights[group.main] +
        group.backgrounds.fold<double>(
          0,
          (sum, row) =>
              sum +
              ((row.before ? active || !_player.isPlaying : active)
                  ? _lineHeights[row.line]
                  : 0),
        );
    _onLineMeasured(index, height);
  }

  void _onLineMeasured(int index, double height) {
    if (!mounted) return;
    final changed = _viewportMetrics.recordHeight(index, height);
    if (!changed) return;
    _lyricGeometry.invalidate();
    if (index > _lastAutoScrollIndex) return;
    _measurementCorrection?.cancel();
    _measurementCorrection = Timer(Duration.zero, () {
      if (mounted && _clock.lyricsVisible) {
        _lyricTopPadding = _viewportMetrics.topPaddingFor(_lyricViewportHeight);
        _scrollToLine(_lastAutoScrollIndex, animate: _initialLyricPositioned);
      }
    });
  }

  void _scheduleAutoScroll(int index) {
    if (!_clock.lyricsVisible) return;
    if (index == _lastAutoScrollIndex) return;
    _lastAutoScrollIndex = index;
    final revision = ++_autoScrollRevision;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          revision != _autoScrollRevision ||
          !_clock.lyricsVisible) {
        return;
      }
      _scrollToLine(index, animate: _initialLyricPositioned);
      if (_scrollController.hasClients) {
        _initialLyricPositioned = true;
      } else {
        _lastAutoScrollIndex = -1;
      }
    });
  }

  void _seekToLyricLine(int index) {
    if (index < 0 || index >= _lines.length) return;
    _needsLyricTimelineSeek = true;
    _interludeRestartRequested = true;
    _lyricSpring.stop();
    _manualExitTimer?.cancel();
    _autoScrollRevision++;
    _measurementCorrection?.cancel();
    setState(() {
      _manualMode = false;
      _lastAutoScrollIndex = -1;
    });
    unawaited(
      _player.handler
          .seek(_clock.audioPositionForLyric(_lines[index].startTime))
          .then((_) {
            if (!mounted) return;
            _needsLyricTimelineSeek = true;
            _interludeRestartRequested = true;
            if (_clock.lyricsVisible) _onLyricTick();
          }),
    );
  }

  void _enterManualDrag() {
    _manualExitTimer?.cancel();
    if (_manualMode) return;
    if (!_lyricSpring.isAnimating) {
      _followOffset = _scrollController.offset;
    }
    setState(() => _manualMode = true);
  }

  void _scheduleBrowseReturn() {
    _manualExitTimer?.cancel();
    _manualExitTimer = Timer(const Duration(seconds: 5), () {
      if (!mounted ||
          !_manualMode ||
          (_scrollController.hasClients &&
              _scrollController.position.isScrollingNotifier.value)) {
        return;
      }
      _lyricSpring.stop();
      setState(() {
        _manualMode = false;
        _lastAutoScrollIndex = -1;
      });
    });
  }
}

/// 单行歌词：卡拉OK填充 + 重绘阈值节流（PORTING §2.2：0.001/0.005）。
class LyricLineTile extends StatefulWidget {
  const LyricLineTile({
    super.key,
    required this.line,
    required this.clock,
    required this.palette,
    required this.isActive,
    this.display = const LyricDisplayOptions(),
    this.resumeRevision = 0,
    this.alignmentOverride,
    this.nonDynamic = false,
    this.presentationActive,
    this.browsing = false,
  });
  final LyricLine line;
  final LyricClock clock;
  final LyricPalette palette;
  final bool isActive, nonDynamic, browsing;
  final bool? presentationActive;
  final LyricDisplayOptions display;
  final int resumeRevision;
  final TextAlign? alignmentOverride;
  @override
  State<LyricLineTile> createState() => _LyricLineTileState();
}

class _LyricLineTileState extends State<LyricLineTile>
    with SingleTickerProviderStateMixin {
  ValueListenable<LyricLineInk>? _liveInk;
  bool _reduced = false;
  late final _mainInk = ValueNotifier<LyricTextInk>(_currentInk());
  late final _romanizationInk = ValueNotifier<LyricTextInk>(
    _currentRomanizationInk(),
  );
  Duration? _releasePosition;
  LyricLine? _romanization;
  LyricLine get _romanizationLine => _romanization ??= LyricLine(
    startTime: widget.line.startTime,
    text: widget.line.romanization!,
    words: widget.line.romanizationWords,
    lineDuration: widget.line.lineDuration,
  );
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1000),
    value: widget.isActive ? 0 : 1,
  );

  double get _activity => _reduced
      ? (widget.isActive ? 1 : 0)
      : NativeLyricMath.motion(_fade.value * 1000, 1000, 2);

  LyricTextInk _currentInk([double? currentActivity]) {
    final palette = widget.palette;
    final activity = currentActivity ?? _activity;
    final ink = _liveInk?.value;
    final bright = widget.nonDynamic
        ? palette.current
        : ink != null
        ? palette.current.withValues(alpha: palette.current.a * ink.bright)
        : Color.lerp(palette.normal, palette.current, activity)!;
    final dark = ink != null
        ? palette.current.withValues(alpha: palette.current.a * ink.dark)
        : Color.lerp(
            palette.normal,
            palette.current.withValues(alpha: .38),
            activity,
          )!;
    return LyricTextInk(
      dimColor: dark,
      brightColor: bright,
      activity: activity,
    );
  }

  LyricTextInk _currentRomanizationInk([double? currentActivity]) =>
      LyricTextInk(
        dimColor: widget.palette.current.withValues(
          alpha: widget.palette.current.a * .55,
        ),
        brightColor: widget.palette.current.withValues(
          alpha: widget.palette.current.a * .85,
        ),
        activity: currentActivity ?? _activity,
      );

  void _refreshInk() {
    void update(ValueNotifier<LyricTextInk> target, LyricTextInk next) {
      final old = target.value;
      if (old.dimColor != next.dimColor ||
          old.brightColor != next.brightColor ||
          old.activity != next.activity) {
        target.value = next;
      }
    }

    final activity = _activity;
    update(_mainInk, _currentInk(activity));
    update(_romanizationInk, _currentRomanizationInk(activity));
  }

  @override
  void initState() {
    super.initState();
    _fade.addListener(_refreshInk);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    final ink = LyricLineInkScope.maybeOf(context);
    if (_liveInk != ink) {
      _liveInk?.removeListener(_refreshInk);
      _liveInk = ink;
      _liveInk?.addListener(_refreshInk);
    }
    _refreshInk();
  }

  @override
  void didUpdateWidget(covariant LyricLineTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.line != widget.line) _romanization = null;
    if (widget.nonDynamic ||
        oldWidget.nonDynamic != widget.nonDynamic ||
        oldWidget.line != widget.line ||
        widget.isActive ||
        oldWidget.resumeRevision != widget.resumeRevision) {
      _releasePosition = null;
      _fade.stop();
      _fade.value = widget.isActive ? 0 : 1;
    } else if (oldWidget.isActive) {
      _releasePosition = widget.clock.lyricPosition.value;
      _fade.forward(from: 0);
    }
    _refreshInk();
  }

  @override
  void dispose() {
    _liveInk?.removeListener(_refreshInk);
    _fade.removeListener(_refreshInk);
    _mainInk.dispose();
    _romanizationInk.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final line = widget.line;
    final palette = widget.palette;
    final display = widget.display;
    final originalSize = LyricFont.originalSize(
      display.fontSize,
      background: line.isBG,
    );
    final alignment =
        display.alignment ??
        widget.alignmentOverride ??
        (line.isDuet ? TextAlign.right : TextAlign.left);
    final timedRomanization =
        !widget.nonDynamic && line.romanizationWords.isNotEmpty;
    Widget subline(Widget child, {required bool romanization}) =>
        LyricSecondaryOpacity(
          primaryAlpha: _mainInk.value.brightColor.a,
          baseAlpha: palette.current.a,
          romanization: romanization,
          wordTimed: romanization && timedRomanization,
          paintInk: _mainInk,
          child: child,
        );
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: LyricFont.horizontalPadding,
        vertical: 16,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (display.romaji && line.romanization?.isNotEmpty == true)
            subline(
              timedRomanization
                  ? KaraokeText(
                      line: _romanizationLine,
                      position: widget.clock.lyricPosition,
                      frozenPosition: _releasePosition,
                      textAlign: alignment,
                      style: LyricFont.romanizationStyle(
                        originalSize,
                        palette.current,
                      ),
                      dimColor: _romanizationInk.value.dimColor,
                      brightColor: _romanizationInk.value.brightColor,
                      paintInk: _romanizationInk,
                    )
                  : NativePlainLyric(
                      line.romanization!,
                      textAlign: alignment,
                      style: LyricFont.romanizationStyle(
                        originalSize,
                        palette.current,
                      ),
                    ),
              romanization: true,
            ),
          if (!widget.nonDynamic && line.hasWordByWord)
            KaraokeText(
              line: line,
              position: widget.clock.lyricPosition,
              frozenPosition: _releasePosition,
              style: LyricFont.lineStyle(originalSize, palette.current),
              textAlign: alignment,
              dimColor: _mainInk.value.dimColor,
              brightColor: _mainInk.value.brightColor,
              paintInk: _mainInk,
            )
          else
            NativePlainLyric(
              line.text,
              textAlign: alignment,
              style: LyricFont.lineStyle(
                originalSize,
                _mainInk.value.brightColor,
              ),
              paintInk: _mainInk,
            ),
          if (display.translation && line.translation?.isNotEmpty == true)
            subline(
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: NativePlainLyric(
                  line.translation!,
                  textAlign: alignment,
                  style: LyricFont.translationStyle(
                    originalSize,
                    palette.current,
                  ),
                ),
              ),
              romanization: false,
            ),
        ],
      ),
    );
  }
}
