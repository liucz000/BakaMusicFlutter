import 'package:baka_music/l10n/app_locale.dart';

import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Responsive composition only; playback and lyric timing stay in PlayerPage.
class NowPlayingLayout extends StatelessWidget {
  const NowPlayingLayout({
    super.key,
    required this.coverBuilder,
    required this.songInfo,
    required this.transport,
    required this.actions,
    required this.lyrics,
    required this.showLyrics,
    this.controlsVisible = true,
    this.onPageChanged,
  });
  final Widget Function(double size) coverBuilder;
  final Widget songInfo;
  final Widget transport;
  final Widget actions;
  final Widget lyrics;
  final bool showLyrics;
  final bool controlsVisible;
  final ValueChanged<bool>? onPageChanged;

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return LayoutBuilder(
      builder: (context, bounds) {
        final wide = bounds.maxWidth >= 760;
        final needsScroll =
            bounds.maxHeight < 460 ||
            MediaQuery.textScalerOf(context).scale(1) > 1.4;
        final controls = CollapsingPlayerControls(
          visible: controlsVisible,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 12),
              songInfo,
              transport,
              actions,
              const SizedBox(height: 12),
            ],
          ),
        );
        Widget album(double width, double height) => SingleChildScrollView(
          primary: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: math.max(0, height)),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const SizedBox(height: 12),
                coverBuilder(
                  math
                      .min(
                        width,
                        math.max(120.0, height - (controlsVisible ? 300 : 40)),
                      )
                      .clamp(80.0, 440.0),
                ),
                controls,
              ],
            ),
          ),
        );
        if (wide) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(40, 8, 40, 24),
            child: Row(
              children: [
                Expanded(
                  child: LayoutBuilder(
                    builder: (_, area) => album(area.maxWidth, area.maxHeight),
                  ),
                ),
                if (showLyrics) ...[
                  const SizedBox(width: 48),
                  Expanded(child: lyrics),
                ],
              ],
            ),
          );
        }
        final pager = _CoverLyricPager(
          showLyrics: showLyrics,
          onPageChanged: onPageChanged,
          cover: LayoutBuilder(
            builder: (_, area) => Center(
              child: coverBuilder(
                math.min(area.maxWidth, area.maxHeight - 24).clamp(48.0, 440.0),
              ),
            ),
          ),
          lyrics: lyrics,
        );
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: needsScroll && controlsVisible
              ? ListView(
                  primary: false,
                  children: [
                    SizedBox(
                      height: math.max(200, bounds.maxHeight * .65),
                      child: pager,
                    ),
                    controls,
                  ],
                )
              : Column(
                  children: [
                    Expanded(child: pager),
                    controls,
                  ],
                ),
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

/// Explicit cover/lyrics switch used by the transport action row. Keeping the
/// route callback outside PageView makes the button work on either page and
/// while a swipe animation is still settling.
class LyricsToggleButton extends StatelessWidget {
  const LyricsToggleButton({
    super.key,
    required this.value,
    required this.onPressed,
  });
  final bool value;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return Semantics(
      button: true,
      toggled: value,
      label: value ? tr("显示封面") : tr("显示歌词"),
      child: IconButton(
        key: const ValueKey('lyrics-toggle'),
        tooltip: value ? tr("显示封面") : tr("显示歌词"),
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
  late int _reportedPage = widget.showLyrics ? 1 : 0;
  late final PageController controller = PageController(
    initialPage: widget.showLyrics ? 1 : 0,
  );
  @override
  void didUpdateWidget(covariant _CoverLyricPager oldWidget) {
    super.didUpdateWidget(oldWidget);
    final target = widget.showLyrics ? 1 : 0;
    if (oldWidget.showLyrics != widget.showLyrics &&
        controller.hasClients &&
        _reportedPage != target) {
      if (MediaQuery.disableAnimationsOf(context)) {
        controller.jumpToPage(target);
      } else {
        controller.animateToPage(
          target,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
        );
      }
    }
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
      onPageChanged: (page) {
        _reportedPage = page;
        widget.onPageChanged?.call(page == 1);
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
