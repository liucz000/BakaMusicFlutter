import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/strings.dart';
import '../../widgets/baka_menu.dart';
import '../../widgets/selection_toolbar.dart';

enum LibraryPlaylistManagementMode { normal, selecting, sorting }

/// Only ephemeral presentation state; each workspace owns durable mutations.
class LibraryPlaylistManagementController extends ChangeNotifier {
  LibraryPlaylistManagementMode mode = LibraryPlaylistManagementMode.normal;
  final Set<String> _selected = {};
  final List<String> _draft = [];
  Set<String>? _selectedSnapshot;
  List<String>? _draftSnapshot;
  bool _busy = false;
  String? _rangeStart;
  bool _rangeSelecting = true;
  bool get active => mode != LibraryPlaylistManagementMode.normal;
  bool get selecting => mode == LibraryPlaylistManagementMode.selecting;
  bool get sorting => mode == LibraryPlaylistManagementMode.sorting;
  bool get busy => _busy;
  // Rows and toolbars share one immutable copy per mutation. Old snapshots
  // remain valid for asynchronous operations after selection/order changes.
  Set<String> get selectedIds =>
      _selectedSnapshot ??= Set.unmodifiable(_selected);
  List<String> get draftIds => _draftSnapshot ??= List.unmodifiable(_draft);

  void _invalidateSnapshots() {
    _selectedSnapshot = null;
    _draftSnapshot = null;
  }

  set busy(bool value) {
    if (_busy == value) return;
    _busy = value;
    notifyListeners();
  }

  void beginSelection([String? id]) {
    if (busy || sorting) return;
    _invalidateSnapshots();
    mode = LibraryPlaylistManagementMode.selecting;
    _rangeStart = null;
    _selected.clear();
    if (id != null) _selected.add(id);
    notifyListeners();
  }

  void beginSorting(Iterable<String> ids) {
    if (busy) return;
    _invalidateSnapshots();
    mode = LibraryPlaylistManagementMode.sorting;
    _selected.clear();
    _draft
      ..clear()
      ..addAll(ids);
    notifyListeners();
  }

  void toggle(String id) {
    if (!selecting || busy) return;
    _invalidateSnapshots();
    if (!_selected.remove(id)) _selected.add(id);
    notifyListeners();
  }

  /// The start row determines whether both endpoints select or clear the range.
  void selectRange(String id, Iterable<String> ids) {
    if (!selecting || busy) return;
    _invalidateSnapshots();
    final ordered = ids.toList();
    final end = ordered.indexOf(id);
    if (end < 0) return;
    final start = _rangeStart == null ? -1 : ordered.indexOf(_rangeStart!);
    if (start < 0) {
      _rangeStart = id;
      _rangeSelecting = !_selected.contains(id);
      if (_rangeSelecting) {
        _selected.add(id);
      } else {
        _selected.remove(id);
      }
    } else {
      final low = start < end ? start : end;
      final high = start > end ? start : end;
      final range = ordered.sublist(low, high + 1);
      if (_rangeSelecting) {
        _selected.addAll(range);
      } else {
        _selected.removeAll(range);
      }
      _rangeStart = null;
    }
    notifyListeners();
  }

  void selectAll(Iterable<String> ids) {
    if (!selecting || busy) return;
    _invalidateSnapshots();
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
    _invalidateSnapshots();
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
    _invalidateSnapshots();
    if (newIndex > oldIndex) newIndex--;
    _draft.insert(newIndex, _draft.removeAt(oldIndex));
    notifyListeners();
  }

  void reorderItem(int oldIndex, int newIndex) {
    if (!sorting || busy) return;
    _invalidateSnapshots();
    _draft.insert(newIndex, _draft.removeAt(oldIndex));
    notifyListeners();
  }

  void moveToTop(String id) {
    _invalidateSnapshots();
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
    _invalidateSnapshots();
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
    final theme = MiuixTheme.of(context);
    return SelectionToolbar(
      title: c.sorting ? tr('调整顺序') : tr('已选 {0} 个歌单', [c.selectedIds.length]),
      allSelected: ids.isNotEmpty && c.selectedIds.length == ids.length,
      busy: c.busy,
      sorting: c.sorting,
      foregroundColor: theme.colors.onSurface,
      actionColor: theme.colors.primary,
      destructiveColor: theme.colors.error,
      onSelectAll: c.sorting ? c.cancel : () => c.selectAll(ids),
      onDone: c.sorting ? onSaveOrder : c.cancel,
      removeLabel: c.selecting ? tr('删除所选歌单') : null,
      onRemove: c.selectedIds.isEmpty ? null : onDelete,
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
