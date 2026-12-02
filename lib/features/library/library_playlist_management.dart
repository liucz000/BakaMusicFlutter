import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/strings.dart';
import '../../widgets/baka_menu.dart';

enum LibraryPlaylistManagementMode { normal, selecting, sorting }

/// Only ephemeral presentation state; each workspace owns durable mutations.
class LibraryPlaylistManagementController extends ChangeNotifier {
  LibraryPlaylistManagementMode mode = LibraryPlaylistManagementMode.normal;
  final Set<String> _selected = {};
  final List<String> _draft = [];
  bool _busy = false;
  String? _rangeStart;
  bool get active => mode != LibraryPlaylistManagementMode.normal;
  bool get selecting => mode == LibraryPlaylistManagementMode.selecting;
  bool get sorting => mode == LibraryPlaylistManagementMode.sorting;
  bool get busy => _busy;
  Set<String> get selectedIds => Set.unmodifiable(_selected);
  List<String> get draftIds => List.unmodifiable(_draft);
  set busy(bool value) {
    if (_busy == value) return;
    _busy = value;
    notifyListeners();
  }

  void beginSelection([String? id]) {
    if (busy || sorting) return;
    mode = LibraryPlaylistManagementMode.selecting;
    _rangeStart = null;
    _selected.clear();
    if (id != null) _selected.add(id);
    notifyListeners();
  }

  void beginSorting(Iterable<String> ids) {
    if (busy) return;
    mode = LibraryPlaylistManagementMode.sorting;
    _selected.clear();
    _draft
      ..clear()
      ..addAll(ids);
    notifyListeners();
  }

  void toggle(String id) {
    if (!selecting || busy) return;
    if (!_selected.remove(id)) _selected.add(id);
    notifyListeners();
  }

  /// Two left swipes mark the inclusive start/end in visible order.
  void selectRange(String id, Iterable<String> ids) {
    if (!selecting || busy) return;
    final ordered = ids.toList();
    final end = ordered.indexOf(id);
    if (end < 0) return;
    final start = _rangeStart == null ? -1 : ordered.indexOf(_rangeStart!);
    if (start < 0) {
      _rangeStart = id;
      _selected.add(id);
    } else {
      final low = start < end ? start : end;
      final high = start > end ? start : end;
      _selected.addAll(ordered.sublist(low, high + 1));
      _rangeStart = null;
    }
    notifyListeners();
  }

  void selectAll(Iterable<String> ids) {
    if (!selecting || busy) return;
    _rangeStart = null;
    final all = ids.toSet();
    if (_selected.containsAll(all)) {
      _selected.clear();
    } else {
      _selected
        ..clear()
        ..addAll(all);
    }
    notifyListeners();
  }

  void reconcile(Iterable<String> ids) {
    final available = ids.toSet();
    _selected.retainAll(available);
    if (!available.contains(_rangeStart)) _rangeStart = null;
    if (sorting) {
      final previous = _draft.toSet();
      final added = ids.where((id) => !previous.contains(id)).toList();
      _draft.removeWhere((id) => !available.contains(id));
      _draft.insertAll(0, added);
    }
  }

  void reorder(int oldIndex, int newIndex) {
    if (!sorting || busy) return;
    if (newIndex > oldIndex) newIndex--;
    _draft.insert(newIndex, _draft.removeAt(oldIndex));
    notifyListeners();
  }

  void reorderItem(int oldIndex, int newIndex) {
    if (!sorting || busy) return;
    _draft.insert(newIndex, _draft.removeAt(oldIndex));
    notifyListeners();
  }

  void moveToTop(String id) {
    if (!sorting || busy || !_draft.remove(id)) return;
    _draft.insert(0, id);
    notifyListeners();
  }

  void cancel() {
    if (busy) return;
    retire();
  }

  /// Retire a hidden page without cancelling its already-started durable write.
  void retire() {
    _rangeStart = null;
    mode = LibraryPlaylistManagementMode.normal;
    _selected.clear();
    _draft.clear();
    notifyListeners();
  }
}

