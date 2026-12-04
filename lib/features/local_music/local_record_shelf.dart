import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../widgets/reserved_line_text.dart';

/// Only nearby sleeves are painted; preserve the original far-to-near order.
@visibleForTesting
List<int> localRecordVisibleIndices(int count, double page) {
  if (count == 0 || !page.isFinite) return [];
  final start = (page - 2.5).ceil().clamp(0, count);
  final end = (page + 2.5).floor().clamp(-1, count - 1);
  return [for (var index = start; index <= end; index++) index]
    ..sort((a, b) => (b - page).abs().compareTo((a - page).abs()));
}

/// Native collection identities and shared detail actions come from the owner.
/// Turning a sleeve only browses: it never changes the playback queue.
class LocalRecord {
  const LocalRecord({
    required this.identity,
    required this.title,
    required this.subtitle,
    required this.artwork,
    required this.onOpen,
  });

  final Object identity;
  final String title, subtitle;
  final Widget Function(double size) artwork;
  final VoidCallback onOpen;
}

/// Compare order without allocating identity lists or retaining stale metadata.
@visibleForTesting
bool localRecordIdentitiesEqual(List<LocalRecord> a, List<LocalRecord> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].identity != b[i].identity) return false;
  }
  return true;
}

class LocalRecordShelf extends StatefulWidget {
  const LocalRecordShelf({super.key, required this.records});
  final List<LocalRecord> records;

  @override
  State<LocalRecordShelf> createState() => _LocalRecordShelfState();
}

class _LocalRecordShelfState extends State<LocalRecordShelf> {
  final _pages = PageController();
  int _selected = 0;

