import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';

import '../data/lyric/lyric_line.dart';
import '../l10n/app_locale.dart';
import '../ui/system_bars.dart';
import '../widgets/glass_dock.dart';
import 'immersive_controls_controller.dart';
import 'player_controls_accessibility.dart';
import 'realtime_pv_model.dart';
import 'realtime_pv_orientation.dart';
import 'realtime_pv_painter.dart';
import 'player_screen_awake.dart';

/// A presentation of the existing player/lyric clock, never a second player.
class RealtimePvSurface extends StatefulWidget {
  const RealtimePvSurface({
    super.key,
    required this.lines,
    required this.position,
    this.audioPosition,
    required this.seed,
    required this.title,
    required this.duration,
    required this.playing,
    required this.progressBuilder,
    required this.onTogglePlay,
    required this.onPrevious,
    required this.onNext,
    required this.onSettings,
    required this.onQueue,
    required this.onExit,
    required this.onRetryLyrics,
    this.loading = false,
    this.lyricError = false,
    this.translation = true,
    this.romanization = true,
  });

  final List<LyricLine> lines;
  final ValueListenable<Duration> position;
  final ValueListenable<Duration>? audioPosition;
  final String seed, title;
  final Duration duration;
  final bool playing, loading, lyricError, translation, romanization;
  final Widget Function(Color foreground) progressBuilder;
  final VoidCallback? onTogglePlay, onPrevious, onNext;
  final AsyncCallback onSettings, onQueue;
  final VoidCallback onExit, onRetryLyrics;

  @override
  State<RealtimePvSurface> createState() => _RealtimePvSurfaceState();
}

class _RealtimePvSurfaceState extends State<RealtimePvSurface> {
  final _controls = ImmersiveControlsController();
  final _accessibility = PlayerControlsAccessibility();
  bool _popupOpen = false;
  RealtimePvModel? _model;
  RealtimePvPainter? _painter;
  bool _failed = false;
  int _variation = 0;
  bool _lightScene = false;
  Color get _foreground =>
      _lightScene ? const Color(0xff17191d) : const Color(0xfff5eeea);

  @override
  void initState() {
    super.initState();
    _controls.addListener(_changed);
    _accessibility.addListener(_syncControlsAccessibility);
    _controls.setPlaying(widget.playing);
    RealtimePvAudio.acquire();
    _replaceModel();
    widget.position.addListener(_onPosition);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncControlsAccessibility();
  }

  void _syncControlsAccessibility() {
    if (!mounted) return;
    _controls.setEnabled(
      !_popupOpen &&
          !_accessibility.keepsControlsVisible(
            MediaQuery.accessibleNavigationOf(context),
          ),
    );
  }

  @override
  void didUpdateWidget(RealtimePvSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controls.setPlaying(widget.playing);
    if (oldWidget.position != widget.position) {
      oldWidget.position.removeListener(_onPosition);
      widget.position.addListener(_onPosition);
    }
    if (oldWidget.lines != widget.lines ||
        oldWidget.seed != widget.seed ||
        oldWidget.duration != widget.duration) {
      if (oldWidget.seed != widget.seed) _variation = 0;
      _replaceModel();
      _controls.activity();
    }
  }

  void _replaceModel() {
    _painter?.dispose();
    _painter = null;
    _model?.dispose();
    _model = null;
    _failed = false;
    try {
      _model = RealtimePvModel(
        lines: widget.lines,
        seed: '${widget.seed}:$_variation',
        duration: widget.duration,
      );
      _lightScene = _readLightScene();
    } catch (error) {
      _failed = true;
      _lightScene = false;
      debugPrint('PV plan unavailable: $error');
    }
  }

  bool _readLightScene() {
    final model = _model;
    if (model == null) return false;
    final index = model.primaryAt(widget.position.value);
    if (index < 0) return false;
    final palette = model.cuts[index].palette;
    return palette == 1 || palette == 2;
  }

  void _onPosition() {
    final light = _readLightScene();
    if (mounted && light != _lightScene) setState(() => _lightScene = light);
  }

  Future<void> _settings() async {
    _popupOpen = true;
    _controls.setEnabled(false);
    try {
      await widget.onSettings();
    } finally {
      if (mounted) {
        _popupOpen = false;
        _syncControlsAccessibility();
      }
    }
  }

  Future<void> _queue() async {
    _popupOpen = true;
    _controls.setEnabled(false);
    try {
      await widget.onQueue();
    } finally {
      if (mounted) {
        _popupOpen = false;
        _syncControlsAccessibility();
      }
    }
  }

