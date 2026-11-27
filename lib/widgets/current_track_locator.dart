import 'package:baka_music/l10n/app_locale.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:scroll_to_index/scroll_to_index.dart';

import '../data/model/models.dart';

/// Shared locator for lazy song lists, including variable-height rows.
class CurrentTrackLocator extends StatefulWidget {
  const CurrentTrackLocator({
    super.key,
    required this.controller,
    required this.tracks,
    required this.child,
    this.currentTrack,
    this.currentIndex,
    this.bottom = 16,
    this.buttonStyle,
  });

  final AutoScrollController controller;
  final List<Track> tracks;
  final Widget child;
  final ValueListenable<Track?>? currentTrack;
  // Queue entries can repeat; the queue's actual index takes precedence.
  final int? currentIndex;
  final double bottom;
  final ButtonStyle? buttonStyle;

  @override
  State<CurrentTrackLocator> createState() => _CurrentTrackLocatorState();
}

class _CurrentTrackLocatorState extends State<CurrentTrackLocator> {
  Timer? _hideTimer;
  bool _visible = false, _locating = false, _hovered = false, _focused = false;
  (String, Object?)? _lookupIdentity;
  int _lookupIndex = -1;

  @override
  void initState() {
    super.initState();
    widget.currentTrack?.addListener(_currentChanged);
  }

  @override
  void didUpdateWidget(covariant CurrentTrackLocator oldWidget) {
    super.didUpdateWidget(oldWidget);
    _lookupIdentity = null;
    if (oldWidget.currentTrack != widget.currentTrack) {
      oldWidget.currentTrack?.removeListener(_currentChanged);
      widget.currentTrack?.addListener(_currentChanged);
    }
    _currentChanged();
  }

  void _currentChanged() {
    if (_index(widget.currentTrack?.value) >= 0) return;
    _hideTimer?.cancel();
    setState(() {
      _visible = false;
      _hovered = false;
      _focused = false;
    });
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    if (_hovered || _focused || _locating) return;
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _visible = false);
    });
  }

  int _index(Track? current) {
    if (current == null) return -1;
    final index = widget.currentIndex;
    if (index != null) {
      return index >= 0 && index < widget.tracks.length ? index : -1;
    }
    final identity = (current.providerId, current.id);
    if (_lookupIdentity == identity) return _lookupIndex;
    _lookupIdentity = identity;
    return _lookupIndex = widget.tracks.indexWhere(
      (track) =>
          track.providerId == current.providerId && track.id == current.id,
    );
  }

  Future<void> _locate() async {
    final index = _index(widget.currentTrack?.value);
    if (index < 0 || _locating || !widget.controller.hasClients) return;
    _hideTimer?.cancel();
    setState(() => _locating = true);
    try {
      await widget.controller.scrollToIndex(
        math.max(index - 2, 0),
        preferPosition: AutoScrollPosition.begin,
        duration: const Duration(milliseconds: 300),
      );
      // On a small viewport, two preceding rows may fill the screen.
      if (mounted && widget.controller.hasClients) {
        await widget.controller.scrollToIndex(
          index,
          duration: const Duration(milliseconds: 180),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _locating = false;
          _visible = false;
          _hovered = false;
          _focused = false;
        });
      }
    }
  }

  @override
  void dispose() {
    widget.currentTrack?.removeListener(_currentChanged);
    _hideTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return widget.currentTrack == null
        ? widget.child
        : ValueListenableBuilder<Track?>(
            valueListenable: widget.currentTrack!,
            builder: (context, current, _) =>
                NotificationListener<ScrollNotification>(
                  onNotification: (notification) {
                    if (notification.depth == 0 &&
                        notification is ScrollUpdateNotification &&
                        _index(current) >= 0 &&
                        !_locating) {
                      if (!_visible) setState(() => _visible = true);
                      _scheduleHide();
                    }
                    return false;
                  },
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      widget.child,
                      if (_visible && _index(current) >= 0)
                        Positioned(
                          right: 16 + MediaQuery.paddingOf(context).right,
                          bottom:
                              widget.bottom +
                              MediaQuery.paddingOf(context).bottom,
                          child: MouseRegion(
                            onEnter: (_) {
                              _hovered = true;
                              _hideTimer?.cancel();
                            },
                            onExit: (_) {
                              _hovered = false;
                              _scheduleHide();
                            },
                            child: Focus(
                              onFocusChange: (focused) {
                                _focused = focused;
                                _scheduleHide();
                              },
                              child: IconButton.filledTonal(
                                tooltip: tr("定位当前播放歌曲"),
                                onPressed: _locating ? null : _locate,
                                style:
                                    (widget.buttonStyle ?? const ButtonStyle())
                                        .merge(
                                          IconButton.styleFrom(
                                            minimumSize: const Size(48, 48),
                                            elevation: 3,
                                            shadowColor: Theme.of(context)
                                                .colorScheme
                                                .shadow,
                                          ),
                                        ),
                                icon: const Icon(Icons.my_location_rounded),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
          );
  }
}
