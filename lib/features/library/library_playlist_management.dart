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

  void selectAll(Iterable<String> ids) {
    if (!selecting || busy) return;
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
        tr('调整歌单顺序'),
        icon: Icons.swap_vert_rounded,
        enabled: ids.length > 1,
      ),
      BakaMenuItem(
        'manage',
        tr('批量管理'),
        icon: Icons.checklist_rounded,
        enabled: ids.isNotEmpty,
      ),
    ],
    onSelected: (value) => value == 'sort'
        ? controller.beginSorting(ids)
        : controller.beginSelection(),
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
      c.sorting ? tr('调整歌单顺序') : tr('已选 {0} 个歌单', [c.selectedIds.length]),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: MiuixTheme.of(context).textStyles.title3,
    );
    final actions = <Widget>[
      if (c.sorting)
        MiuixTextButton(tr('取消'), onPressed: c.busy ? null : c.cancel)
      else
        MiuixTextButton(
          tr(
            ids.isNotEmpty && c.selectedIds.length == ids.length
                ? '取消全选'
                : '全选',
          ),
          onPressed: c.busy ? null : () => c.selectAll(ids),
        ),
      MiuixTextButton(
        tr('完成'),
        onPressed: c.busy
            ? null
            : c.sorting
            ? onSaveOrder
            : c.cancel,
      ),
      if (c.selecting)
        BakaMenu<String>(
          tooltip: tr('更多'),
          enabled: !c.busy,
          items: [
            BakaMenuItem(
              'delete',
              tr('删除所选歌单'),
              icon: Icons.delete_outline,
              destructive: true,
              enabled: c.selectedIds.isNotEmpty,
            ),
          ],
          onSelected: (_) => onDelete(),
        ),
      if (c.busy)
        const SizedBox.square(
          dimension: 20,
          child: MiuixCircularProgressIndicator(),
        ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) =>
          constraints.maxWidth <
              360 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.5)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                title,
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 4,
                  runSpacing: 4,
                  children: actions,
                ),
              ],
            )
          : Row(
              children: [
                Expanded(child: title),
                ...actions,
              ],
            ),
    );
  }
}

class LibraryPlaylistSelectionControl extends StatelessWidget {
  const LibraryPlaylistSelectionControl({
    super.key,
    required this.controller,
    required this.id,
  });
  final LibraryPlaylistManagementController controller;
  final String id;
  @override
  Widget build(BuildContext context) => MiuixCheckbox(
    value: controller.selectedIds.contains(id),
    onChanged: controller.busy ? null : (_) => controller.toggle(id),
  );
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
