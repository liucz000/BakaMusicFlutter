import 'package:baka_music/l10n/app_locale.dart';

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../ui/adaptive/adaptive_layout.dart';

const _landscapeContentMaxHeight = 600.0;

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
    this.immersiveLyricsHeader,
    this.compactSongInfo,
    this.compactTransport,
    this.landscapeProgress,
    this.landscapeControlsBuilder,
    this.controlsVisible = true,
    this.onPageChanged,
    this.onLyricsVisibilityChanged,
    this.onArtworkVisibilityChanged,
    this.immersiveCover,
    this.coverPreview,
    this.landscapeDetailsBuilder,
    this.landscapeQueue,
    this.queueOpen = false,
    this.onQueueChanged,
  });
  final Widget Function(double size) coverBuilder;
  final Widget Function(bool split, bool compact)? headerBuilder;
  final Widget? immersiveLyricsHeader;
  final Widget songInfo;
  final Widget transport;
  final Widget? compactSongInfo;
  final Widget? compactTransport;
  final Widget? landscapeProgress;
  final Widget Function(bool compact)? landscapeControlsBuilder;
  final Widget actions;
  final Widget? immersiveCover;
  final Widget? coverPreview;
  final Widget Function(VoidCallback showCover)? landscapeDetailsBuilder;
  final Widget? landscapeQueue;
  final bool queueOpen;
  final ValueChanged<bool>? onQueueChanged;
  final Widget lyrics;
  final bool showLyrics;
  final bool controlsVisible;
  final ValueChanged<bool>? onPageChanged;

  /// Presentation visibility, not page selection: any exposed lyric pixels
  /// keep animating, including both directions of a partially completed swipe.
  final ValueChanged<bool>? onLyricsVisibilityChanged;
  final ValueChanged<bool>? onArtworkVisibilityChanged;

  // 240 dp controls + 16 dp gap + 272 dp lyrics + 32 dp gutters.
  static const splitMinWidth = 560.0;

  /// Width is a space budget, not an orientation signal. Use the safe window
  /// before keyboard resizing; a wide portrait tablet still uses the pager.
  static bool usesSplit(MediaQueryData media, {double? availableWidth}) {
    final layout = AdaptiveLayout.from(media);
    return layout.isLandscape &&
        math.min(
              availableWidth ?? layout.safeSize.width,
              layout.safeSize.width,
            ) >=
            splitMinWidth;
  }

  @override
  State<NowPlayingLayout> createState() => _NowPlayingLayoutState();
}

class _NowPlayingLayoutState extends State<NowPlayingLayout> {
  final _lyricsKey = GlobalKey(debugLabel: 'retained-player-lyrics');
  final _pagerKey = GlobalKey(debugLabel: 'retained-cover-lyric-pager');
  final _coverKey = GlobalKey(debugLabel: 'retained-player-cover');
  final _artworkPages = PageController();

  Rect? _restingCover;
  bool _restingRow = false;
  bool _wide = false;

  @override
  void dispose() {
    _artworkPages.dispose();
    super.dispose();
  }

  void _showArtworkPage(int page) {
    if (!_artworkPages.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _artworkPages.jumpToPage(page);
    } else {
      _artworkPages.animateToPage(
        page,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
      );
    }
  }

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

