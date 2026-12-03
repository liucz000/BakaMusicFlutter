import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/lyric/lyric_line.dart';
import '../l10n/app_locale.dart';
import '../lyric/karaoke_text.dart';
import '../lyric/lyric_interlude_dots.dart';
import '../lyric/native_lyric_timeline.dart';
import 'lyric_display_settings.dart';

/// A stable reading window shared by the portrait and landscape cover pages.
/// Line selection and the motion envelope come from the existing Rust timeline.
class MiniLyricPreview extends StatefulWidget {
  const MiniLyricPreview({
    super.key,
    required this.lines,
    required this.lineIndex,
    required this.position,
    required this.onTap,
    required this.display,
    this.compact = false,
    this.reserveSpace = false,
    this.active = true,
    this.nonDynamic = false,
    this.interlude,
  });

  final List<LyricLine> lines;
  final int lineIndex;
  final ValueNotifier<Duration> position;
  final VoidCallback onTap;
  final LyricDisplayOptions display;
  final bool compact;
  /// Keep artwork geometry stable before optional lyric tracks arrive.
  final bool reserveSpace;
  final bool active;
  final bool nonDynamic;
  final NativeLyricInterlude? interlude;

  @override
  State<MiniLyricPreview> createState() => _MiniLyricPreviewState();
}

class _MiniLyricPreviewState extends State<MiniLyricPreview> {
  bool _hasTranslation = false;
  bool _hasRomanization = false;
  bool _hasRuby = false;

  void _readDocument() {
    _hasTranslation = widget.lines.any(
      (line) => line.translation?.isNotEmpty == true,
    );
    _hasRomanization = widget.lines.any(
      (line) => line.romanization?.isNotEmpty == true,
    );
    _hasRuby = widget.lines.any(
      (line) => line.words?.any((word) => word.ruby.isNotEmpty) == true,
    );
  }

  @override
  void initState() {
    super.initState();
    _readDocument();
  }

