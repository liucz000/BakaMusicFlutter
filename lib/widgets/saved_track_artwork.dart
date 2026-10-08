import 'package:flutter/material.dart';

import '../data/model/models.dart';
import '../services/library_service.dart';
import 'track_artwork.dart';

/// Resolve old local history/queue records by their original asset identity.
/// A missing or unavailable original keeps the usual shared placeholder.
class SavedTrackArtwork extends StatefulWidget {
  const SavedTrackArtwork({
    super.key,
    required this.track,
    this.size = 48,
    this.radius = 12,
  });
  final Track track;
  final double size, radius;
  @override
  State<SavedTrackArtwork> createState() => _SavedTrackArtworkState();
}

class _SavedTrackArtworkState extends State<SavedTrackArtwork> {
  late Future<String?> _artwork;
  @override
  void initState() {
    super.initState();
    _artwork = _read(widget.track);
  }

  @override
  void didUpdateWidget(SavedTrackArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.track.platform != widget.track.platform ||
        oldWidget.track.id != widget.track.id ||
        oldWidget.track.raw['assetId'] != widget.track.raw['assetId'] ||
        oldWidget.track.artwork != widget.track.artwork) {
      _artwork = _read(widget.track);
    }
  }

  Future<String?> _read(Track track) async {
    if (!track.isLocal || track.artwork?.isNotEmpty == true) {
      return track.artwork;
    }
    try {
      final library = await (await LibraryService.open()).localLibraryFor(
        track,
      );
      final id = track.raw['assetId'] as String;
      final asset = await library.asset(id);
      if (asset.trackId != track.id) return null;
      return await library.resolveArtwork(id);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
    key: ObjectKey(_artwork),
    future: _artwork,
    initialData: widget.track.artwork,
    builder: (context, snapshot) => TrackArtwork(
      url: snapshot.data,
      size: widget.size,
      radius: widget.radius,
      placeholderLabel: widget.track.album ?? widget.track.title,
    ),
  );
}