  Widget _immersiveSplit(bool compact) => Column(
    children: [
      Expanded(
        child: Stack(
          fit: StackFit.expand,
          children: [
            KeyedSubtree(key: _coverKey, child: widget.immersiveCover!),
            Column(
              children: [
                if (widget.headerBuilder != null)
                  _controls(widget.headerBuilder!(true, compact)),
                Expanded(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: SingleChildScrollView(
                      primary: false,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: _controls(
                        compact
                            ? widget.compactSongInfo ?? widget.songInfo
                            : widget.songInfo,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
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

  Widget _immersivePortrait(
    BoxConstraints bounds,
    bool compact,
    PageController pages,
  ) {
    final inset = bounds.maxWidth < 360 ? 16.0 : 28.0;
    final metadata = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        compact ? widget.compactSongInfo ?? widget.songInfo : widget.songInfo,
        if (widget.coverPreview != null) ...[
          const SizedBox(height: 12),
          widget.coverPreview!,
        ],
        const SizedBox(height: 8),
      ],
    );
    final transport = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        compact
            ? widget.compactTransport ?? widget.transport
            : widget.transport,
        _actions(),
        const SizedBox(height: 12),
      ],
    );
    return Stack(
      children: [
        Positioned.fill(
          child: AnimatedBuilder(
            animation: pages,
            child: KeyedSubtree(key: _coverKey, child: widget.immersiveCover!),
            builder: (context, child) {
              final page =
                  pages.hasClients && pages.position.hasContentDimensions
                  ? pages.page ?? pages.initialPage.toDouble()
                  : pages.initialPage.toDouble();
              return Opacity(
                opacity: AdaptiveLayout.from(MediaQuery.of(context)).isLandscape
                    ? 1
                    : 1 - page.clamp(0.0, 1.0),
                child: child,
              );
            },
          ),
        ),
        if (compact)
          Positioned.fill(
            top: MediaQuery.paddingOf(context).top + 64,
            left: inset,
            right: inset,
            child: Column(
              children: [
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, area) => SingleChildScrollView(
                      primary: false,
                      reverse: true,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minHeight: area.maxHeight),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [const SizedBox(height: 32), metadata],
                        ),
                      ),
                    ),
                  ),
                ),
                transport,
              ],
            ),
          )
        else
          Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: inset),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [metadata, transport],
              ),
            ),
          ),
        if (widget.headerBuilder != null)
          Positioned(
            top: MediaQuery.paddingOf(context).top,
            left: 0,
            right: 0,
            child: widget.headerBuilder!(false, compact),
          ),
      ],
    );
  }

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

  Widget _landscape(BoxConstraints bounds, bool compact, Widget lyrics) {
    final narrow = bounds.maxWidth < 700;
    final gutter = narrow ? 16.0 : (bounds.maxWidth * .1).clamp(32.0, 96.0);
    final gap = narrow ? 24.0 : (bounds.maxWidth * .08).clamp(32.0, 80.0);
    final playback = LayoutBuilder(
      builder: (context, area) {
        final playbackHeight = math.min(
          area.maxHeight,
          _landscapeContentMaxHeight,
        );
        final spacious =
            playbackHeight >= 320 &&
            MediaQuery.textScalerOf(context).scale(1) <= 1.4;
        return Center(
          child: SizedBox(
            height: playbackHeight,
            child: SingleChildScrollView(
              primary: false,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: playbackHeight),
                child: Padding(
                  padding: EdgeInsets.only(
                    top: playbackHeight * (spacious ? .18 : .06),
                    bottom: playbackHeight * (spacious ? .12 : .04),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      compact
                          ? widget.compactSongInfo ?? widget.songInfo
                          : widget.songInfo,
                      if (widget.landscapeProgress != null)
                        widget.landscapeProgress!,
                      widget.landscapeControlsBuilder?.call(compact) ??
                          (compact
                              ? widget.compactTransport ?? widget.transport
                              : widget.transport),
                      _actions(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: gutter, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: PageView(
              key: const PageStorageKey('landscape-artwork-pages'),
              controller: _artworkPages,
              onPageChanged: (page) =>
                  widget.onArtworkVisibilityChanged?.call(page == 0),
              allowImplicitScrolling: true,
              children: [
                _RetainedPage(
                  child: _LandscapeArtwork(
                    cover: LayoutBuilder(
                      builder: (context, area) => KeyedSubtree(
                        key: _coverKey,
                        child: widget.coverBuilder(area.maxWidth),
                      ),
                    ),
                    preview: widget.coverPreview ?? const SizedBox.shrink(),
                  ),
                ),
                _RetainedPage(
                  child: widget.landscapeDetailsBuilder!(
                    () => _showArtworkPage(0),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(width: gap),
          Expanded(
            child: _CoverLyricPager(
              key: _pagerKey,
              showLyrics: widget.showLyrics,
              onPageChanged: widget.onPageChanged,
              onLyricsVisibilityChanged: widget.onLyricsVisibilityChanged,
              cover: _CoverLyricPager(
                key: const ValueKey('landscape-queue-pages'),
                axis: Axis.vertical,
                showLyrics: widget.queueOpen,
                onPageChanged: widget.onQueueChanged,
                cover: playback,
                lyrics: widget.landscapeQueue!,
              ),
              lyrics: lyrics,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return LayoutBuilder(
      builder: (context, bounds) {
        final wide = NowPlayingLayout.usesSplit(
          MediaQuery.of(context),
          availableWidth: bounds.maxWidth,
        );
        _wide = wide;
        if (wide && widget.onArtworkVisibilityChanged != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !_wide || !_artworkPages.hasClients) return;
            final page = _artworkPages.page ?? 0;
            widget.onArtworkVisibilityChanged?.call(page < .5);
          });
        }
        final needsScroll =
            bounds.maxHeight <
                (widget.immersiveCover != null && !wide ? 680 : 460) ||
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
        if (wide &&
            widget.landscapeDetailsBuilder != null &&
            widget.landscapeQueue != null) {
          return _landscape(
            bounds,
            bounds.maxHeight < 360 ||
                MediaQuery.textScalerOf(context).scale(1) > 1.4,
            lyrics,
          );
        }
        if (wide) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _wide) widget.onLyricsVisibilityChanged?.call(true);
          });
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
                      child: widget.immersiveCover == null
                          ? _splitAlbum(needsScroll)
                          : _immersiveSplit(needsScroll),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                // Split mode always shows lyrics; showLyrics only selects the
                // retained cover/lyrics page in the narrow layout.
                SizedBox(width: lyricWidth, child: lyrics),
              ],
            ),
          );
        }
        final pager = _CoverLyricPager(
          key: _pagerKey,
          showLyrics: widget.showLyrics,
          onPageChanged: widget.onPageChanged,
          onLyricsVisibilityChanged: widget.onLyricsVisibilityChanged,
          coverBuilder: widget.immersiveCover == null
              ? null
              : (pages) => _immersivePortrait(bounds, needsScroll, pages),
          cover: widget.immersiveCover != null
              ? null
              : LayoutBuilder(
                  builder: (_, area) => Center(
                    child: widget.coverBuilder(
                      math
                          .min(area.maxWidth, area.maxHeight - 24)
                          .clamp(48.0, 440.0),
                    ),
                  ),
                ),
          lyrics: widget.immersiveCover == null
              ? lyrics
              : Column(
                  children: [
                    if (widget.immersiveLyricsHeader != null) ...[
                      SizedBox(height: MediaQuery.paddingOf(context).top + 32),
                      widget.immersiveLyricsHeader!,
                    ] else
                      SizedBox(height: MediaQuery.paddingOf(context).top + 60),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 28),
                        child: lyrics,
                      ),
                    ),
                  ],
                ),
        );
        if (widget.immersiveCover != null) {
          return pager;
        }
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

/// Both pages retain their scroll positions and lyric layout caches.
class _CoverLyricPager extends StatefulWidget {
  const _CoverLyricPager({
    super.key,
    required this.showLyrics,
    this.cover,
    this.coverBuilder,
    required this.lyrics,
    this.onPageChanged,
    this.onLyricsVisibilityChanged,
    this.axis = Axis.horizontal,
  }) : assert(cover != null || coverBuilder != null);
  final Axis axis;
  final bool showLyrics;
  final Widget? cover;
  final Widget Function(PageController pages)? coverBuilder;
  final Widget lyrics;
  final ValueChanged<bool>? onPageChanged;
  final ValueChanged<bool>? onLyricsVisibilityChanged;
  @override
  State<_CoverLyricPager> createState() => _CoverLyricPagerState();
}

class _CoverLyricPagerState extends State<_CoverLyricPager> {
  late int _reportedPage;
  late final PageController controller;
  int _pageRevision = 0;
  bool _movingToPage = false;
  late bool _lyricsVisible;
  bool _visibilityReportPending = false;

  @override
  void initState() {
    super.initState();
    // Eager initialization matters: a lazy field first read in didUpdateWidget
    // would read the *new* target and discard the first explicit toggle.
    _reportedPage = widget.showLyrics ? 1 : 0;
    _lyricsVisible = widget.showLyrics;
    controller = PageController(initialPage: _reportedPage)
      ..addListener(_onScroll);
  }

  void _reportAfterLayout() {
    if (_visibilityReportPending) return;
    _visibilityReportPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityReportPending = false;
      if (!mounted) return;
      _onScroll();
      widget.onLyricsVisibilityChanged?.call(_lyricsVisible);
    });
  }

  void _onScroll() {
    if (!controller.hasClients || !controller.position.hasContentDimensions) {
      return;
    }
    final visible = (controller.page ?? _reportedPage.toDouble()) > 0;
    if (visible == _lyricsVisible) return;
    // Scroll correction may occur during layout. Ordinary drag/animation ticks
    // report synchronously, before the incoming page's first painted frame.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      _reportAfterLayout();
      return;
    }
    widget.onLyricsVisibilityChanged?.call(visible);
    setState(() => _lyricsVisible = visible);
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
    controller.removeListener(_onScroll);
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    _reportAfterLayout();
    return PageView(
      scrollDirection: widget.axis,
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
        _RetainedPage(
          child: widget.coverBuilder?.call(controller) ?? widget.cover!,
        ),
        _RetainedPage(
          child: TickerMode(enabled: _lyricsVisible, child: widget.lyrics),
        ),
      ],
    );
  }
}

