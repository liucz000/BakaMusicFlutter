import 'package:flutter/material.dart';

import '../data/model/models.dart';
import '../services/library_service.dart';
import '../services/local_artwork_cache.dart';
import '../player/artwork_network.dart';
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

  String? _savedArtwork(Track track) {
    final artwork = track.artwork;
    if (!track.isLocal) return artwork;
    final uri = Uri.tryParse(artwork ?? '');
    return uri != null && isLocalArtworkUri(uri) ? artwork : null;
  }

  @override
  void initState() {
    super.initState();
    _artwork = _read(widget.track);
  }

  @override
  void didUpdateWidget(SavedTrackArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.track.providerId != widget.track.providerId ||
        oldWidget.track.id != widget.track.id ||
        oldWidget.track.raw['assetId'] != widget.track.raw['assetId'] ||
        oldWidget.track.artwork != widget.track.artwork) {
      _artwork = _read(widget.track);
    }
  }

  Future<String?> _read(Track track) async {
    final saved = _savedArtwork(track);
    if (!track.isLocal || saved?.isNotEmpty == true) {
      return saved;
    }
    try {
      final library = await (await LibraryService.open()).localLibraryFor(
        track,
      );
      final id = track.raw['assetId'] as String;
      final asset = await library.asset(id);
      if (asset.trackId != track.id) return null;
      return await LocalArtworkCache.resolve(library, asset);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
    key: ObjectKey(_artwork),
    future: _artwork,
    initialData: _savedArtwork(widget.track),
    builder: (context, snapshot) => TrackArtwork(
      url: snapshot.data,
      size: widget.size,
      radius: widget.radius,
      placeholderLabel: widget.track.album ?? widget.track.title,
    ),
  );
}
