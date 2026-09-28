import 'package:flutter/widgets.dart';

/// UI intent lifetime only. Rust still validates sources and owns the queue.
class LocalPlaybackIntent extends InheritedWidget {
  const LocalPlaybackIntent({
    super.key,
    required this.revision,
    required super.child,
  });
  final int revision;

  static bool Function() capture(BuildContext context) {
    final revision = context
        .getInheritedWidgetOfExactType<LocalPlaybackIntent>()
        ?.revision;
    return () =>
        context.mounted &&
        context
                .getInheritedWidgetOfExactType<LocalPlaybackIntent>()
                ?.revision ==
            revision;
  }

  @override
  bool updateShouldNotify(LocalPlaybackIntent oldWidget) => false;
}
