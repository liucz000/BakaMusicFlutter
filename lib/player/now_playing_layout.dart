import 'package:baka_music/l10n/app_locale.dart';

import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Responsive composition only; playback and lyric timing stay in PlayerPage.
class NowPlayingLayout extends StatefulWidget {
  const NowPlayingLayout({
    super.key,
    required this.coverBuilder,
    required this.songInfo,
    required this.transport,
    required this.actions,
    required this.lyrics,
    required this.showLyrics,
    this.headerBuilder,
    this.compactSongInfo,
    this.compactTransport,
    this.controlsVisible = true,
    this.onPageChanged,
  });
  final Widget Function(double size) coverBuilder;
  final Widget Function(bool split, bool compact)? headerBuilder;
  final Widget songInfo;
  final Widget transport;
  final Widget? compactSongInfo;
  final Widget? compactTransport;
  final Widget actions;
  final Widget lyrics;
  final bool showLyrics;
  final bool controlsVisible;
  final ValueChanged<bool>? onPageChanged;

  // 240 dp controls + 16 dp gap + 272 dp lyrics + 32 dp gutters.
  static const splitMinWidth = 560.0;

  @override
  State<NowPlayingLayout> createState() => _NowPlayingLayoutState();
}

class _NowPlayingLayoutState extends State<NowPlayingLayout> {
  final _lyricsKey = GlobalKey(debugLabel: 'retained-player-lyrics');
  final _pagerKey = GlobalKey(debugLabel: 'retained-cover-lyric-pager');
  final _coverKey = GlobalKey(debugLabel: 'retained-player-cover');

  Rect? _restingCover;
  bool _restingRow = false;

  Widget _controls(Widget child) =>
      CollapsingPlayerControls(visible: widget.controlsVisible, child: child);

