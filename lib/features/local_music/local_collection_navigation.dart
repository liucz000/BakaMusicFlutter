import 'package:flutter/material.dart';

import '../../data/model/models.dart';
import '../../player/collection_cover.dart';
import '../../services/local_artwork_cache.dart';
import '../../services/local_library_service.dart';
import '../../ui/adaptive/adaptive_page_route.dart';
import 'local_track_list.dart';

Future<String?> prepareLocalCollectionArtwork(
  BuildContext context,
  LocalLibraryService library,
  Future<List<LocalMetadataEntry>> Function() loadFirst,
) async {
  try {
    final members = await loadFirst();
    if (!context.mounted || members.isEmpty || !members.first.asset.available) {
      return null;
    }
    final artwork = await LocalArtworkCache.resolve(
      library,
      members.first.asset,
    );
    if (context.mounted && artwork != null) {
      await warmCollectionCover(context, artwork);
    }
    return artwork;
  } catch (_) {
    return null;
  }
}

Future<void> openLocalTrackCollection(
  BuildContext context, {
  required LocalLibraryService library,
  required String? source,
  required Future<void> Function(Track) onPlay,
  required Future<void> Function(List<Track>, {int startIndex})? onPlayQueue,
  required bool Function() isCurrent,
  LocalAlbumGroup? album,
  String? artist,
  LocalFolder? folder,
  required int? detailCount,
  int revision = 0,
}) async {
  final route = ModalRoute.of(context);
  final artwork = await prepareLocalCollectionArtwork(context, library, () {
    if (source == null) return library.allFavoritesPage(limit: 1);
    if (album != null) {
      return library.albumGroupTracks(source, album.key, limit: 1);
    }
    if (artist != null) return library.artistTracks(source, artist, limit: 1);
    return library.folderTracks(source, folder!.directoryId, limit: 1);
  });
  if (!context.mounted ||
      !isCurrent() ||
      route?.isCurrent == false ||
      !TickerMode.valuesOf(context).enabled) {
    return;
  }
  await Navigator.of(context).push<void>(
    AdaptivePageRoute<void>(
      builder: (_) => LocalTrackList(
        library: library,
        source: source,
        album: album,
        artist: artist,
        folder: folder,
        onPlay: onPlay,
        onPlayQueue: onPlayQueue,
        collectionDetail: true,
        detailCount: detailCount,
        initialArtwork: artwork,
        revision: revision,
      ),
    ),
  );
}