  @override
  void didUpdateWidget(LocalRecordShelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (localRecordIdentitiesEqual(oldWidget.records, widget.records)) {
      return;
    }
    final identity = oldWidget.records.isEmpty
        ? null
        : oldWidget
              .records[_selected.clamp(0, oldWidget.records.length - 1)]
              .identity;
    final retained = widget.records.indexWhere(
      (record) => record.identity == identity,
    );
    _selected = retained < 0 ? 0 : retained;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _pages.hasClients) _pages.jumpToPage(_selected);
    });
  }

  void _turn(int page, bool reduced) {
    if (page < 0 || page >= widget.records.length || !_pages.hasClients) return;
    if (reduced) {
      _pages.jumpToPage(page);
    } else {
      _pages.animateToPage(
        page,
        duration: const Duration(milliseconds: 380),
        curve: Curves.easeOutQuart,
      );
    }
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    if (widget.records.isEmpty) return const SizedBox.shrink();
    final theme = MiuixTheme.of(context);
    final reduced =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context);
    final record = widget.records[_selected];
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: LayoutBuilder(
          builder: (context, bounds) {
            final cover = (bounds.maxWidth * .60).clamp(150.0, 260.0);
            final stageHeight = cover * 1.26 + 24;
            return Column(
              key: const ValueKey('local-record-shelf'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr('唱片架'),
                          style: theme.textStyles.subtitle.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        '${_selected + 1} / ${widget.records.length}',
                        style: theme.textStyles.footnote1.copyWith(
                          color: theme.colors.onSurfaceVariantSummary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  height: stageHeight,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (event) {
                      // The scroll viewport owns drag arbitration. Taps use the
                      // visible centre/side lanes rather than invisible page cells.
                      final x = event.localPosition.dx - bounds.maxWidth / 2;
                      if (x.abs() <= cover / 2) {
                        record.onOpen();
                      } else {
                        _turn(_selected + (x < 0 ? -1 : 1), reduced);
                      }
                    },
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: AnimatedBuilder(
                            animation: _pages,
                            builder: (context, _) {
                              final page =
                                  _pages.hasClients &&
                                      _pages.position.hasContentDimensions
                                  ? (_pages.page ?? _selected.toDouble())
                                  : _selected.toDouble();
                              final visible = localRecordVisibleIndices(
                                widget.records.length,
                                page,
                              );
                              return Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  for (final index in visible)
                                    _lane(
                                      index,
                                      page,
                                      bounds.maxWidth,
                                      cover,
                                      reduced,
                                    ),
                                ],
                              );
                            },
                          ),
                        ),
                        Positioned.fill(
                          child: ExcludeSemantics(
                            child: PageView.builder(
                              key: const ValueKey('local-record-pages'),
                              controller: _pages,
                              itemCount: widget.records.length,
                              onPageChanged: (value) =>
                                  setState(() => _selected = value),
                              itemBuilder: (_, _) => const SizedBox.expand(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (widget.records.length > 1)
                      IconButton(
                        key: const ValueKey('local-record-previous'),
                        tooltip: tr('上一张专辑'),
                        onPressed: _selected == 0
                            ? null
                            : () => _turn(_selected - 1, reduced),
                        icon: const Icon(Icons.chevron_left_rounded, size: 22),
                      ),
                    Expanded(
                      child: InkWell(
                        onTap: record.onOpen,
                        borderRadius: BorderRadius.circular(12),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 6,
                            horizontal: 4,
                          ),
                          child: AnimatedSwitcher(
                            duration: reduced
                                ? Duration.zero
                                : const Duration(milliseconds: 180),
                            transitionBuilder: (child, animation) =>
                                FadeTransition(
                                  // Fade through, rather than drawing two different
                                  // album titles over each other during the handoff.
                                  opacity: animation.drive(
                                    CurveTween(
                                      curve: const Interval(
                                        .5,
                                        1,
                                        curve: Curves.easeOut,
                                      ),
                                    ),
                                  ),
                                  child: child,
                                ),
                            layoutBuilder: (current, previous) => Stack(
                              alignment: Alignment.center,
                              children: [
                                for (final child in previous)
                                  ExcludeSemantics(child: child),
                                ?current,
                              ],
                            ),
                            child: Column(
                              key: ValueKey<Object>(record.identity),
                              children: [
                                ReservedLineText(
                                  record.title,
                                  textKey: const ValueKey('local-record-title'),
                                  textAlign: TextAlign.center,
                                  alignment: Alignment.bottomCenter,
                                  style: theme.textStyles.title3.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                ReservedLineText(
                                  record.subtitle,
                                  textAlign: TextAlign.center,
                                  alignment: Alignment.topCenter,
                                  style: theme.textStyles.footnote1.copyWith(
                                    color: theme.colors.onSurfaceVariantSummary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (widget.records.length > 1)
                      IconButton(
                        key: const ValueKey('local-record-next'),
                        tooltip: tr('下一张专辑'),
                        onPressed: _selected == widget.records.length - 1
                            ? null
                            : () => _turn(_selected + 1, reduced),
                        icon: const Icon(Icons.chevron_right_rounded, size: 22),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _lane(
    int index,
    double page,
    double width,
    double cover,
    bool reduced,
  ) {
    final item = widget.records[index];
    final delta = index - page;
    final distance = delta.abs().clamp(0.0, 2.5);
    final near = distance.clamp(0.0, 1.0);
    final turn = near * near * (3 - 2 * near);
    // Open a small gap while two sleeves exchange depth. With linear spacing
    // their planes overlapped exactly when paint order swapped at half a page,
    // producing a hard seam. The outer lanes leave the viewport before culling.
    final translation =
        delta.sign *
        width *
        (reduced
            ? .68 * distance
            : distance <= 1
            ? .36 * math.sin(distance * math.pi / 2)
            : .36 + .21 * math.pow(distance - 1, 2));
    final scale = reduced ? 1.0 : 1 - .22 * near - .08 * (distance - near);
    final transform = Matrix4.identity()
      ..setEntry(3, 2, reduced ? 0 : .0016)
      ..rotateY(reduced ? 0 : -delta.sign * turn * math.pi * .31)
      ..scaleByDouble(scale, scale, 1, 1);
    final selected = index == _selected;
    final colors = MiuixTheme.of(context).colors;
    return Positioned(
      key: ValueKey<Object>(('local-record-lane', item.identity)),
      left: (width - cover) / 2 + translation,
      top: 16 + (reduced ? 0 : near * cover * .07),
      width: cover,
      child: Transform(
        key: ValueKey<Object>(('local-record-transform', item.identity)),
        transform: transform,
        alignment: Alignment.center,
        child: Semantics(
          key: ValueKey<Object>(('local-record-semantics', item.identity)),
          container: true,
          selected: selected,
          button: true,
          label: item.title,
          excludeSemantics: true,
          onTap: selected ? item.onOpen : () => _turn(index, reduced),
          child: Column(
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                      color: colors.onSurface.withValues(alpha: .14),
                      blurRadius: 22,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: ClipRRect(
                  key: ValueKey<Object>(('local-record-cover', item.identity)),
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox.square(
                    dimension: cover,
                    child: RepaintBoundary(child: item.artwork(cover)),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              ExcludeSemantics(
                child: IgnorePointer(
                  child: ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (rect) => const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x38FFFFFF), Color(0x00FFFFFF)],
                      stops: [0, .95],
                    ).createShader(rect),
                    child: SizedBox(
                      height: cover * .22,
                      width: cover,
                      child: ClipRect(
                        child: OverflowBox(
                          alignment: Alignment.topCenter,
                          minHeight: cover,
                          maxHeight: cover,
                          child: Transform.flip(
                            flipY: true,
                            child: RepaintBoundary(child: item.artwork(cover)),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
