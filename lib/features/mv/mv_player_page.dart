import 'package:baka_music/l10n/app_locale.dart';

import 'dart:async';
import 'dart:io';

import '../../download/download_service.dart';
import '../../services/backup_file_service.dart';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../../data/model/models.dart';
import '../../data/model/music_video.dart';
import '../../rust/bridge.dart';
import '../../player/player_screen_awake.dart';
import '../../ui/system_bars.dart';
import '../../services/mv_playback_controller.dart';
import '../../services/player_service.dart';
import 'mv_labels.dart';
import 'mv_player_surface.dart';

class MvPlayerPage extends StatefulWidget {
  const MvPlayerPage({super.key, required this.track});
  final Track track;

  @override
  State<MvPlayerPage> createState() => _MvPlayerPageState();
}

class _MvPlayerPageState extends State<MvPlayerPage>
    with WidgetsBindingObserver {
  late final MvPlaybackController _playback;
  Future<void> Function(bool)? _releaseMusic;
  StreamSubscription<dynamic>? _noisy;
  StreamSubscription<AudioInterruptionEvent>? _interruptions;
  bool _fullscreen = false;
  bool _closing = false;
  bool _foreground = true;
  bool _controls = true;
  double? _dragPosition;
  String? _startError;
  Timer? _hideTimer;
  Future<void>? _cleanupFuture;
  String? _downloadQuality;
  bool _optionsOpen = false;
  final _downloads = DownloadService.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _downloads.tasksNotifier.addListener(_downloadChanged);
    _playback = MvPlaybackController(
      resolve: (quality) =>
          RustBridge.instance.getMvSource(widget.track, quality: quality),
    );
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      final release = await PlayerService.instance.suspendForVideo();
      if (!mounted || _closing) {
        await release(_foreground);
        return;
      }
      _releaseMusic = release;
      PlayerService.instance.handler.attachVideo(_playback, widget.track);
      final session = await AudioSession.instance;
      if (!mounted || _closing) return;
      _noisy = session.becomingNoisyEventStream.listen(
        (_) => unawaited(_playback.pauseForInterruption()),
      );
      _interruptions = session.interruptionEventStream.listen((event) {
        if (event.begin) unawaited(_playback.pauseForInterruption());
      });
      await _playback.load();
      _revealControls();
    } catch (_) {
      if (mounted) setState(() => _startError = tr("MV 播放器启动失败"));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    // Foreground state only controls UI/music restoration, not MV playback.
    if (_foreground && _fullscreen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _fullscreen) unawaited(_applySystemUi());
      });
    }
  }

  void _revealControls() {
    if (!mounted) return;
    _hideTimer?.cancel();
    setState(() => _controls = true);
    if (_optionsOpen) return;
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted &&
          (_playback.player?.value.isPlaying ?? false) &&
          _dragPosition == null) {
        setState(() => _controls = false);
      }
    });
  }

  Future<void> _setFullscreen(bool value) async {
    setState(() => _fullscreen = value);
    await SystemChrome.setPreferredOrientations(
      value
          ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
          : [],
    );
    await _applySystemUi();
    _revealControls();
  }

  Future<void> _applySystemUi() => _fullscreen
      ? SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky)
      : enableBakaEdgeToEdge();

  Future<void> _back() async {
    if (_fullscreen) {
      await _setFullscreen(false);
      return;
    }
    if (_closing) return;
    setState(() => _closing = true);
    await _cleanup();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _cleanup() => _cleanupFuture ??= _cleanupOnce();

  Future<void> _cleanupOnce() async {
    _hideTimer?.cancel();
    await _noisy?.cancel();
    await _interruptions?.cancel();
    try {
      await _playback.close();
    } finally {
      await SystemChrome.setPreferredOrientations([]);
      await enableBakaEdgeToEdge();
      final release = _releaseMusic;
      _releaseMusic = null;
      await release?.call(_foreground);
    }
  }

  @override
  void dispose() {
    _closing = true;
    WidgetsBinding.instance.removeObserver(this);
    _downloads.tasksNotifier.removeListener(_downloadChanged);
    _hideTimer?.cancel();
    unawaited(_cleanup());
    _playback.dispose();
    super.dispose();
  }

  void _downloadChanged() {
    if (mounted && !_closing) setState(() {});
  }

  DownloadTask? get _downloadTask {
    final quality = _downloadQuality ?? _playback.source?.quality;
    return quality == null ? null : _downloads.videoTask(widget.track, quality);
  }

  Future<void> _download() async {
    final source = _playback.source;
    if (source == null) return;
    _hideTimer?.cancel();
    var task = _downloadTask;
    task ??= _downloads.videoTask(widget.track, source.quality);
    if (task != null &&
        (task.state == DownloadTaskState.queued ||
            task.state == DownloadTaskState.downloading ||
            task.state == DownloadTaskState.completed)) {
      _downloadQuality = task.requestedQuality ?? task.quality;
      final action = await _showOptions<String>(
        MvDownloadTaskSheet(task: task, service: _downloads),
      );
      if (!mounted || action != 'choose') {
        _revealControls();
        return;
      }
    }
    final quality = await _showOptions<String>(
      MvQualitySheet(track: widget.track, source: source, forDownload: true),
    );
    if (!mounted || quality == null) {
      _revealControls();
      return;
    }
    // The selection sheet can discover tiers absent from the initial response.
    final option =
        source.qualities.where((q) => q.key == quality).firstOrNull ??
        VideoQuality(key: quality, label: quality);
    _downloadQuality = quality;
    try {
      final added = await _downloads.enqueueVideo(widget.track, option);
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(added ? tr('MV 已加入下载列表') : tr('该画质已在下载列表中'))),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tr('MV 下载失败，请重试'))));
      }
    }
    _revealControls();
  }

  Future<void> _chooseQuality() async {
    final source = _playback.source;
    if (source == null || _playback.busy) return;
    _hideTimer?.cancel();
    final key = await _showOptions<String>(
      MvQualitySheet(track: widget.track, source: source),
    );
    if (!mounted) return;
    if (key != null && (key != source.quality || _playback.player == null)) {
      await _playback.load(quality: key);
    }
    _revealControls();
  }

  Future<void> _chooseSpeed() async {
    _hideTimer?.cancel();
    final speed = await _showOptions<double>(
      MvSpeedSheet(speed: _playback.speed),
    );
    if (!mounted) return;
    if (speed != null) await _playback.setSpeed(speed);
    _revealControls();
  }

  Future<void> _chooseVolume() async {
    _hideTimer?.cancel();
    await _showOptions<void>(MvVolumeSheet(playback: _playback));
    if (mounted) _revealControls();
  }

  Future<T?> _showOptions<T>(Widget child) async {
    _optionsOpen = true;
    _hideTimer?.cancel();
    try {
      return await _presentOptions<T>(child);
    } finally {
      _optionsOpen = false;
      _revealControls();
    }
  }

  Future<T?> _presentOptions<T>(Widget child) {
    final theme = ThemeData.dark(useMaterial3: true).copyWith(
      colorScheme: const ColorScheme.dark(
        primary: Colors.white,
        onPrimary: Colors.black,
        surface: Color(0xFF191B1F),
        onSurface: Colors.white,
        onSurfaceVariant: Color(0xFFA4A7AE),
      ),
    );
    final content = Theme(data: theme, child: child);
    final size = MediaQuery.sizeOf(context);
    if (size.width > size.height) {
      return showGeneralDialog<T>(
        context: context,
        barrierDismissible: true,
        barrierLabel: MaterialLocalizations.of(context)
            .modalBarrierDismissLabel,
        barrierColor: Colors.black38,
        transitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (context, _, _) => SafeArea(
          child: Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                width: (size.width * .52).clamp(260.0, 340.0),
                child: Material(
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(12),
                  clipBehavior: Clip.antiAlias,
                  child: content,
                ),
              ),
            ),
          ),
        ),
        transitionBuilder: (context, animation, _, child) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween(begin: const Offset(.08, 0), end: Offset.zero)
                .animate(
                  CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeOutCubic,
                  ),
                ),
            child: child,
          ),
        ),
      );
    }
    return showModalBottomSheet<T>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: theme.colorScheme.surface,
      constraints: const BoxConstraints(maxWidth: 560),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      clipBehavior: Clip.antiAlias,
      builder: (_) => content,
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return PopScope(
      canPop: _closing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_back());
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: bakaSystemBarStyle(Brightness.dark),
          child: AnimatedBuilder(
            animation: _playback,
            builder: (context, _) {
              final player = _playback.player;
              final value = player?.value;
              final buffered = value?.buffered;
              return PlayerScreenAwake(
                enabled:
                    !_closing &&
                    (value?.isPlaying ?? false) &&
                    !(value?.isCompleted ?? false) &&
                    !(value?.hasError ?? false),
                child: MvPlayerSurface(
                  video: Center(
                    child: player != null && value!.isInitialized
                        ? AspectRatio(
                            aspectRatio: value.aspectRatio,
                            child: VideoPlayer(player),
                          )
                        : const SizedBox.shrink(),
                  ),
                  title: widget.track.title,
                  artist: widget.track.artists.join(' / '),
                  visible:
                      _controls ||
                      _playback.busy ||
                      _playback.error != null ||
                      (value?.isCompleted ?? false),
                  playing: value?.isPlaying ?? false,
                  loading: _playback.busy || (value?.isBuffering ?? false),
                  changingSource: _playback.busy,
                  ready: player != null && (value?.isInitialized ?? false),
                  fullscreen: _fullscreen,
                  muted: _playback.volume == 0,
                  position: Duration(
                    milliseconds:
                        _dragPosition?.round() ??
                        value?.position.inMilliseconds ??
                        0,
                  ),
                  duration: value?.duration ?? Duration.zero,
                  buffered: buffered != null && buffered.isNotEmpty
                      ? buffered.last.end
                      : Duration.zero,
                  speed: _playback.speed,
                  quality: _playback.source?.qualityLabel,
                  onDownload: _playback.source == null ? null : _download,
                  downloadState: switch (_downloadTask?.state) {
                    DownloadTaskState.queued => MvDownloadState.queued,
                    DownloadTaskState.downloading =>
                      MvDownloadState.downloading,
                    DownloadTaskState.completed => MvDownloadState.completed,
                    DownloadTaskState.failed ||
                    DownloadTaskState.cancelled => MvDownloadState.failed,
                    _ => MvDownloadState.idle,
                  },
                  downloadProgress: (_downloadTask?.totalBytes ?? 0) > 0
                      ? _downloadTask!.progress
                      : null,
                  error: _startError ?? _playback.error,
                  onBack: _back,
                  onToggleControls: () {
                    if (_controls) {
                      _hideTimer?.cancel();
                      setState(() => _controls = false);
                    } else {
                      _revealControls();
                    }
                  },
                  onTogglePlay: () {
                    unawaited(_playback.toggle());
                    _revealControls();
                  },
                  onVolume: _chooseVolume,
                  onFullscreen: () => _setFullscreen(!_fullscreen),
                  onSpeed: _chooseSpeed,
                  onQuality: _playback.source == null ? null : _chooseQuality,
                  onRetry: _startError != null
                      ? null
                      : () => _playback.load(
                          quality:
                              _playback.failedQuality ??
                              _playback.source?.quality,
                        ),
                  onSeekStart: () => _hideTimer?.cancel(),
                  onSeek: (v) => setState(() => _dragPosition = v),
                  onSeekEnd: (v) {
                    unawaited(
                      _playback.seek(Duration(milliseconds: v.round())),
                    );
                    setState(() => _dragPosition = null);
                    _revealControls();
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class MvQualitySheet extends StatefulWidget {
  const MvQualitySheet({
    super.key,
    required this.track,
    required this.source,
    this.forDownload = false,
  });
  final bool forDownload;
  final Track track;
  final VideoSource source;

  @override
  State<MvQualitySheet> createState() => _MvQualitySheetState();
}

class _MvQualitySheetState extends State<MvQualitySheet> {
  final Map<String, String> _sizes = {};
  late VideoSource _source = widget.source;
  bool _discovering = true;

  @override
  void initState() {
    super.initState();
    unawaited(_discover());
  }

  Future<void> _discover() async {
    try {
      if (RustBridge.isReady) {
        final discovered = await RustBridge.instance.discoverVideoQualities(
          widget.track,
          widget.source,
        );
        if (mounted) setState(() => _source = discovered);
      }
    } catch (_) {
      /* Existing known choices remain selectable offline. */
    }
    if (mounted) {
      setState(() => _discovering = false);
      await _loadSizes();
    }
  }

  Future<void> _loadSizes() async {
    for (final quality in _source.qualities) {
      if (!mounted) return;
      if (quality.sizeText.isNotEmpty) continue;
      var text = tr("大小未知");
      try {
        final source = quality.key == widget.source.quality
            ? widget.source
            : await RustBridge.instance.getMvSource(
                widget.track,
                quality: quality.key,
              );
        if (!mounted) return;
        // A plugin fallback must never label another resolution with this size.
        if (source.quality == quality.key) {
          text = await RustBridge.instance.videoSizeText(widget.track, source);
        }
      } catch (_) {
        /* Metadata failure does not disable a playable quality. */
      }
      if (mounted) setState(() => _sizes[quality.key] = text);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return _MvOptions(
      title: widget.forDownload ? tr("下载 MV · 选择画质") : tr("清晰度"),
      children: [
        if (_discovering) const LinearProgressIndicator(minHeight: 2),
        for (final quality in _source.qualities)
          _MvOptionRow(
            label: formatMvQualityLabel(quality.label, key: quality.key),
            detail: quality.sizeText.isNotEmpty
                ? quality.sizeText
                : _sizes[quality.key] ?? tr("正在获取…"),
            selected: quality.key == widget.source.quality,
            onTap: () => Navigator.pop(context, quality.key),
          ),
      ],
    );
  }
}

class MvDownloadTaskSheet extends StatelessWidget {
  const MvDownloadTaskSheet({
    super.key,
    required this.task,
    required this.service,
  });
  final DownloadTask task;
  final DownloadService service;

  @override
  Widget build(
    BuildContext context,
  ) => ValueListenableBuilder<List<DownloadTask>>(
    valueListenable: service.tasksNotifier,
    builder: (context, tasks, _) {
      final current = tasks.where((t) => t.id == task.id).firstOrNull ?? task;
      final active =
          current.state == DownloadTaskState.queued ||
          current.state == DownloadTaskState.downloading;
      return _MvOptions(
        title: tr('MV 下载'),
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(current.track.title),
                const SizedBox(height: 6),
                Text(
                  formatMvQualityLabel(
                    current.qualityLabel ?? current.quality,
                    key: current.quality,
                  ),
                ),
                if (active) ...[
                  const SizedBox(height: 12),
                  LinearProgressIndicator(
                    value: current.totalBytes > 0 ? current.progress : null,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    current.totalBytes > 0
                        ? '${(current.progress * 100).round()}%'
                        : tr('正在下载'),
                  ),
                ],
                if (current.error != null) Text(current.error!),
                if (current.state == DownloadTaskState.completed) ...[
                  const SizedBox(height: 12),
                  SelectableText(current.filePath),
                ],
              ],
            ),
          ),
          if (active)
            _MvOptionRow(
              label: tr('取消下载'),
              selected: false,
              onTap: () {
                unawaited(service.cancel(current.id));
              },
            ),
          if (current.canRetry)
            _MvOptionRow(
              label: tr('重新下载'),
              selected: false,
              onTap: () => service.retry(current.id),
            ),
          if (current.state == DownloadTaskState.completed &&
              File(current.filePath).existsSync())
            _MvOptionRow(
              label: tr('导出文件'),
              selected: false,
              onTap: () async {
                try {
                  final path = await BackupFileService.saveFile(
                    current.filePath,
                    mimeType: switch (current.filePath.split('.').last) {
                      'ts' => 'video/mp2t',
                      'flv' => 'video/x-flv',
                      'webm' => 'video/webm',
                      _ => 'video/mp4',
                    },
                  );
                  if (context.mounted && path != null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(tr('文件已导出：{0}', [path]))),
                    );
                  }
                } catch (_) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(SnackBar(content: Text(tr('导出失败，请重试'))));
                  }
                }
              },
            ),
          _MvOptionRow(
            label: tr('下载其他画质'),
            selected: false,
            onTap: () => Navigator.pop(context, 'choose'),
          ),
          _MvOptionRow(
            label: tr('关闭'),
            selected: false,
            onTap: () => Navigator.pop(context),
          ),
        ],
      );
    },
  );
}

