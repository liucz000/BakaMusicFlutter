import 'package:flutter/material.dart';

import '../../services/local_library_service.dart';
import '../../services/local_artwork_cache.dart';
import '../../widgets/track_artwork.dart';

class LocalCollectionArtwork extends StatefulWidget {
  const LocalCollectionArtwork({
    super.key,
    required this.library,
    required this.identity,
    required this.loadFirst,
    required this.label,
    this.icon = Icons.album_rounded,
    this.size = 50,
  });
  final LocalLibraryService library;
  final Object identity;
  final Future<List<LocalMetadataEntry>> Function() loadFirst;
  final String label;
  final IconData icon;
  final double size;
  @override
  State<LocalCollectionArtwork> createState() => _LocalCollectionArtworkState();
}

class _LocalCollectionArtworkState extends State<LocalCollectionArtwork> {
  late Future<String?> _cover;
  void _load() {
    final library = widget.library;
    final loadFirst = widget.loadFirst;
    _cover = Future<String?>.sync(() async {
      final rows = await loadFirst();
      if (rows.isEmpty || !rows.first.asset.available) return null;
      return LocalArtworkCache.resolve(library, rows.first.asset);
    }).catchError((Object _) => null);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(LocalCollectionArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.library != widget.library ||
        oldWidget.identity != widget.identity) {
      _load();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
    key: ObjectKey(_cover),
    future: _cover,
    builder: (context, cover) => TrackArtwork(
      url: cover.data,
      placeholderLabel: widget.label,
      placeholderIcon: widget.icon,
      size: widget.size,
    ),
  );
}