  @override
  void didUpdateWidget(covariant MiniLyricPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.lines != widget.lines) _readDocument();
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final interval = widget.interlude;
    final line = widget.lines.isEmpty
        ? null
        : widget.lines[interval?.nextLine ?? widget.lineIndex];
    final fontSize = widget.compact
        ? (widget.display.fontSize * .7).clamp(14.0, 20.0)
        : widget.display.fontSize * .85;
    final secondarySize = math.max(12.0, fontSize * .72);
    final scaler = MediaQuery.textScalerOf(context);
    final maxLines = widget.compact ? 1 : 2;
    final hasRuby = _hasRuby || widget.reserveSpace;
    final mainHeight =
        (scaler.scale(fontSize) *
                ((1.4 + (hasRuby ? .55 : 0)) * maxLines +
                    (hasRuby ? .55 : 0)))
            .ceilToDouble();
    final secondaryHeight = (scaler.scale(secondarySize) * 1.4).ceilToDouble();
    final romanization =
        widget.display.romaji && (_hasRomanization || widget.reserveSpace);
    final translation =
        widget.display.translation && (_hasTranslation || widget.reserveSpace);
    final height =
        mainHeight +
        (romanization ? secondaryHeight + 4 : 0) +
        (translation ? secondaryHeight + 4 : 0);
    if (line == null) {
      // Match the reading window's padding and minimum touch height without
      // exposing an empty, interactive lyric control while loading.
      return SizedBox(
        width: double.infinity,
        height: math.max(48, height + 16),
      );
    }
    final alignment =
        widget.display.alignment ??
        (line.isDuet ? TextAlign.right : TextAlign.left);
    final content = interval != null
        ? Center(
            key: ValueKey(('interlude', interval.nextLine)),
            child: LyricInterludeDots(
              interval: interval,
              position: widget.position,
              geometry: LyricInterludeGeometry(
                fontSize: scaler.scale(fontSize) * .8,
                windowHeight: 0,
                contentWidth: 0,
              ),
              color: Colors.white,
              alignment: alignment,
            ),
          )
        : _PreviewLines(
            key: ObjectKey(line),
            line: line,
            position: widget.position,
            fontSize: fontSize,
            secondarySize: secondarySize,
            secondaryHeight: secondaryHeight,
            maxLines: maxLines,
            alignment: alignment,
            romanization: romanization,
            translation: translation,
            active: widget.active,
            nonDynamic: widget.nonDynamic,
          );
    final reduced =
        MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.valuesOf(context).enabled;
    return Semantics(
      button: true,
      label: tr('歌词'),
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: RepaintBoundary(
              child: SizedBox(
                width: double.infinity,
                height: height,
                child: ClipRect(
                  child: reduced
                      ? content
                      : AnimatedSwitcher(
                          // Replacing a document must never retain a
                          // sentence from the previous song.
                          key: ObjectKey(widget.lines),
                          duration: const Duration(milliseconds: 360),
                          reverseDuration: const Duration(milliseconds: 360),
                          transitionBuilder: (child, animation) =>
                              _PreviewTransition(
                                animation: animation,
                                distance: height,
                                child: child,
                              ),
                          layoutBuilder: (current, previous) => Stack(
                            fit: StackFit.expand,
                            children: [
                              for (final child in previous)
                                ExcludeSemantics(key: child.key, child: child),
                              if (current != null)
                                ExcludeSemantics(
                                  key: current.key,
                                  excluding: false,
                                  child: current,
                                ),
                            ],
                          ),
                          child: content,
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PreviewLines extends StatelessWidget {
  const _PreviewLines({
    super.key,
    required this.line,
    required this.position,
    required this.fontSize,
    required this.secondarySize,
    required this.secondaryHeight,
    required this.maxLines,
    required this.alignment,
    required this.romanization,
    required this.translation,
    required this.active,
    required this.nonDynamic,
  });

  final LyricLine line;
  final ValueNotifier<Duration> position;
  final double fontSize, secondarySize, secondaryHeight;
  final int maxLines;
  final TextAlign alignment;
  final bool romanization, translation, active, nonDynamic;

  @override
  Widget build(BuildContext context) {
    Widget text(LyricLine source, double size, int lines, Color color) {
      final style = TextStyle(
        fontSize: size,
        height: 1.4,
        fontWeight: FontWeight.w600,
        color: color,
      );
      if (source.hasWordByWord && !nonDynamic) {
        return KaraokeText(
          line: source,
          position: position,
          style: style,
          textAlign: alignment,
          maxLines: lines,
          dimColor: color.withValues(alpha: .38),
          brightColor: color,
        );
      }
      return Text(
        source.text,
        style: style,
        textAlign: alignment,
        maxLines: lines,
        overflow: TextOverflow.ellipsis,
      );
    }

    Widget slot(double height, Widget child) => SizedBox(
      height: height,
      child: Align(
        alignment: switch (alignment) {
          TextAlign.center => Alignment.center,
          TextAlign.right => Alignment.centerRight,
          _ => Alignment.centerLeft,
        },
        child: SizedBox(width: double.infinity, child: child),
      ),
    );

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (romanization) ...[
          slot(
            secondaryHeight,
            line.romanization?.isNotEmpty == true
                ? text(
                    LyricLine(
                      startTime: line.startTime,
                      text: line.romanization!,
                      words: line.romanizationWords,
                      lineDuration: line.lineDuration,
                    ),
                    secondarySize,
                    1,
                    Colors.white60,
                  )
                : const SizedBox.shrink(),
          ),
          const SizedBox(height: 4),
        ],
        SizedBox(
          width: double.infinity,
          child: text(
            line,
            fontSize,
            maxLines,
            active ? Colors.white : Colors.white70,
          ),
        ),
        if (translation) ...[
          const SizedBox(height: 4),
          slot(
            secondaryHeight,
            Text(
              line.translation ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: alignment,
              style: TextStyle(
                fontSize: secondarySize,
                height: 1.4,
                color: Colors.white60,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// AnimatedSwitcher owns the short-lived tickers. Capture the incoming pose
/// when interrupted so another line/seek cannot teleport it above the window.
class _PreviewTransition extends StatefulWidget {
  const _PreviewTransition({
    required this.animation,
    required this.distance,
    required this.child,
  });
  final Animation<double> animation;
  final double distance;
  final Widget child;

  @override
  State<_PreviewTransition> createState() => _PreviewTransitionState();
}

class _PreviewTransitionState extends State<_PreviewTransition> {
  double? _exitStart;
  double _exitOffset = 0;
  double _exitAlpha = 1;

  double _remaining(double elapsed, double duration) {
    if (elapsed <= 0) return 1;
    if (elapsed >= duration) return 0;
    return 1 - NativeLyricMath.motion(elapsed * 1000, duration * 1000, 0);
  }

  ({double offset, double alpha}) get _pose {
    final value = widget.animation.value;
    final start = _exitStart;
    if (start != null) {
      final remaining = _remaining(start - value, start);
      return (
        offset: _exitOffset - (1 - remaining),
        alpha: _exitAlpha * remaining,
      );
    }
    final remaining = _remaining(value, 1);
    return (offset: remaining, alpha: 1 - remaining);
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.reverse && _exitStart == null) {
      final pose = _pose;
      _exitOffset = pose.offset;
      _exitAlpha = pose.alpha;
      _exitStart = widget.animation.value;
    }
  }

  @override
  void initState() {
    super.initState();
    widget.animation.addStatusListener(_onStatus);
    _onStatus(widget.animation.status);
  }

  @override
  void didUpdateWidget(covariant _PreviewTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      oldWidget.animation.removeStatusListener(_onStatus);
      _exitStart = null;
      widget.animation.addStatusListener(_onStatus);
      _onStatus(widget.animation.status);
    }
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_onStatus);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.animation,
    child: widget.child,
    builder: (context, child) {
      final pose = _pose;
      return Transform.translate(
        offset: Offset(0, pose.offset * widget.distance),
        transformHitTests: false,
        child: Opacity(opacity: pose.alpha, child: child),
      );
    },
  );
}
