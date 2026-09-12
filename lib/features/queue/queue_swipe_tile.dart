import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/strings.dart';
import '../../widgets/baka_card.dart';

/// Keep the card's own shape and transparent row spacing in the drag overlay.
/// The default Material list proxy paints an opaque rectangle under that space.
Widget queueDragProxy(Widget child, int index, Animation<double> animation) =>
    Material(type: MaterialType.transparency, child: child);

/// Gestures only: the caller removes the entry through the native queue service.
class QueueSwipeTile extends StatefulWidget {
  const QueueSwipeTile({
    super.key,
    required this.onRemove,
    required this.child,
  });

  final VoidCallback onRemove;
  final Widget child;

  @override
  State<QueueSwipeTile> createState() => _QueueSwipeTileState();
}

class _QueueSwipeTileState extends State<QueueSwipeTile> {
  double _swipeProgress = 0;

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    Widget background(AlignmentDirectional alignment) => Align(
      alignment: alignment,
      child: FractionallySizedBox(
        widthFactor: _swipeProgress,
        heightFactor: 1,
        // Round the revealed width itself. Dismissible clips a full-width
        // background with a rectangle, cutting off its two inner corners.
        child: BakaCard(
          insideMargin: EdgeInsets.zero,
          child: ColoredBox(
            color: colors.error,
            // Keep the label at its natural width during tiny reveals; the
            // card clips it without squeezing the Row into a layout overflow.
            child: OverflowBox(
              alignment: alignment,
              minWidth: 0,
              maxWidth: double.infinity,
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
          background: background(AlignmentDirectional.centerStart),
          secondaryBackground: background(AlignmentDirectional.centerEnd),
          onUpdate: (details) =>
              setState(() => _swipeProgress = details.progress),
          onDismissed: (_) => widget.onRemove(),
          child: widget.child,
        ),
      ),
    );
  }
}
