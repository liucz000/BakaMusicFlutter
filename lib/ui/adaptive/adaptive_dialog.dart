import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import 'adaptive_layout.dart';

/// Keep Miuix's popup host, dismissal and motion while making the *whole*
/// dialog scrollable. A fixed title/summary can otherwise consume the IME area.
class AdaptiveOverlayDialog extends StatelessWidget {
  const AdaptiveOverlayDialog({
    super.key,
    required this.show,
    required this.content,
    this.title,
    this.summary,
    this.onDismissRequest,
  });

  final bool show;
  final Widget content;
  final String? title;
  final String? summary;
  final VoidCallback? onDismissRequest;

  @override
  Widget build(BuildContext context) {
    final layout = AdaptiveLayout.of(context);
    final media = MediaQuery.of(context);
    final theme = MiuixTheme.of(context);
    final large = layout.safeSize.shortestSide >= 600;
    final maxHeight = math.max(
      0.0,
      math.min(
        layout.visibleHeight - 44, // outside bottom 12 + inside vertical 32
        large ? media.size.height * 2 / 3 - 32 : double.infinity,
      ),
    );
    return PopScope<void>(
      canPop: !show,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && show) {
          FocusManager.instance.primaryFocus?.unfocus();
          onDismissRequest?.call();
        }
      },
      child: MiuixOverlayDialog(
        show: show,
        onDismissRequest: onDismissRequest,
        largeScreen: large,
        insideMargin: const Size(24, 16),
        outsideMargin: Size(
          math.max(
            12,
            math.max(layout.bodyInsets.left, layout.bodyInsets.right),
          ),
          12,
        ),
        // The popup host animates its IME padding independently from MediaQuery.
        // Flex against its current frame as well as the calculated visible height.
        content: Flexible(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (title != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        title!,
                        textAlign: TextAlign.center,
                        style: theme.textStyles.title4.copyWith(
                          fontWeight: FontWeight.w500,
                          color: theme.colors.onBackground,
                        ),
                      ),
                    ),
                  if (summary != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        summary!,
                        textAlign: TextAlign.center,
                        style: theme.textStyles.body1.copyWith(
                          color: theme.colors.onSurfaceVariantSummary,
                        ),
                      ),
                    ),
                  content,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
