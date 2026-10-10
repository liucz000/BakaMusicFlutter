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
    final keyboardInset = math.max(0.0, media.viewInsets.bottom - bottomOffset);
    return Padding(
      padding: padding.copyWith(bottom: keyboardInset),
      child: MediaQuery(
        data: media.copyWith(
          padding: media.padding.copyWith(bottom: 0),
          viewPadding: media.viewPadding.copyWith(bottom: 0),
          viewInsets: media.viewInsets.copyWith(bottom: 0),
        ),
        child: WorkspaceDockInsets(
          bottom: math.max(0.0, padding.bottom - keyboardInset),
          child: child,
        ),
      ),
    );
  }
}

class WorkspaceDockInsets extends InheritedWidget {
  const WorkspaceDockInsets({
    super.key,
    required this.bottom,
    required super.child,
  });

  final double bottom;

  static double bottomOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<WorkspaceDockInsets>()
          ?.bottom ??
      0;

  @override
  bool updateShouldNotify(WorkspaceDockInsets oldWidget) =>
      bottom != oldWidget.bottom;
}