class MvSpeedSheet extends StatelessWidget {
  const MvSpeedSheet({super.key, required this.speed});
  final double speed;

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return _MvOptions(
      title: tr("播放速度"),
      children: [
        for (final value in [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
          _MvOptionRow(
            label: formatMvSpeedLabel(value),
            selected: value == speed,
            onTap: () => Navigator.pop(context, value),
          ),
      ],
    );
  }
}

class MvVolumeSheet extends StatelessWidget {
  const MvVolumeSheet({super.key, required this.playback});
  final MvPlaybackController playback;

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return _MvOptions(
      title: tr("音量"),
      children: [
        AnimatedBuilder(
          animation: playback,
          builder: (context, _) {
            final colors = Theme.of(context).colorScheme;
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
              child: Row(
                children: [
                  IconButton(
                    tooltip: playback.volume == 0 ? tr("取消静音") : tr("静音"),
                    onPressed: playback.toggleMute,
                    icon: Icon(
                      playback.volume == 0
                          ? Icons.volume_off_rounded
                          : Icons.volume_up_rounded,
                    ),
                    color: colors.onSurface,
                  ),
                  Expanded(
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3,
                        activeTrackColor: colors.onSurface,
                        inactiveTrackColor: colors.onSurface.withValues(
                          alpha: .16,
                        ),
                        thumbColor: colors.onSurface,
                        overlayColor: colors.onSurface.withValues(alpha: .08),
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 6,
                        ),
                      ),
                      child: Slider(
                        key: const ValueKey('mv-volume-slider'),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        value: playback.volume,
                        onChanged: (value) =>
                            unawaited(playback.setVolume(value)),
                        semanticFormatterCallback: (value) =>
                            '${(value * 100).round()}%',
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 44,
                    child: Text(
                      '${(playback.volume * 100).round()}%',
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 13,
                        color: colors.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

class _MvOptions extends StatelessWidget {
  const _MvOptions({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .8,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: tr("关闭"),
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, size: 20),
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
            Divider(
              height: 1,
              color: Theme.of(context).colorScheme.onSurface
                  .withValues(alpha: .08),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
                children: children,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MvOptionRow extends StatelessWidget {
  const _MvOptionRow({
    required this.label,
    required this.selected,
    required this.onTap,
    this.detail,
  });
  final String label;
  final String? detail;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);

    final colors = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected
            ? colors.onSurface.withValues(alpha: .07)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 54),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        color: colors.onSurface,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                  if (detail != null) ...[
                    const SizedBox(width: 12),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 100),
                      child: Text(
                        detail!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: selected
                        ? Icon(
                            Icons.check_rounded,
                            size: 18,
                            color: colors.primary,
                          )
                        : null,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
