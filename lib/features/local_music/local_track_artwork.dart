import 'package:flutter/material.dart';

import '../../services/local_library_service.dart';
import '../../services/local_artwork_cache.dart';
import '../../widgets/track_artwork.dart';

/// A visible asset owns one read; recycled rows cannot display an old cover.
class LocalTrackArtwork extends StatefulWidget {
  const LocalTrackArtwork({
    super.key,
    required this.library,
    required this.entry,
    this.size = 50,
    this.enabled = true,
  });
  final LocalLibraryService library;
  final LocalMetadataEntry entry;
  final double size;
  final bool enabled;

  @override
  State<LocalTrackArtwork> createState() => _LocalTrackArtworkState();
}

class _LocalTrackArtworkState extends State<LocalTrackArtwork> {
  late Future<String?> _read;

  void _load() {
    _read = widget.enabled && widget.entry.asset.available
        ? LocalArtworkCache.resolve(widget.library, widget.entry.asset)
        : Future.value(null);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(LocalTrackArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.library != widget.library ||
        oldWidget.entry.asset.id != widget.entry.asset.id ||
        oldWidget.entry.asset.metadataRevision !=
            widget.entry.asset.metadataRevision ||
        oldWidget.entry.asset.observation.modifiedMs !=
            widget.entry.asset.observation.modifiedMs ||
        oldWidget.entry.asset.observation.size !=
            widget.entry.asset.observation.size ||
        oldWidget.entry.asset.available != widget.entry.asset.available ||
        oldWidget.enabled != widget.enabled) {
      _load();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
    key: ValueKey((
      widget.library,
      widget.entry.asset.id,
      widget.entry.asset.available,
      widget.enabled,
    )),
    future: _read,
    builder: (context, snapshot) => TrackArtwork(
      url: snapshot.data,
      placeholderLabel:
          widget.entry.metadata?.album ?? widget.entry.metadata?.title,
      size: widget.size,
    ),
  );
}
