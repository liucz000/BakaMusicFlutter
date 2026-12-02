import 'package:baka_music/l10n/app_locale.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:scroll_to_index/scroll_to_index.dart';

import '../data/model/models.dart';

/// Collection rows share the current item and the locator's brief arrival cue.
/// Identity stays source-specific and preserves the ID's original type.
class CurrentTrackPresentation extends InheritedWidget {
  const CurrentTrackPresentation({
    super.key,
    required this.currentTrack,
    this.locatedTrack,
    required super.child,
  });

  final Track? currentTrack, locatedTrack;

  static CurrentTrackPresentation? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CurrentTrackPresentation>();

  static (String, Object?)? _identity(Track? track) =>
      track == null ? null : (track.providerId, track.id);

  bool isCurrent(Track track) => _identity(currentTrack) == _identity(track);

  bool isLocated(Track track) =>
      isCurrent(track) && _identity(locatedTrack) == _identity(track);

  @override
  bool updateShouldNotify(CurrentTrackPresentation oldWidget) =>
      _identity(currentTrack) != _identity(oldWidget.currentTrack) ||
      _identity(locatedTrack) != _identity(oldWidget.locatedTrack);
}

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
    this.highlightCurrentTrack = false,
  });

  final AutoScrollController controller;
  final List<Track> tracks;
  final Widget child;
  final ValueListenable<Track?>? currentTrack;
  // Queue entries can repeat; the queue's actual index takes precedence.
  final int? currentIndex;
  final double bottom;
  final ButtonStyle? buttonStyle;
  final bool highlightCurrentTrack;

  @override
  State<CurrentTrackLocator> createState() => _CurrentTrackLocatorState();
}

class _CurrentTrackLocatorState extends State<CurrentTrackLocator> {
  Timer? _hideTimer;
  Timer? _arrivalTimer;
  Track? _locatedTrack;
  (String, Object?)? _currentIdentity;
  int _locateEpoch = 0;
  bool _ownerActive = true;
  bool _visible = false, _locating = false, _hovered = false, _focused = false;
  (String, Object?)? _lookupIdentity;
  int _lookupIndex = -1;

  @override
  void initState() {
    super.initState();
    _currentIdentity = CurrentTrackPresentation._identity(
      widget.currentTrack?.value,
    );
    widget.currentTrack?.addListener(_currentChanged);
  }

  void _retireArrival() {
    _locateEpoch++;
    _arrivalTimer?.cancel();
    _locatedTrack = null;
    _locating = false;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ownerActive =
        TickerMode.valuesOf(context).enabled &&
        ModalRoute.of(context)?.isCurrent != false;
    if (!_ownerActive) {
      _retireArrival();
      _hideTimer?.cancel();
      _visible = false;
      _hovered = false;
      _focused = false;
    }
  }

  @override
  void didUpdateWidget(covariant CurrentTrackLocator oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previousIndex = oldWidget.currentIndex ?? _lookupIndex;
    _lookupIdentity = null;
    // Lazy metadata hydration can recreate the list without moving the target.
    // Retire only when its position changes, rather than cancelling our own
    // scroll as newly visible rows finish loading.
    final targetMoved = _index(widget.currentTrack?.value) != previousIndex;
    if (targetMoved ||
        oldWidget.currentIndex != widget.currentIndex ||
        oldWidget.controller != widget.controller ||
        oldWidget.currentTrack != widget.currentTrack ||
        oldWidget.highlightCurrentTrack != widget.highlightCurrentTrack) {
      _retireArrival();
    }
    if (oldWidget.currentTrack != widget.currentTrack) {
      oldWidget.currentTrack?.removeListener(_currentChanged);
      widget.currentTrack?.addListener(_currentChanged);
    }
    _currentChanged();
  }

  void _currentChanged() {
    setState(() {
      final identity = CurrentTrackPresentation._identity(
        widget.currentTrack?.value,
      );
      if (_currentIdentity != identity) {
        _currentIdentity = identity;
        _retireArrival();
      }
      if (_index(widget.currentTrack?.value) < 0) {
        _retireArrival();
        _hideTimer?.cancel();
        _visible = false;
        _hovered = false;
        _focused = false;
      }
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
    final current = widget.currentTrack?.value;
    final index = _index(current);
    if (current == null ||
        index < 0 ||
        _locating ||
        !_ownerActive ||
        !widget.controller.hasClients) {
      return;
    }
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    _hideTimer?.cancel();
    setState(() {
      _retireArrival();
      _locating = true;
    });
    final epoch = _locateEpoch;
    bool stillCurrent() =>
        mounted &&
        epoch == _locateEpoch &&
        _ownerActive &&
        widget.controller.hasClients &&
        CurrentTrackPresentation._identity(widget.currentTrack?.value) ==
            CurrentTrackPresentation._identity(current) &&
        _index(widget.currentTrack?.value) == index;
    try {
      await widget.controller.scrollToIndex(
        math.max(index - 2, 0),
        preferPosition: AutoScrollPosition.begin,
        duration: Duration(milliseconds: reducedMotion ? 1 : 300),
      );
      // On a small viewport, two preceding rows may fill the screen.
      if (stillCurrent()) {
        await widget.controller.scrollToIndex(
          index,
          duration: Duration(milliseconds: reducedMotion ? 1 : 180),
        );
      }
      if (stillCurrent() && widget.highlightCurrentTrack) {
        setState(() => _locatedTrack = current);
        _arrivalTimer = Timer(const Duration(milliseconds: 650), () {
          if (mounted && epoch == _locateEpoch) {
            setState(() => _locatedTrack = null);
          }
        });
      }
    } finally {
      if (mounted && epoch == _locateEpoch) {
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
    _arrivalTimer?.cancel();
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
                      if (widget.highlightCurrentTrack)
                        CurrentTrackPresentation(
                          currentTrack: current,
                          locatedTrack: _locatedTrack,
                          child: widget.child,
                        )
                      else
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
