import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../data/lyric/lyric_line.dart';
import '../../data/model/models.dart';
import '../../l10n/app_locale.dart';
import '../../lyric/native_lyric_timeline.dart';
import '../../player/lyric_display_settings.dart';

/// A bounded reading window. Parsing, vocal grouping and time selection remain
/// in Rust; this widget only arranges the selected lines and their transitions.
/// It reads independently of PlayerPage and never starts playback or networking.
class LocalHomeLyricStage extends StatefulWidget {
  const LocalHomeLyricStage({
    super.key,
    required this.track,
    required this.load,
    required this.positionStream,
    required this.position,
    required this.offsetMs,
    required this.sourceRevision,
    required this.artwork,
    required this.onOpen,
    required this.playbackControl,
  });

  final Track track;
  final Future<List<LyricLine>> Function(Track) load;
  final Stream<Duration> positionStream;
  final Duration position;
  final ValueListenable<int> offsetMs, sourceRevision;
  final Widget artwork, playbackControl;
  final VoidCallback onOpen;

  @override
  State<LocalHomeLyricStage> createState() => _LocalHomeLyricStageState();
}

class _LocalHomeLyricStageState extends State<LocalHomeLyricStage>
    with WidgetsBindingObserver {
  final _timeline = NativeLyricFollowTimeline();
  StreamSubscription<Duration>? _positions;
  List<LyricLine> _lines = const [];
  LyricDisplayOptions _display = const LyricDisplayOptions();
  int _generation = 0, _group = -1;
  bool _visible = false, _foreground = true;
  Duration _position = Duration.zero;

  Object _identity(Track track) =>
      (track.platform, track.id, track.raw['assetId']);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    widget.sourceRevision.addListener(_reload);
    widget.offsetMs.addListener(_offsetChanged);
    _position = widget.position;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible =
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
    if (visible == _visible) return;
    _visible = visible;
    _activate();
  }

  @override
  void didUpdateWidget(LocalHomeLyricStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sourceRevision != widget.sourceRevision) {
      oldWidget.sourceRevision.removeListener(_reload);
      widget.sourceRevision.addListener(_reload);
    }
    if (oldWidget.offsetMs != widget.offsetMs) {
      oldWidget.offsetMs.removeListener(_offsetChanged);
      widget.offsetMs.addListener(_offsetChanged);
    }
    if (_identity(oldWidget.track) != _identity(widget.track) ||
        oldWidget.sourceRevision != widget.sourceRevision) {
      _reload();
    }
    if (oldWidget.positionStream != widget.positionStream) _activate();
    // Refresh after a retained tab was hidden without running a second clock.
    _position = widget.position;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _activate();
  }

  void _activate() {
    _positions?.cancel();
    _positions = null;
    if (!_visible || !_foreground) {
      ++_generation;
      return;
    }
    _position = widget.position;
    _positions = widget.positionStream.listen((value) {
      _position = value;
      _select();
    });
    _reload();
  }

  void _offsetChanged() => _select(seeking: true);

  void _select({bool seeking = false}) {
    if (!_visible || !_foreground || _lines.isEmpty || _timeline.groups.isEmpty) {
      return;
    }
    final position = Duration(
      microseconds: NativeLyricMath.offsetPosition(
        _position.inMicroseconds,
        widget.offsetMs.value,
        false,
      ),
    );
    final frame = _timeline.at(position, seeking: seeking);
    final group = frame.groupAnchor.clamp(0, _timeline.groups.length - 1);
    if (group != _group && mounted) setState(() => _group = group);
  }

  Future<void> _reload() async {
    final generation = ++_generation;
    _timeline.setLines(const []);
    setState(() {
      _lines = const [];
      _group = -1;
    });
    if (!_visible || !_foreground || !widget.track.isLocal) return;
    try {
      final lines = await widget.load(widget.track);
      final display = await LyricDisplayOptions.restore();
      if (!mounted || generation != _generation) return;
      _timeline.setLines(lines);
      setState(() {
        _lines = lines;
        _display = display;
      });
      _select(seeking: true);
    } catch (_) {
      // Local sidecars may be absent or unavailable. The cover is the complete
      // fallback, never a fabricated lyric or a reason to fetch online lyrics.
    }
  }

  @override
  void dispose() {
    ++_generation;
    WidgetsBinding.instance.removeObserver(this);
    widget.sourceRevision.removeListener(_reload);
    widget.offsetMs.removeListener(_offsetChanged);
    _positions?.cancel();
    _timeline.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final theme = MiuixTheme.of(context);
    final reduced =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context);
    final hasLyrics = _lines.isNotEmpty && _timeline.groups.isNotEmpty;
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.track.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textStyles.title3.copyWith(fontWeight: FontWeight.w700),
        ),
        if (widget.track.artists.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            widget.track.artists.join(' / '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textStyles.body2.copyWith(
              color: theme.colors.onSurfaceVariantSummary,
            ),
          ),
        ],
      ],
    );
    return Padding(
      key: const ValueKey('local-home-listening-stage'),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('继续听'),
                  style: theme.textStyles.subtitle.copyWith(
                    color: theme.colors.onSurfaceVariantSummary,
                  ),
                ),
              ),
              widget.playbackControl,
            ],
          ),
          const SizedBox(height: 12),
          InkWell(
            key: const ValueKey('local-home-open-player'),
            borderRadius: BorderRadius.circular(20),
            onTap: widget.onOpen,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: LayoutBuilder(
                builder: (context, bounds) {
                  final stacked =
                      bounds.maxWidth < 300 &&
                      MediaQuery.textScalerOf(context).scale(1) > 1.4;
                  final cover = SizedBox.square(
                    dimension: hasLyrics ? 56 : (stacked ? 120 : 132),
                    child: widget.artwork,
                  );
                  return stacked
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [cover, const SizedBox(height: 16), title],
                        )
                      : Row(
                          children: [
                            cover,
                            const SizedBox(width: 18),
                            Expanded(child: title),
                            const SizedBox(width: 8),
                            Icon(
                              Icons.north_east_rounded,
                              size: 20,
                              color: theme.colors.onSurfaceVariantSummary,
                            ),
                          ],
                        );
                },
              ),
            ),
          ),
          if (hasLyrics) ...[
            const SizedBox(height: 24),
            Semantics(
              button: true,
              label: tr('歌词'),
              child: InkWell(
                onTap: widget.onOpen,
                borderRadius: BorderRadius.circular(16),
                child: AnimatedSwitcher(
                  duration: reduced
                      ? Duration.zero
                      : const Duration(milliseconds: 420),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeOutCubic,
                  layoutBuilder: (current, previous) => Stack(
                    alignment: AlignmentDirectional.centerStart,
                    children: [
                      for (final child in previous)
                        ExcludeSemantics(child: child),
                      ?current,
                    ],
                  ),
                  child: Column(
                    key: ValueKey(_group),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var offset = -1; offset <= 1; offset++)
                        if (_group + offset >= 0 &&
                            _group + offset < _timeline.groups.length)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            child: Text(
                              _lines[_timeline.groups[_group + offset].main]
                                  .text,
                              key: ValueKey('home-lyric-$offset'),
                              maxLines: 2,
                              textAlign: _display.alignment,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textStyles.title2.copyWith(
                                fontSize: 28 * _display.scale,
                                height: 1.45,
                                fontWeight: FontWeight.w700,
                                color: offset == 0
                                    ? theme.colors.onSurface
                                    : theme.colors.onSurfaceVariantSummary,
                              ),
                            ),
                          ),
                      if (_group >= 0 &&
                          _display.translation &&
                          _lines[_timeline.groups[_group].main]
                                  .translation
                                  ?.isNotEmpty ==
                              true)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(
                            _lines[_timeline.groups[_group].main].translation!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textStyles.body2.copyWith(
                              color: theme.colors.onSurfaceVariantSummary,
                            ),
                          ),
                        ),
                      if (_group >= 0 &&
                          _display.romaji &&
                          _lines[_timeline.groups[_group].main]
                                  .romanization
                                  ?.isNotEmpty ==
                              true)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            _lines[_timeline.groups[_group].main].romanization!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: _display.alignment,
                            style: theme.textStyles.body2.copyWith(
                              color: theme.colors.onSurfaceVariantSummary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
        ],
      ),
    );
  }
}
