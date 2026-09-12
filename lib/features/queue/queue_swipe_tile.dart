import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/strings.dart';
import '../../widgets/baka_card.dart';

/// Keep the card's own shape and transparent row spacing in the drag overlay.
/// The default Material list proxy paints an opaque rectangle under that space.
Widget queueDragProxy(Widget child, int index, Animation<double> animation) =>
    Material(type: MaterialType.transparency, child: child);

/// Gestures only: the caller removes the entry through the native queue service.
class QueueSwipeTile extends StatelessWidget {
  const QueueSwipeTile({
    super.key,
    required this.onRemove,
    required this.child,
  });

  final VoidCallback onRemove;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    Widget background(Alignment alignment) => BakaCard(
      insideMargin: EdgeInsets.zero,
      child: ColoredBox(
        color: colors.error,
        child: Align(
          alignment: alignment,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.delete_outline_rounded, color: colors.onError),
                const SizedBox(width: 8),
                Text(tr('从列表移除'), style: TextStyle(color: colors.onError)),
              ],
            ),
          ),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      // Clip the moving stack at the stationary card boundary as well.
      // Dismissible's rectangular viewport otherwise exposes square corners.
      child: ClipPath(
        clipBehavior: Clip.antiAlias,
        clipper: ShapeBorderClipper(
          shape: const MiuixSquircleBorder(
            cornerRadius: MiuixCardDefaults.cornerRadius,
          ),
          textDirection: Directionality.maybeOf(context),
        ),
        child: Dismissible(
          key: const ValueKey('queue-swipe'),
          direction: DismissDirection.horizontal,
          dismissThresholds: const {
            DismissDirection.startToEnd: 0.45,
            DismissDirection.endToStart: 0.45,
          },
          background: background(Alignment.centerLeft),
          secondaryBackground: background(Alignment.centerRight),
          onDismissed: (_) => onRemove(),
          child: child,
        ),
      ),
    );
  }
}
