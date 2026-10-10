import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'adaptive_layout.dart';
import '../shell/workspace_content_body.dart';

/// Body-only inset ownership for standalone small Miuix scaffolds. The popup
/// host remains full-window; scroll/focus geometry excludes the bar and IME.
class AdaptivePageBody extends StatelessWidget {
  const AdaptivePageBody({
    super.key,
    required this.padding,
    required this.builder,
    this.maxWidth = 960,
  });

  final EdgeInsets padding;
  final double maxWidth;
  final Widget Function(BuildContext context, EdgeInsets padding) builder;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final bottom = math.max(
      padding.bottom,
      math.max(media.viewPadding.bottom, media.viewInsets.bottom),
    );
    return AdaptiveLayoutScope(
      layout: AdaptiveLayout.of(context),
      child: Padding(
        padding: EdgeInsets.only(top: padding.top, bottom: bottom),
        child: MediaQuery(
          data: media.copyWith(
            padding: media.padding.copyWith(top: 0, bottom: 0),
            viewPadding: media.viewPadding.copyWith(top: 0, bottom: 0),
            viewInsets: media.viewInsets.copyWith(bottom: 0),
          ),
          child: LayoutBuilder(
            builder: (context, bounds) => builder(
              context,
              boundedContentPadding(
                bounds.maxWidth,
                padding.copyWith(
                  top: 0,
                  bottom: WorkspaceDockInsets.bottomOf(context),
                ),
                maxWidth: maxWidth,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
