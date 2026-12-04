// Adapted from flutter_miuix at 3c6f64d7f49753ce58d16ea6f9149459962fe916.
// SPDX-License-Identifier: Apache-2.0
// See third_party/miuix_top_app_bar/NOTICE.md and LICENSE.

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../wallpaper/header_backdrop.dart';
import '../wallpaper/theme_wallpaper.dart';

/// Shared workspace header with explicit spacing and scaled text measurement.
class WorkspaceTopAppBar extends StatefulWidget {
  const WorkspaceTopAppBar({
    super.key,
    required this.title,
    this.color,
    this.titleColor,
    this.largeTitle,
    this.largeTitleColor,
    this.subtitle = '',
    this.subtitleColor,
    this.navigationIcon,
    this.actions,
    this.scrollBehavior,
    this.defaultWindowInsetsPadding = true,
    this.titlePadding = MiuixTopAppBarDefaults.titlePadding,
    this.navigationIconPadding = MiuixTopAppBarDefaults.navigationIconPadding,
    this.actionIconPadding = MiuixTopAppBarDefaults.actionIconPadding,
    this.bottomContent,
    this.blurred = false,
    this.blurRadius = 24,
    this.blurTintAlpha = 0.55,
    this.largeTitleBlurRadius = 0,
    this.titleAlpha = 1,
    this.clipBehavior = Clip.hardEdge,
  });

  final String title;

  final Color? color;

  final Color? titleColor;

  final String? largeTitle;

  final Color? largeTitleColor;

  final String subtitle;

  final Color? subtitleColor;

  final Widget? navigationIcon;

  final List<Widget>? actions;

  final MiuixScrollBehavior? scrollBehavior;

  final bool defaultWindowInsetsPadding;

  final double titlePadding;

  final double navigationIconPadding;

  final double actionIconPadding;

  final Widget? bottomContent;

  final bool blurred;

  final double blurRadius;

  final double blurTintAlpha;

  final double largeTitleBlurRadius;

  final double titleAlpha;

  final Clip clipBehavior;

  @override
  State<WorkspaceTopAppBar> createState() => _WorkspaceTopAppBarState();
}

