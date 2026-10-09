import 'dart:math' as math;

import 'package:flutter/widgets.dart';

class WorkspaceContentBody extends StatelessWidget {
  const WorkspaceContentBody({
    super.key,
    required this.padding,
    required this.bottomOffset,
    required this.child,
  });

  final EdgeInsets padding;
  final double bottomOffset;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return Padding(
      padding: padding.copyWith(
        bottom: math.max(
          padding.bottom,
          media.viewInsets.bottom - bottomOffset,
        ),
      ),
      child: MediaQuery(
        data: media.copyWith(
          padding: media.padding.copyWith(bottom: 0),
          viewPadding: media.viewPadding.copyWith(bottom: 0),
          viewInsets: media.viewInsets.copyWith(bottom: 0),
        ),
        child: child,
      ),
    );
  }
}
