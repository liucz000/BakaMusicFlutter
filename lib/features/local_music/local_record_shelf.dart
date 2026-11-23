import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';

/// Presentation only: native collection identities and the shared detail route
/// are supplied by the local library owner. Browsing never changes playback.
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

class LocalRecordShelf extends StatefulWidget {
  const LocalRecordShelf({super.key, required this.records});
  final List<LocalRecord> records;

  @override
  State<LocalRecordShelf> createState() => _LocalRecordShelfState();
}

class _LocalRecordShelfState extends State<LocalRecordShelf> {
  final _pages = PageController(viewportFraction: .74);
  int _selected = 0;

  @override
  void didUpdateWidget(LocalRecordShelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (listEquals(
      oldWidget.records.map((record) => record.identity).toList(),
      widget.records.map((record) => record.identity).toList(),
    )) {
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
    if (page < 0 || page >= widget.records.length) return;
    if (reduced) {
      _pages.jumpToPage(page);
    } else {
      _pages.animateToPage(
        page,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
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
        constraints: const BoxConstraints(maxWidth: 460),
        child: LayoutBuilder(
          builder: (context, bounds) {
            final coverSize = (bounds.maxWidth * .70).clamp(140.0, 300.0);
            return Column(
              key: const ValueKey('local-record-shelf'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 8),
                  child: Text(
                    tr('唱片架'),
                    style: theme.textStyles.subtitle.copyWith(
                      color: theme.colors.onSurfaceVariantSummary,
                    ),
                  ),
                ),
                SizedBox(
                  height: coverSize + 48,
                  child: PageView.builder(
                    key: const ValueKey('local-record-pages'),
                    controller: _pages,
                    itemCount: widget.records.length,
                    onPageChanged: (page) => setState(() => _selected = page),
                    itemBuilder: (context, index) {
                      final item = widget.records[index];
                      final selected = index == _selected;
                      return Center(
                        child: AnimatedRotation(
                          turns: reduced || selected
                              ? 0
                              : (index < _selected ? -.025 : .025),
                          duration: reduced
                              ? Duration.zero
                              : const Duration(milliseconds: 320),
                          curve: Curves.easeOutCubic,
                          child: AnimatedScale(
                            scale: reduced || selected ? 1 : .84,
                            duration: reduced
                                ? Duration.zero
                                : const Duration(milliseconds: 320),
                            curve: Curves.easeOutCubic,
                            child: Semantics(
                              container: true,
                              key: ValueKey<Object>((
                                'local-record-semantics',
                                item.identity,
                              )),
                              selected: selected,
                              button: true,
                              label: item.title,
                              onTap: selected
                                  ? item.onOpen
                                  : () => _turn(index, reduced),
                              excludeSemantics: true,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(20),
                                  boxShadow: [
                                    BoxShadow(
                                      color: theme.colors.onSurface.withValues(
                                        alpha: selected ? .12 : .04,
                                      ),
                                      blurRadius: 20,
                                      offset: const Offset(0, 10),
                                    ),
                                  ],
                                ),
                                child: Material(
                                  type: MaterialType.transparency,
                                  borderRadius: BorderRadius.circular(20),
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    key: ValueKey<Object>((
                                      'local-record-cover',
                                      item.identity,
                                    )),
                                    onTap: selected
                                        ? item.onOpen
                                        : () => _turn(index, reduced),
                                    child: SizedBox.square(
                                      dimension: coverSize,
                                      child: item.artwork(coverSize),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 8),
                InkWell(
                  onTap: record.onOpen,
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          record.title,
                          key: const ValueKey('local-record-title'),
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textStyles.title3.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (record.subtitle.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(
                            record.subtitle,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textStyles.body2.copyWith(
                              color: theme.colors.onSurfaceVariantSummary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (widget.records.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          key: const ValueKey('local-record-previous'),
                          tooltip: tr('上一张专辑'),
                          onPressed: _selected == 0
                              ? null
                              : () => _turn(_selected - 1, reduced),
                          icon: const Icon(Icons.chevron_left_rounded),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Text(
                            '${_selected + 1} / ${widget.records.length}',
                            style: theme.textStyles.footnote1.copyWith(
                              color: theme.colors.onSurfaceVariantSummary,
                            ),
                          ),
                        ),
                        IconButton(
                          key: const ValueKey('local-record-next'),
                          tooltip: tr('下一张专辑'),
                          onPressed: _selected == widget.records.length - 1
                              ? null
                              : () => _turn(_selected + 1, reduced),
                          icon: const Icon(Icons.chevron_right_rounded),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 12),
              ],
            );
          },
        ),
      ),
    );
  }
}