  @override
  void dispose() {
    RealtimePvAudio.release();
    widget.position.removeListener(_onPosition);
    _controls.removeListener(_changed);
    _controls.dispose();
    _accessibility.removeListener(_syncControlsAccessibility);
    _accessibility.dispose();
    _painter?.dispose();
    _model?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final model = _model;
    final direction = Directionality.of(context);
    final reduced = MediaQuery.disableAnimationsOf(context);
    final fontFamily = Theme.of(context).textTheme.bodyLarge?.fontFamily;
    final previous = _painter;
    // Controls, pause and palette-dependent glass ink rebuild this widget.
    // Keep shaping, geometry and picture caches when painter inputs agree.
    if (model != null &&
        !(previous != null &&
            identical(previous.model, model) &&
            identical(previous.position, widget.position) &&
            identical(previous.audioPosition, widget.audioPosition) &&
            previous.title == widget.title &&
            previous.direction == direction &&
            previous.reduced == reduced &&
            previous.translation == widget.translation &&
            previous.romanization == widget.romanization &&
            previous.fontFamily == fontFamily)) {
      previous?.dispose();
      _painter = RealtimePvPainter(
        model: model,
        position: widget.position,
        audioPosition: widget.audioPosition,
        title: widget.title,
        direction: direction,
        reduced: reduced,
        translation: widget.translation,
        romanization: widget.romanization,
        fontFamily: fontFamily,
      );
    } else if (model == null) {
      previous?.dispose();
      _painter = null;
    }
    final visible =
        _controls.visible || widget.loading || widget.lyricError || _failed;
    return RealtimePvOrientation(
      child: PlayerScreenAwake(
        enabled: widget.playing,
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: bakaSystemBarStyle(Brightness.dark),
          child: Scaffold(
            backgroundColor: const Color(0xff060607),
            body: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (_) => _controls.pointerDown(),
              onPointerUp: (_) => _controls.pointerUp(),
              onPointerCancel: (_) => _controls.pointerUp(),
              onPointerSignal: (_) => _controls.activity(),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (_painter != null)
                    RepaintBoundary(
                      child: CustomPaint(
                        key: const ValueKey('realtime-pv-canvas'),
                        painter: _painter,
                      ),
                    ),
                  if (widget.loading ||
                      widget.lyricError ||
                      _failed ||
                      widget.lines.isEmpty ||
                      model?.unsynced == true)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (widget.loading)
                              const CircularProgressIndicator()
                            else if (widget.lyricError || _failed)
                              TextButton(
                                onPressed: () {
                                  setState(_replaceModel);
                                  if (widget.lyricError) widget.onRetryLyrics();
                                },
                                child: Text(
                                  tr(_failed ? '画面暂时无法生成，点击重试' : '歌词加载失败，点击重试'),
                                ),
                              )
                            else
                              Padding(
                                padding: const EdgeInsets.only(top: 100),
                                child: Text(
                                  tr(
                                    model?.unsynced == true
                                        ? '歌词暂无时间信息'
                                        : '暂无歌词',
                                  ),
                                  style: const TextStyle(color: Colors.white70),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  IgnorePointer(
                    ignoring: !visible,
                    child: ExcludeSemantics(
                      excluding: !visible,
                      child: AnimatedOpacity(
                        opacity: visible ? 1 : 0,
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        child: SafeArea(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 8,
                            ),
                            child: BackdropGroup(
                              child: Column(
                                children: [
                                  _toolbar(),
                                  const Spacer(),
                                  _transport(),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _glassBar({required String name, required Widget child}) => Center(
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 960),
      child: MiuixTheme(
        data: MiuixThemeData.light(),
        child: GlassDockSurface(
          key: ValueKey(name),
          surfaceColor: const Color(0x20ffffff),
          highlightBrightness: Brightness.light,
          castShadow: false,
          child: IconTheme(
            data: IconThemeData(color: _foreground),
            child: Theme(
              data: Theme.of(context).copyWith(
                iconTheme: IconThemeData(color: _foreground),
                sliderTheme: SliderTheme.of(context).copyWith(
                  activeTrackColor: _foreground.withValues(alpha: .75),
                  inactiveTrackColor: _foreground.withValues(alpha: .18),
                  thumbColor: _foreground,
                  overlayColor: _foreground.withValues(alpha: .08),
                ),
              ),
              child: child,
            ),
          ),
        ),
      ),
    ),
  );

  Widget _toolbar() => _glassBar(
    name: 'realtime-pv-toolbar-glass',
    child: Row(
      children: [
        IconButton(
          tooltip: tr('收起播放器'),
          onPressed: widget.onExit,
          icon: const Icon(Icons.keyboard_arrow_down_rounded),
        ),
        Expanded(
          child: Text(
            widget.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: _foreground, fontWeight: FontWeight.w600),
          ),
        ),
        if (MediaQuery.sizeOf(context).width >= 500)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              tr('实时 PV'),
              style: TextStyle(
                color: _lightScene
                    ? const Color(0xff805700)
                    : const Color(0xfff5a50c),
                fontSize: 12,
              ),
            ),
          ),
        IconButton(
          tooltip: tr('播放队列'),
          onPressed: _queue,
          icon: const Icon(Icons.queue_music_rounded),
        ),
        IconButton(
          tooltip: tr('换个分镜'),
          onPressed: () => setState(() {
            _variation++;
            _replaceModel();
          }),
          icon: const Icon(Icons.shuffle_rounded),
        ),
        IconButton(
          tooltip: tr('播放页设置'),
          onPressed: _settings,
          icon: const Icon(Icons.tune_rounded),
        ),
      ],
    ),
  );

  Widget _transport() => _glassBar(
    name: 'realtime-pv-transport-glass',
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 500;
          final buttons = Row(
            mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
            children: [
              IconButton(
                tooltip: tr('上一首'),
                onPressed: widget.onPrevious,
                icon: const Icon(Icons.skip_previous_rounded),
              ),
              IconButton(
                tooltip: tr(widget.playing ? '暂停' : '播放'),
                onPressed: widget.onTogglePlay,
                icon: Icon(
                  widget.playing
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                ),
              ),
              IconButton(
                tooltip: tr('下一首'),
                onPressed: widget.onNext,
                icon: const Icon(Icons.skip_next_rounded),
              ),
              if (!compact)
                Expanded(child: widget.progressBuilder(_foreground)),
            ],
          );
          return compact
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [widget.progressBuilder(_foreground), buttons],
                )
              : buttons;
        },
      ),
    ),
  );
}