class _WorkspaceTopAppBarState extends State<WorkspaceTopAppBar>
    with SingleTickerProviderStateMixin {
  // Accessories are measured in place; text geometry is synchronous.
  final GlobalKey _navigationIconKey = GlobalKey();
  final GlobalKey _actionsKey = GlobalKey();
  final GlobalKey _bottomContentKey = GlobalKey();

  Size? _navigationIconSize;
  Size? _actionsSize;
  Size? _bottomContentSize;
  bool _measured = false;

  late final AnimationController _smallTitleController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
    reverseDuration: const Duration(milliseconds: 150),
  );
  late final Animation<double> _smallTitleAnim = CurvedAnimation(
    parent: _smallTitleController,
    curve: Curves.easeOutCubic,
  );

  bool? _smallTitleShown;

  @override
  void dispose() {
    _smallTitleController.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _textMeasurements.clear();
    _measured = false;
  }

  @override
  void didUpdateWidget(covariant WorkspaceTopAppBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.title != widget.title ||
        oldWidget.subtitle != widget.subtitle ||
        oldWidget.largeTitle != widget.largeTitle ||
        oldWidget.navigationIcon != widget.navigationIcon ||
        oldWidget.actions != widget.actions ||
        oldWidget.bottomContent != widget.bottomContent) {
      _measured = false;
    }
  }

  final _textMeasurements =
      <(String, TextStyle, TextScaler, TextDirection, Locale?), Size>{};

  bool _measureScheduled = false;

  void _scheduleMeasure() {
    if (_measured || _measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (!mounted) return;
      void measure(GlobalKey k, Size? current, ValueSetter<Size> setter) {
        final ctx = k.currentContext;
        if (ctx == null) return;
        final box = ctx.findRenderObject() as RenderBox?;
        if (box != null && box.hasSize && box.size != current) {
          setter(box.size);
        }
      }

      if (widget.navigationIcon == null) _navigationIconSize = null;
      if (widget.actions?.isEmpty ?? true) _actionsSize = null;
      if (widget.bottomContent == null) _bottomContentSize = null;
      measure(
        _navigationIconKey,
        _navigationIconSize,
        (s) => _navigationIconSize = s,
      );
      measure(_actionsKey, _actionsSize, (s) => _actionsSize = s);
      measure(
        _bottomContentKey,
        _bottomContentSize,
        (s) => _bottomContentSize = s,
      );
      if (mounted) {
        _measured = true;
        setState(() {});
      }
    });
  }

  Widget _titleOpacity({
    required double opacity,
    required Widget child,
    bool large = false,
  }) {
    return Opacity(
      opacity: (opacity * widget.titleAlpha).clamp(0.0, 1.0),
      child: large && widget.largeTitleBlurRadius > 0
          ? ImageFiltered(
              imageFilter: ui.ImageFilter.blur(
                sigmaX: widget.largeTitleBlurRadius * (1 - opacity),
                sigmaY: widget.largeTitleBlurRadius * (1 - opacity),
                tileMode: TileMode.decal,
              ),
              child: child,
            )
          : child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final colors = theme.colors;
    final bgColor = widget.color ?? colors.surface;
    final titleColor = widget.titleColor ?? colors.onSurface;
    final largeTitleColor = widget.largeTitleColor ?? colors.onSurface;
    final subtitleColor =
        widget.subtitleColor ?? colors.onSurfaceVariantSummary;

    final behavior = widget.scrollBehavior;
    final largeTitleText = widget.largeTitle ?? widget.title;
    final hasSubtitle = widget.subtitle.isNotEmpty;
    final collapsedHeight = MiuixTopAppBarDefaults.collapsedHeight;

    // Match the DefaultTextStyle installed by the inner Material, so measurement
    // and painting share its font family, leading and letter spacing.
    final inheritedStyle = Theme.of(context).textTheme.bodyMedium!;
    final largeTitleStyle = inheritedStyle
        .merge(
          theme.textStyles.title1
              .copyWith(color: largeTitleColor, fontWeight: FontWeight.normal)
              .withMiuixWeight(theme.fontWeightAdjustment),
        )
        .copyWith(inherit: false);
    final smallTitleStyle = inheritedStyle
        .merge(
          theme.textStyles.title3
              .copyWith(color: titleColor, fontWeight: FontWeight.w500)
              .withMiuixWeight(theme.fontWeightAdjustment),
        )
        .copyWith(inherit: false);

    // Resolve the same styles before Material can introduce different defaults.
    // Cache by all shaping inputs, including the nonlinear system scaler.
    final textScaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.of(context);
    final locale = Localizations.maybeLocaleOf(context);
    Size measureText(String text, TextStyle style) {
      final key = (text, style, textScaler, textDirection, locale);
      final cached = _textMeasurements[key];
      if (cached != null) return cached;
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textScaler: textScaler,
        textDirection: textDirection,
        locale: locale,
        maxLines: 1,
      )..layout();
      final size = painter.size;
      painter.dispose();
      // Bound memory when titles, themes or accessibility settings change.
      if (_textMeasurements.length >= 6) _textMeasurements.clear();
      _textMeasurements[key] = size;
      return size;
    }

    final subtitleStyle = inheritedStyle
        .merge(
          theme.textStyles.body2
              .copyWith(color: subtitleColor)
              .withMiuixWeight(theme.fontWeightAdjustment),
        )
        .copyWith(inherit: false);
    final largeTitleSize = measureText(largeTitleText, largeTitleStyle);
    final smallTitleSize = measureText(widget.title, smallTitleStyle);
    final subtitleSize = measureText(widget.subtitle, subtitleStyle);
    final largeTitleTextHeight = largeTitleSize.height;
    final smallTitleTextHeight = smallTitleSize.height;
    final smallTitleTextWidth = smallTitleSize.width;
    // Keep normal headers close to their original spacing. Correct scaled
    // measurements prevent overlap; only a small explicit gap is needed.
    const subtitleSpacing = 2.0;
    final titleSubtitleSpacing = hasSubtitle ? subtitleSpacing : 0.0;
    final largeTitleHeight =
        largeTitleTextHeight +
        titleSubtitleSpacing +
        (hasSubtitle ? subtitleSize.height : 0.0);
    final expansion = largeTitleHeight;

    final verticalCenter = collapsedHeight / 2;

    final smallSubtitleHeight = hasSubtitle ? subtitleSize.height : 0.0;
    final expandedBottomPadding = hasSubtitle
        ? MiuixTopAppBarDefaults.subtitleBottomPadding
        : MiuixTopAppBarDefaults.largeTitleBottomPadding;
    final bottomContentHeight = _bottomContentSize?.height ?? 0.0;

    _scheduleMeasure();

    final horizontalPadding = widget.defaultWindowInsetsPadding
        ? MediaQuery.paddingOf(context).horizontal
        : 0.0;

    final navWidth = _navigationIconSize?.width ?? 0.0;
    final navHeight = _navigationIconSize?.height ?? 0.0;
    final actionsWidth = _actionsSize?.width ?? 0.0;
    final actionsHeight = _actionsSize?.height ?? 0.0;

    final contentWidth =
        MediaQuery.sizeOf(context).width - horizontalPadding * 2;

    final smallTitleBottomForLayout = verticalCenter + smallTitleTextHeight / 2;
    final smallTextBottomForLayout =
        smallTitleBottomForLayout + titleSubtitleSpacing + smallSubtitleHeight;

    ({double offset, double contentTop}) currentLayout() {
      final curOffset = behavior?.state.heightOffset ?? 0.0;
      final effectiveOffset = curOffset.isFinite ? curOffset : 0.0;
      final curExpansion = largeTitleHeight.clamp(0.0, double.infinity);
      final curCollapseFraction = curExpansion > 0
          ? (effectiveOffset.abs() / curExpansion).clamp(0.0, 1.0)
          : 0.0;
      final curBarHeight = curExpansion > 0
          ? collapsedHeight + curExpansion * (1 - curCollapseFraction)
          : collapsedHeight;
      return (
        offset: effectiveOffset,
        contentTop: math.max(
          curBarHeight + expandedBottomPadding,
          smallTextBottomForLayout + expandedBottomPadding,
        ),
      );
    }

    Widget decorate(Widget body, double featherExtent) {
      final foreground = SafeArea(
        top: widget.defaultWindowInsetsPadding,
        bottom: false,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
          child: Stack(
            clipBehavior: widget.clipBehavior,
            children: [
              if (widget.clipBehavior == Clip.none)
                body
              else
                ClipRect(clipBehavior: widget.clipBehavior, child: body),
            ],
          ),
        ),
      );
      if (!widget.blurred) {
        return Material(color: bgColor, child: foreground);
      }
      final sigma = widget.blurRadius.clamp(0.0, 150.0) * 0.45;
      return Material(
        type: MaterialType.transparency,
        child: Stack(
          children: [
            Positioned.fill(
              child: HeaderBackdrop(
                sigma: sigma,
                tint: bgColor.withValues(alpha: widget.blurTintAlpha),
                feather:
                    WallpaperScope.activeOf(context) &&
                    !MediaQuery.highContrastOf(context),
                featherExtent: featherExtent,
              ),
            ),
            foreground,
          ],
        ),
      );
    }

    final body = AnimatedBuilder(
      animation: Listenable.merge([
        if (behavior != null) behavior.state,
        _smallTitleController,
      ]),
      builder: (context, _) {
        final curFraction = behavior?.state.collapsedFraction ?? 0.0;
        final layout = currentLayout();
        final effectiveOffset = layout.offset;

        // Preserve the upstream handoff from the clipped large title to the
        // rising small title, including its animation timing.
        final smallVisible =
            curFraction >= MiuixTopAppBarDefaults.smallTitleRevealFraction;
        if (_smallTitleShown == null) {
          _smallTitleShown = smallVisible;
          _smallTitleController.value = smallVisible ? 1.0 : 0.0;
        } else if (smallVisible != _smallTitleShown) {
          _smallTitleShown = smallVisible;
          if (smallVisible) {
            _smallTitleController.forward();
          } else {
            _smallTitleController.reverse();
          }
        }

        final largeOpacity =
            (1.0 - curFraction * MiuixTopAppBarDefaults.largeTitleFadeRate)
                .clamp(0.0, 1.0);
        final smallOpacity = _smallTitleAnim.value;
        final smallTitleRise =
            MiuixTopAppBarDefaults.smallTitleRisePx *
            (1.0 - _smallTitleAnim.value);

        final largeLeft = widget.titlePadding;
        final largeTitleMaxWidth = math.max(
          0.0,
          contentWidth - largeLeft - widget.titlePadding,
        );

        final smallAvailWidth = math.max(
          0.0,
          contentWidth - navWidth - actionsWidth,
        );
        final smallTitleWidth = math.min(smallTitleTextWidth, smallAvailWidth);
        var smallLeft = (contentWidth - smallTitleWidth) / 2;
        if (smallLeft < navWidth) {
          smallLeft = navWidth;
        } else if (smallLeft + smallTitleWidth > contentWidth - actionsWidth) {
          smallLeft = contentWidth - actionsWidth - smallTitleWidth;
        }
        smallLeft = smallLeft.clamp(
          0.0,
          math.max(0.0, contentWidth - smallTitleWidth),
        );
        final smallTitleTop = verticalCenter - smallTitleTextHeight / 2;
        final smallTitleMaxWidth = math.max(
          0.0,
          contentWidth - smallLeft - actionsWidth,
        );

        final subtitleWidth = subtitleSize.width;
        final smallSubtitleLeft =
            (contentWidth - math.min(subtitleWidth, smallAvailWidth)) / 2;

        final curContentTop = layout.contentTop;
        final curLayoutHeight = curContentTop + bottomContentHeight;

        final content = SizedBox(
          width: contentWidth,
          height: curLayoutHeight,
          child: Stack(
            clipBehavior: widget.clipBehavior,
            children: [
              // Keep outgoing large text clipped below the collapsed bar.
              Positioned(
                top: collapsedHeight,
                left: 0,
                right: 0,
                height:
                    largeTitleTextHeight +
                    titleSubtitleSpacing +
                    (hasSubtitle ? smallSubtitleHeight : 0.0),
                child: ClipRect(
                  child: Stack(
                    children: [
                      Positioned(
                        left: largeLeft,
                        top: effectiveOffset,
                        child: _titleOpacity(
                          large: true,
                          opacity: largeOpacity,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: largeTitleMaxWidth,
                            ),
                            child: Text(
                              largeTitleText,
                              style: largeTitleStyle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ),
                      if (hasSubtitle)
                        Positioned(
                          left: largeLeft,
                          top:
                              largeTitleTextHeight +
                              titleSubtitleSpacing +
                              effectiveOffset,
                          child: _titleOpacity(
                            large: true,
                            opacity: largeOpacity,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: largeTitleMaxWidth,
                              ),
                              child: Text(
                                widget.subtitle,
                                style: subtitleStyle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),

              if (smallOpacity > 0.001)
                Positioned(
                  left: smallLeft,
                  top: smallTitleTop + smallTitleRise,
                  child: _titleOpacity(
                    opacity: smallOpacity,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: smallTitleMaxWidth),
                      child: Text(
                        widget.title,
                        style: smallTitleStyle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),

              if (hasSubtitle && smallOpacity > 0.001)
                Positioned(
                  left: smallSubtitleLeft,
                  top:
                      smallTitleBottomForLayout +
                      titleSubtitleSpacing +
                      smallTitleRise,
                  child: _titleOpacity(
                    opacity: smallOpacity,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: smallAvailWidth),
                      child: Text(
                        widget.subtitle,
                        style: subtitleStyle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),

              if (widget.navigationIcon != null)
                Positioned(
                  left: 0,
                  top: verticalCenter - navHeight / 2,
                  child: Padding(
                    key: _navigationIconKey,
                    padding: EdgeInsets.only(
                      left: widget.navigationIconPadding,
                    ),
                    child: widget.navigationIcon!,
                  ),
                ),

              if (widget.actions?.isNotEmpty ?? false)
                Positioned(
                  right: 0,
                  top: verticalCenter - actionsHeight / 2,
                  child: Padding(
                    key: _actionsKey,
                    padding: EdgeInsets.only(right: widget.actionIconPadding),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: widget.actions!,
                    ),
                  ),
                ),

              if (widget.bottomContent != null)
                Positioned(
                  left: 0,
                  right: 0,
                  top: curContentTop,
                  child: KeyedSubtree(
                    key: _bottomContentKey,
                    child: widget.bottomContent!,
                  ),
                ),
            ],
          ),
        );
        final spaceBelowSmallText =
            curLayoutHeight - smallTextBottomForLayout - smallTitleRise;
        // The rising title can occupy the settled bottom padding. Keep the
        // backdrop and text in one animation consumer so each frame agrees.
        final featherExtent = smallOpacity > 0.001
            ? spaceBelowSmallText.clamp(0.0, expandedBottomPadding)
            : expandedBottomPadding;
        return decorate(content, featherExtent);
      },
    );

    if (behavior != null) {
      final limit = -expansion;
      if (behavior.state.heightOffsetLimit != limit) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) behavior.state.heightOffsetLimit = limit;
        });
      }
    }

    return body;
  }
}