class LibraryPlaylistManagementMenu extends StatelessWidget {
  const LibraryPlaylistManagementMenu({
    super.key,
    required this.controller,
    required this.ids,
  });
  final LibraryPlaylistManagementController controller;
  final List<String> ids;
  @override
  Widget build(BuildContext context) => BakaMenu<String>(
    tooltip: tr('歌单管理'),
    enabled: !controller.busy,
    items: [
      BakaMenuItem(
        'sort',
        tr('调整顺序'),
        icon: Icons.swap_vert_rounded,
        enabled: ids.length > 1,
      ),
      BakaMenuItem(
        'manage',
        tr('批量删除'),
        icon: Icons.delete_outline_rounded,
        enabled: ids.isNotEmpty,
      ),
    ],
    onSelected: (value) => value == 'sort'
        ? controller.beginSorting(ids)
        : controller.beginSelection(),
    child: const PlaylistManagementGlyph(),
  );
}

class LibraryPlaylistManagementHeading extends StatelessWidget {
  const LibraryPlaylistManagementHeading({
    super.key,
    required this.controller,
    required this.ids,
    required this.onDelete,
    required this.onSaveOrder,
  });
  final LibraryPlaylistManagementController controller;
  final List<String> ids;
  final VoidCallback onDelete, onSaveOrder;
  @override
  Widget build(BuildContext context) {
    final c = controller;
    final title = Text(
      c.sorting ? tr('调整顺序') : tr('已选 {0} 个歌单', [c.selectedIds.length]),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: MiuixTheme.of(context).textStyles.title3.copyWith(fontSize: 17),
    );
    final theme = MiuixTheme.of(context);
    final actions = <Widget>[
      TextButton(
        style: TextButton.styleFrom(
          foregroundColor: theme.colors.primary,
          minimumSize: const Size(44, 44),
          padding: const EdgeInsets.symmetric(horizontal: 10),
        ),
        onPressed: c.busy
            ? null
            : c.sorting
            ? c.cancel
            : () => c.selectAll(ids),
        child: Text(
          tr(
            c.sorting
                ? '取消'
                : (ids.isNotEmpty && c.selectedIds.length == ids.length
                      ? '取消全选'
                      : '全选'),
          ),
        ),
      ),
      if (c.selecting)
        Tooltip(
          message: tr('删除所选歌单'),
          child: MiuixIconButton(
            onPressed: c.busy || c.selectedIds.isEmpty ? null : onDelete,
            child: Icon(
              Icons.delete_outline_rounded,
              color: c.selectedIds.isEmpty
                  ? theme.colors.onSurfaceVariantSummary
                  : Theme.of(context).colorScheme.error,
            ),
          ),
        ),
      TextButton(
        style: TextButton.styleFrom(
          foregroundColor: theme.colors.primary,
          minimumSize: const Size(44, 44),
          padding: const EdgeInsets.symmetric(horizontal: 10),
        ),
        onPressed: c.busy
            ? null
            : c.sorting
            ? onSaveOrder
            : c.cancel,
        child: Text(tr('完成')),
      ),
      if (c.busy)
        const SizedBox.square(
          dimension: 20,
          child: MiuixCircularProgressIndicator(),
        ),
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 12),
      decoration: BoxDecoration(
        color: theme.colors.primary.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) =>
                constraints.maxWidth <
                    300 *
                        MediaQuery.textScalerOf(context)
                            .scale(1)
                            .clamp(1.0, 2.5)
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      title,
                      Wrap(alignment: WrapAlignment.end, children: actions),
                    ],
                  )
                : Row(
                    children: [
                      Expanded(child: title),
                      ...actions,
                    ],
                  ),
          ),
          if (c.selecting)
            Padding(
              padding: const EdgeInsets.only(top: 4, right: 8),
              child: Text(
                tr('左滑起点，再左滑终点，选中整段'),
                style: theme.textStyles.footnote1.copyWith(
                  color: theme.colors.onSurfaceVariantSummary,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// List strokes with a small editing pen, distinct from per-playlist overflow.
class PlaylistManagementGlyph extends StatelessWidget {
  const PlaylistManagementGlyph({super.key});
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 24,
    child: CustomPaint(
      painter: _PlaylistManagementPainter(
        MiuixTheme.of(context).colors.primary,
      ),
    ),
  );
}

class _PlaylistManagementPainter extends CustomPainter {
  const _PlaylistManagementPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    final pen = Paint()
      ..color = color
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    canvas.drawLine(const Offset(4, 5), const Offset(20, 5), pen);
    canvas.drawLine(const Offset(4, 11), const Offset(14, 11), pen);
    canvas.drawLine(const Offset(4, 17), const Offset(9, 17), pen);
    canvas.drawPath(
      Path()
        ..moveTo(12, 20)
        ..lineTo(13, 16)
        ..lineTo(19, 10)
        ..lineTo(22, 13)
        ..lineTo(16, 19)
        ..close(),
      pen,
    );
    canvas.drawLine(const Offset(18, 11), const Offset(21, 14), pen);
  }

  @override
  bool shouldRepaint(_PlaylistManagementPainter oldDelegate) =>
      color != oldDelegate.color;
}

class LibraryPlaylistSortActions extends StatelessWidget {
  const LibraryPlaylistSortActions({
    super.key,
    required this.controller,
    required this.id,
    required this.index,
  });
  final LibraryPlaylistManagementController controller;
  final String id;
  final int index;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Tooltip(
        message: tr('移到顶部'),
        child: MiuixIconButton(
          onPressed: controller.busy || index == 0
              ? null
              : () => controller.moveToTop(id),
          child: const Icon(Icons.vertical_align_top_rounded),
        ),
      ),
      ReorderableDragStartListener(
        index: index,
        enabled: !controller.busy,
        child: Semantics(
          label: tr('拖动调整顺序'),
          child: const Padding(
            padding: EdgeInsets.all(12),
            child: Icon(Icons.drag_handle_rounded),
          ),
        ),
      ),
    ],
  );
}

