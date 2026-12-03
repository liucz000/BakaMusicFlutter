import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../l10n/app_locale.dart';

/// Shared home-style refresh feedback for Miuix browsing pages.
///
/// Keep the child's scroll physics always scrollable for short or empty lists.
/// [contentPadding] positions feedback below the surrounding shell's header;
/// the child remains responsible for its own content padding.
class BakaPullToRefresh extends StatefulWidget {
  const BakaPullToRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
    this.contentPadding = EdgeInsets.zero,
    this.isRefreshing = false,
  });

  final Future<void> Function() onRefresh;
  final Widget child;
  final EdgeInsets contentPadding;

  /// Optional page-owned loading state, including loads started outside a pull.
  final bool isRefreshing;

  @override
  State<BakaPullToRefresh> createState() => _BakaPullToRefreshState();
}

class _BakaPullToRefreshState extends State<BakaPullToRefresh> {
  bool _pending = false;

  Future<void> _refresh() async {
    if (_pending || widget.isRefreshing) return;
    setState(() => _pending = true);
    try {
      await widget.onRefresh();
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return MiuixPullToRefresh(
      isRefreshing: _pending || widget.isRefreshing,
      onRefresh: _refresh,
      contentPadding: widget.contentPadding,
      refreshTexts: [tr('下拉刷新'), tr('松开刷新'), tr('正在刷新'), tr('刷新结束')],
      child: widget.child,
    );
  }
}