  Widget _actions() => LayoutBuilder(
    builder: (context, bounds) => SingleChildScrollView(
      primary: false,
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: math.max(240, bounds.maxWidth),
        child: widget.actions,
      ),
    ),
  );

  /// Metadata yields space first; transport and tools stay bottom-aligned.
  Widget _splitAlbum(bool compact) => Column(
    children: [
      if (widget.headerBuilder != null)
        _controls(widget.headerBuilder!(true, compact)),
      Expanded(
        child: LayoutBuilder(
          builder: (context, bounds) => TweenAnimationBuilder<double>(
            tween: Tween(end: widget.controlsVisible ? 0 : 1),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 380),
            curve: Curves.easeInOutCubic,
            builder: (context, immersion, _) {
              final row = bounds.maxHeight < 180;
              final normalSize = row
                  ? 48.0
                  : math
                        .min(
                          bounds.maxWidth,
                          math.max(
                            48.0,
                            bounds.maxHeight - (compact ? 100 : 128),
                          ),
                        )
                        .clamp(48.0, 440.0);
              final fullSize = math.max(
                0.0,
                math.min(bounds.maxWidth, bounds.maxHeight),
              );
              final candidate = Rect.fromLTWH(
                row ? 0 : (bounds.maxWidth - normalSize) / 2,
                row ? math.max(0, (bounds.maxHeight - 72) / 2) : 0,
                normalSize,
                normalSize,
              );
              // Freeze the source geometry while controls release height:
              // crossing the compact breakpoint must not snap the artwork.
              if (immersion == 0 || _restingCover == null) {
                _restingCover = candidate;
                _restingRow = row;
              }
              final normal = _restingCover!;
              final full = Rect.fromLTWH(
                (bounds.maxWidth - fullSize) / 2,
                (bounds.maxHeight - fullSize) / 2,
                fullSize,
                fullSize,
              );
              final cover = Rect.lerp(normal, full, immersion)!;
              return Stack(
                children: [
                  Positioned.fromRect(
                    rect: cover,
                    child: KeyedSubtree(
                      key: _coverKey,
                      child: widget.coverBuilder(cover.width),
                    ),
                  ),
                  Positioned(
                    left: _restingRow ? 56 : 0,
                    right: 0,
                    top: _restingRow ? normal.top : normal.bottom + 12,
                    bottom: 0,
                    child: IgnorePointer(
                      ignoring: !widget.controlsVisible,
                      child: ExcludeSemantics(
                        excluding: !widget.controlsVisible,
                        child: Opacity(
                          opacity: 1 - immersion,
                          child: SingleChildScrollView(
                            primary: false,
                            child: compact
                                ? widget.compactSongInfo ?? widget.songInfo
                                : widget.songInfo,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
      Flexible(
        flex: 0,
        child: SingleChildScrollView(
          primary: false,
          child: _controls(
            compact
                ? widget.compactTransport ?? widget.transport
                : widget.transport,
          ),
        ),
      ),
      _controls(_actions()),
    ],
  );

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return LayoutBuilder(
      builder: (context, bounds) {
        final wide = bounds.maxWidth >= NowPlayingLayout.splitMinWidth;
        final needsScroll =
            bounds.maxHeight < 460 ||
            MediaQuery.textScalerOf(context).scale(1) > 1.4;
        final controls = _controls(
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 12),
              widget.songInfo,
              widget.transport,
              _actions(),
              const SizedBox(height: 12),
            ],
          ),
        );
        final lyrics = KeyedSubtree(key: _lyricsKey, child: widget.lyrics);
        if (wide) {
          final available = math.max(0.0, bounds.maxWidth - 48);
          final controlWidth = (available * .40).clamp(240.0, 440.0);
          final lyricWidth = available - controlWidth;
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: _splitAlbum(needsScroll),
                    ),
                  ),
                ),
                SizedBox(width: widget.showLyrics ? 16 : 0),
                // Hidden lyrics keep their viewport, but lose hit testing and
                // accessibility. Bounded width also makes Offstage measurable.
                Visibility(
                  visible: widget.showLyrics,
                  maintainState: true,
                  child: SizedBox(width: lyricWidth, child: lyrics),
                ),
              ],
            ),
          );
        }
        final pager = _CoverLyricPager(
          key: _pagerKey,
          showLyrics: widget.showLyrics,
          onPageChanged: widget.onPageChanged,
          cover: LayoutBuilder(
            builder: (_, area) => Center(
              child: widget.coverBuilder(
                math.min(area.maxWidth, area.maxHeight - 24).clamp(48.0, 440.0),
              ),
            ),
          ),
          lyrics: lyrics,
        );
        return Column(
          children: [
            if (widget.headerBuilder != null)
              widget.headerBuilder!(false, needsScroll),
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: bounds.maxWidth < 360 ? 16 : 28,
                ),
                child: needsScroll
                    ? Column(
                        children: [
                          Expanded(
                            child: SingleChildScrollView(
                              primary: false,
                              child: Column(
                                children: [
                                  SizedBox(
                                    height: math.max(
                                      160,
                                      bounds.maxHeight *
                                          (widget.controlsVisible ? .65 : 1),
                                    ),
                                    child: pager,
                                  ),
                                  _controls(
                                    widget.compactSongInfo ?? widget.songInfo,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxHeight: bounds.maxHeight,
                            ),
                            child: SingleChildScrollView(
                              primary: false,
                              child: _controls(
                                widget.compactTransport ?? widget.transport,
                              ),
                            ),
                          ),
                          _controls(_actions()),
                        ],
                      )
                    : Column(
                        children: [
                          Expanded(child: pager),
                          controls,
                        ],
                      ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Hidden controls release their layout space and are absent from hit testing
/// and accessibility. Keeping the child mounted preserves slider/state streams.
class CollapsingPlayerControls extends StatelessWidget {
  const CollapsingPlayerControls({
    super.key,
    required this.visible,
    required this.child,
  });
  final bool visible;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: visible ? 1 : 0),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 380),
      curve: Curves.easeInOutCubic,
      child: IgnorePointer(
        ignoring: !visible,
        child: ExcludeSemantics(excluding: !visible, child: child),
      ),
      builder: (context, value, child) => ClipRect(
        child: Align(
          alignment: Alignment.bottomCenter,
          heightFactor: value,
          child: Opacity(opacity: value, child: child),
        ),
      ),
    );
  }
}

/// Explicit cover/lyrics switch used by the player toolbar. Keeping the
/// route callback outside PageView makes the button work on either page and
/// while a swipe animation is still settling.
class LyricsToggleButton extends StatelessWidget {
  const LyricsToggleButton({
    super.key,
    required this.value,
    required this.onPressed,
    this.opensSettings = false,
  });
  final bool opensSettings;
  final bool value;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return Semantics(
      button: true,
      toggled: value,
      label: opensSettings
          ? tr("歌词显示设置")
          : value
          ? tr("显示封面")
          : tr("显示歌词"),
      child: IconButton(
        key: const ValueKey('lyrics-toggle'),
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        tooltip: opensSettings
            ? tr("歌词显示设置")
            : value
            ? tr("显示封面")
            : tr("显示歌词"),
        onPressed: onPressed,
        icon: Icon(
          Icons.lyrics_outlined,
          color: value ? Colors.white : Colors.white38,
        ),
      ),
    );
  }
}

/// Both pages retain their scroll positions and lyric layout caches.
class _CoverLyricPager extends StatefulWidget {
  const _CoverLyricPager({
    super.key,
    required this.showLyrics,
    required this.cover,
    required this.lyrics,
    this.onPageChanged,
  });
  final bool showLyrics;
  final Widget cover;
  final Widget lyrics;
  final ValueChanged<bool>? onPageChanged;
  @override
  State<_CoverLyricPager> createState() => _CoverLyricPagerState();
}

class _CoverLyricPagerState extends State<_CoverLyricPager> {
  late int _reportedPage;
  late final PageController controller;
  int _pageRevision = 0;
  bool _movingToPage = false;

  @override
  void initState() {
    super.initState();
    // Eager initialization matters: a lazy field first read in didUpdateWidget
    // would read the *new* target and discard the first explicit toggle.
    _reportedPage = widget.showLyrics ? 1 : 0;
    controller = PageController(initialPage: _reportedPage);
  }

  @override
  void didUpdateWidget(covariant _CoverLyricPager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.showLyrics == widget.showLyrics) return;
    final target = widget.showLyrics ? 1 : 0;
    final revision = ++_pageRevision;
    if (_reportedPage == target && !_movingToPage) return;
    _movingToPage = true;
    // A reduced-motion jump also emits a page notification; wait until build
    // has finished before notifying any ancestor or changing scroll geometry.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || revision != _pageRevision || !controller.hasClients) {
        return;
      }
      if (MediaQuery.disableAnimationsOf(context)) {
        controller.jumpToPage(target);
        _movingToPage = false;
      } else {
        controller
            .animateToPage(
              target,
              duration: const Duration(milliseconds: 320),
              curve: Curves.easeOutCubic,
            )
            .whenComplete(() {
              if (mounted && revision == _pageRevision) _movingToPage = false;
            });
      }
    });
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return PageView(
      controller: controller,
      // Prebuild the adjacent page too, so a rotation into a hidden cover page
      // can reparent the existing lyric subtree in the same frame.
      allowImplicitScrolling: true,
      onPageChanged: (page) {
        _reportedPage = page;
        if (!_movingToPage && widget.showLyrics != (page == 1)) {
          widget.onPageChanged?.call(page == 1);
        }
      },
      children: [
        _RetainedPage(child: widget.cover),
        _RetainedPage(child: widget.lyrics),
      ],
    );
  }
}

class _RetainedPage extends StatefulWidget {
  const _RetainedPage({required this.child});
  final Widget child;
  @override
  State<_RetainedPage> createState() => _RetainedPageState();
}

class _RetainedPageState extends State<_RetainedPage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);

    super.build(context);
    return widget.child;
  }
}
