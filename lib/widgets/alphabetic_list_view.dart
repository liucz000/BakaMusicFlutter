import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:scroll_to_index/scroll_to_index.dart';

import '../rust/collection_order.dart';
import 'alphabetic_rail.dart';

/// One lazy list for named categories; compact category models only.
class AlphabeticListView<T> extends StatefulWidget {
  const AlphabeticListView({
    super.key,
    required this.items,
    required this.label,
    required this.itemBuilder,
    this.header,
    this.footer,
    this.padding = EdgeInsets.zero,
    this.preserveOrder = false,
  });
  final List<T> items;
  final String Function(T) label;
  final Widget Function(BuildContext, T) itemBuilder;
  final Widget? header, footer;
  final EdgeInsets padding;
  final bool preserveOrder;
  @override
  State<AlphabeticListView<T>> createState() => _AlphabeticListViewState<T>();
}

class _AlphabeticListViewState<T> extends State<AlphabeticListView<T>> {
  final _scroll = AutoScrollController(suggestedRowHeight: 90);
  List<String> _labels = [];
  List<int>? _indices;
  Map<String, int> _sections = {};
  int _generation = 0;
  late bool _enabled = !widget.preserveOrder;
  @override
  void initState() {
    super.initState();
    _order();
  }

  @override
  void didUpdateWidget(AlphabeticListView<T> old) {
    super.didUpdateWidget(old);
    _order();
  }

  Future<void> _order() async {
    final labels = widget.items.map(widget.label).toList();
    if (listEquals(labels, _labels)) return;
    _labels = labels;
    _indices = null;
    _sections = {};
    final generation = ++_generation;
    try {
      final result = await NativeCollectionOrder.alphabetic(labels);
      if (mounted && generation == _generation) {
        setState(() {
          _indices = result.indices;
          _sections = result.sections;
        });
      }
    } catch (_) {
      /* An unavailable index does not replace the list. */
    }
  }

  @override
  void dispose() {
    _generation++;
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final headerCount = widget.header == null ? 0 : 1;
    return AlphabeticRail(
      sections: _enabled ? _sections : const {},
      top: widget.padding.top + 8,
      bottom: widget.padding.bottom + 8,
      onEnable: _enabled || widget.items.isEmpty
          ? null
          : () => setState(() => _enabled = true),
      onSelect: (index) => _scroll.scrollToIndex(
        index + headerCount,
        preferPosition: AutoScrollPosition.begin,
      ),
      child: ListView.builder(
        controller: _scroll,
        padding: widget.padding,
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount:
            headerCount + widget.items.length + (widget.footer == null ? 0 : 1),
        itemBuilder: (context, index) {
          if (headerCount == 1 && index == 0) return widget.header!;
          final item = index - headerCount;
          if (item == widget.items.length) return widget.footer!;
          final actual = _enabled && _indices != null ? _indices![item] : item;
          return AutoScrollTag(
            key: ValueKey(item),
            controller: _scroll,
            index: index,
            child: widget.itemBuilder(context, widget.items[actual]),
          );
        },
      ),
    );
  }
}
