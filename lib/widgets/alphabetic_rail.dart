import 'dart:async';

import '../l10n/strings.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Shared edge navigation. The owner supplies whole-result section positions.
class AlphabeticRail extends StatefulWidget {
  const AlphabeticRail({
    super.key,
    required this.child,
    required this.sections,
    required this.onSelect,
    this.onEnable,
    this.reserveSpace = true,
    this.right = 0,
    this.top = 64,
    this.bottom = 24,
  });
  final Widget child;
  final Map<String, int> sections;
  final ValueChanged<int> onSelect;
  final VoidCallback? onEnable;
  final double top, bottom, right;
  final bool reserveSpace;
  @override
  State<AlphabeticRail> createState() => _AlphabeticRailState();
}

class _AlphabeticRailState extends State<AlphabeticRail> {
  static const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ#';
  String? _active;
  Timer? _dragTimer;
  int? _pendingIndex;

  void _commit() {
    _dragTimer?.cancel();
    final index = _pendingIndex;
    _pendingIndex = null;
    if (index != null) {
      HapticFeedback.selectionClick();
      widget.onSelect(index);
    }
  }

  @override
  void didUpdateWidget(AlphabeticRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.sections, widget.sections)) {
      _dragTimer?.cancel();
      _pendingIndex = null;
      _active = null;
    }
  }

  @override
  void dispose() {
    _dragTimer?.cancel();
    super.dispose();
  }

  void _select(String letters, int i) {
    final letter = letters[i.clamp(0, letters.length - 1)];
    if (_active == letter) return;
    setState(() => _active = letter);
    _dragTimer?.cancel();
    _pendingIndex = widget.sections[letter];
    _dragTimer = Timer(const Duration(milliseconds: 50), _commit);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.sections.isEmpty && widget.onEnable == null) return widget.child;
    final colors = Theme.of(context).colorScheme;
    return Stack(
      fit: StackFit.expand,
      children: [
        Padding(
          padding: EdgeInsets.only(right: widget.reserveSpace ? 30 : 0),
          child: widget.child,
        ),
        if (widget.onEnable != null)
          Positioned(
            right: widget.right,
            top: widget.top,
            child: SizedBox(
              width: 32,
              child: IconButton(
                tooltip: tr('按名称 A–Z 排序'),
                padding: EdgeInsets.zero,
                onPressed: widget.onEnable,
                icon: const Icon(Icons.sort_by_alpha, size: 18),
              ),
            ),
          ),
        if (widget.sections.isNotEmpty)
          Positioned(
            right: widget.right,
            top: widget.top,
            bottom: widget.bottom,
            child: SizedBox(
              width: 30,
              child: LayoutBuilder(
                builder: (context, bounds) {
                  // A short landscape viewport shows populated initials only.
                  // Phone portrait keeps the complete A–Z and # alphabet.
                  final letters = bounds.maxHeight >= alphabet.length * 10
                      ? alphabet
                      : alphabet
                            .split('')
                            .where(widget.sections.containsKey)
                            .join();
                  final cell = bounds.maxHeight / letters.length;
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onVerticalDragDown: (e) =>
                        _select(letters, (e.localPosition.dy / cell).floor()),
                    onVerticalDragStart: (e) =>
                        _select(letters, (e.localPosition.dy / cell).floor()),
                    onVerticalDragUpdate: (e) =>
                        _select(letters, (e.localPosition.dy / cell).floor()),
                    onVerticalDragEnd: (_) {
                      _commit();
                      setState(() => _active = null);
                    },
                    onVerticalDragCancel: () {
                      _dragTimer?.cancel();
                      _pendingIndex = null;
                      setState(() => _active = null);
                    },
                    onTapUp: (e) {
                      final i = (e.localPosition.dy / cell).floor();
                      _pendingIndex = widget
                          .sections[letters[i.clamp(0, letters.length - 1)]];
                      _commit();
                      setState(() => _active = null);
                    },
                    child: Column(
                      children: [
                        for (var i = 0; i < letters.length; i++)
                          Expanded(
                            child: Semantics(
                              button: true,
                              label: tr('定位到 {0}', [letters[i]]),
                              enabled: widget.sections.containsKey(letters[i]),
                              onTap: widget.sections.containsKey(letters[i])
                                  ? () {
                                      widget.onSelect(
                                        widget.sections[letters[i]]!,
                                      );
                                    }
                                  : null,
                              child: Center(
                                child: Text(
                                  letters[i],
                                  textScaler: TextScaler.noScaling,
                                  style: TextStyle(
                                    fontSize: 10,
                                    height: 1,
                                    fontWeight: FontWeight.w600,
                                    color: _active == letters[i]
                                        ? colors.primary
                                        : colors.onSurfaceVariant.withValues(
                                            alpha:
                                                widget.sections.containsKey(
                                                  letters[i],
                                                )
                                                ? .8
                                                : .22,
                                          ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        if (_active != null && widget.sections.containsKey(_active))
          Positioned(
            right: widget.right + 48,
            top: widget.top + 48,
            child: IgnorePointer(
              child: Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(20),
                ),
                alignment: Alignment.center,
                child: Text(
                  _active!,
                  style: TextStyle(
                    fontSize: 32,
                    color: colors.onPrimaryContainer,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
