import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../player/player_navigation.dart';
import '../player/artwork_network.dart';
import '../data/model/models.dart';
import '../services/player_service.dart';
import 'playback_progress.dart';
import 'track_artwork.dart';

class FloatingPlayer extends StatelessWidget {
  const FloatingPlayer({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: PlayerService.instance.currentTrack,
    builder: (context, track, _) {
      if (track == null) return const SizedBox.shrink();
      final colors = MiuixTheme.of(context).colors;
      return DraggablePlayerAnchor(
        onTap: () => openPlayerPage(context),
        label: track.title,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: colors.surfaceContainer,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: .16),
                blurRadius: 16,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              ValueListenableBuilder<bool>(
                valueListenable: PlayerService.instance.localArtworkPending,
                builder: (context, pending, _) =>
                    _FloatingPlayerArtwork(track: track, pending: pending),
              ),
              const Positioned.fill(
                child: Padding(
                  padding: EdgeInsets.all(2),
                  child: PlaybackProgress(circular: true),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _FloatingPlayerArtwork extends StatefulWidget {
  const _FloatingPlayerArtwork({required this.track, required this.pending});
  final Track track;
  final bool pending;
  @override
  State<_FloatingPlayerArtwork> createState() => _FloatingPlayerArtworkState();
}

class _FloatingPlayerArtworkState extends State<_FloatingPlayerArtwork> {
  String? _artwork;
  @override
  void initState() {
    super.initState();
    _artwork = artworkUrlForTrack(widget.track);
  }

  @override
  void didUpdateWidget(_FloatingPlayerArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    final artwork = artworkUrlForTrack(widget.track);
    if (artwork == null &&
        widget.pending &&
        widget.track.isLocal &&
        oldWidget.track.isLocal) {
      return;
    }
    _artwork = artwork;
  }

  @override
  Widget build(BuildContext context) =>
      TrackArtwork(url: _artwork, size: 52, radius: 26);
}

/// Position is persisted in available-space units across routes and restarts.
class DraggablePlayerAnchor extends StatefulWidget {
  const DraggablePlayerAnchor({
    super.key,
    required this.child,
    required this.onTap,
    required this.label,
  });

  final Widget child;
  final VoidCallback onTap;
  final String label;

  @override
  State<DraggablePlayerAnchor> createState() => _DraggablePlayerAnchorState();
}

class _DraggablePlayerAnchorState extends State<DraggablePlayerAnchor> {
  static Offset _sessionPosition = const Offset(1, 1);
  static int _positionRevision = 0;
  static const _positionKey = 'player.floating.position.v1';
  static const double _size = 64;

  @override
  void initState() {
    super.initState();
    _restorePosition();
  }

  Future<void> _restorePosition() async {
    final revision = _positionRevision;
    try {
      final preferences = await SharedPreferences.getInstance();
      final saved = preferences.getStringList(_positionKey);
      if (!mounted || revision != _positionRevision || saved?.length != 2) {
        return;
      }
      final x = double.tryParse(saved![0]);
      final y = double.tryParse(saved[1]);
      if (x == null || y == null || !x.isFinite || !y.isFinite) return;
      setState(() {
        _sessionPosition = Offset(x.clamp(0.0, 1.0), y.clamp(0.0, 1.0));
      });
    } catch (error) {
      debugPrint('Unable to restore floating player position: $error');
    }
  }

  Future<void> _savePosition() async {
    final position = _sessionPosition;
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setStringList(_positionKey, [
        position.dx.toString(),
        position.dy.toString(),
      ]);
    } catch (error) {
      debugPrint('Unable to save floating player position: $error');
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    minimum: const EdgeInsets.all(16),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - _size).clamp(
          0.0,
          double.infinity,
        );
        final height = (constraints.maxHeight - _size).clamp(
          0.0,
          double.infinity,
        );
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: width * _sessionPosition.dx,
              top: height * _sessionPosition.dy,
              width: _size,
              height: _size,
              child: Semantics(
                button: true,
                label: widget.label,
                child: Tooltip(
                  message: widget.label,
                  child: MiuixPressable(
                    onPressed: widget.onTap,
                    borderRadius: BorderRadius.circular(_size / 2),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanStart: (_) => _positionRevision++,
                      onPanEnd: (_) => _savePosition(),
                      onPanCancel: _savePosition,
                      onPanUpdate: (details) => setState(() {
                        _sessionPosition = Offset(
                          width == 0
                              ? 0
                              : (_sessionPosition.dx + details.delta.dx / width)
                                    .clamp(0.0, 1.0),
                          height == 0
                              ? 0
                              : (_sessionPosition.dy +
                                        details.delta.dy / height)
                                    .clamp(0.0, 1.0),
                        );
                      }),
                      child: widget.child,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}