/// A local route entry sits above tab history; popup PopScopes veto it first.
class LibraryPlaylistManagementBackBoundary extends StatefulWidget {
  const LibraryPlaylistManagementBackBoundary({
    super.key,
    required this.controller,
    required this.child,
  });
  final LibraryPlaylistManagementController controller;
  final Widget child;
  @override
  State<LibraryPlaylistManagementBackBoundary> createState() =>
      _LibraryPlaylistManagementBackBoundaryState();
}

class _LibraryPlaylistManagementBackBoundaryState
    extends State<LibraryPlaylistManagementBackBoundary> {
  ModalRoute<dynamic>? _route;
  LocalHistoryEntry? _entry;
  bool _visible = true;
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_sync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    final changed = _route != null && !identical(route, _route);
    if (changed) {
      final entry = _entry;
      _entry = null;
      entry?.remove();
    }
    _route = route;
    _visible = TickerMode.valuesOf(context).enabled;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_visible || changed) widget.controller.retire();
      _sync();
    });
  }

  void _sync() {
    if (_visible &&
        widget.controller.active &&
        _entry == null &&
        _route != null) {
      late final LocalHistoryEntry entry;
      entry = LocalHistoryEntry(
        onRemove: () {
          if (!identical(_entry, entry)) return;
          _entry = null;
          widget.controller.cancel();
        },
      );
      _entry = entry;
      _route!.addLocalHistoryEntry(entry);
    } else if (!widget.controller.active && _entry != null) {
      final entry = _entry;
      _entry = null;
      entry!.remove();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _route?.isCurrent == true) {
        NavigationNotification(
          canHandlePop:
              _route!.canPop ||
              _route!.popDisposition == RoutePopDisposition.doNotPop,
        ).dispatch(context);
      }
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_sync);
    final entry = _entry;
    _entry = null;
    entry?.remove();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) => PopScope(
      canPop: !_visible || !widget.controller.busy,
      child: widget.child,
    ),
  );
}