class _LandscapeArtwork extends MultiChildRenderObjectWidget {
  _LandscapeArtwork({required Widget cover, required Widget preview})
    : super(children: [cover, preview]);

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderLandscapeArtwork();
}

class _LandscapeArtworkParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderLandscapeArtwork extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _LandscapeArtworkParentData>,
        RenderBoxContainerDefaultsMixin<
          RenderBox,
          _LandscapeArtworkParentData
        > {
  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _LandscapeArtworkParentData) {
      child.parentData = _LandscapeArtworkParentData();
    }
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    final cover = firstChild!;
    final preview = lastChild!;
    preview.layout(
      BoxConstraints.tightFor(width: size.width),
      parentUsesSize: true,
    );
    final previewHeight = preview.size.height;
    final gap = previewHeight > 0 ? 4.0 : 0.0;
    final coverSize = math.max(
      0.0,
      math.min(
        size.width,
        math.min(size.height, _landscapeContentMaxHeight) - previewHeight - gap,
      ),
    );
    cover.layout(BoxConstraints.tight(Size.square(coverSize)));
    preview.layout(
      BoxConstraints.tightFor(width: coverSize),
      parentUsesSize: true,
    );
    final left = (size.width - coverSize) / 2;
    final groupHeight = coverSize + gap + preview.size.height;
    final coverTop = math.max(0.0, (size.height - groupHeight) / 2);
    final previewTop = coverTop + coverSize + gap;
    (cover.parentData! as _LandscapeArtworkParentData).offset = Offset(
      left,
      coverTop,
    );
    (preview.parentData! as _LandscapeArtworkParentData).offset = Offset(
      left,
      previewTop,
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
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
