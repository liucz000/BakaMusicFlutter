import '../../services/local_library_service.dart';

/// Page-owned presentation snapshot. Replace [items] for any catalog mutation;
/// [presentation] must include every input used by [titleOf], including language.
/// Only the current view is retained, bounded by the native catalog admission.
class LocalCatalogView {
  List<LocalCollectionSummary>? _items;
  String? _query;
  Object? _presentation;
  LocalCatalogSnapshot? _snapshot;

  LocalCatalogSnapshot update({
    required List<LocalCollectionSummary> items,
    required String query,
    required Object presentation,
    required String Function(LocalCollectionSummary) titleOf,
  }) {
    if (identical(items, _items) &&
        query == _query &&
        presentation == _presentation) {
      return _snapshot!;
    }

    final visible = <LocalCollectionSummary>[];
    final positions = <(String, String), int>{};
    var hasAlbumArtists = false;
    var hasDirectory = false;
    var hasUnavailable = false;
    for (final item in items) {
      if (query.isNotEmpty &&
          !titleOf(item).toLowerCase().contains(query) &&
          !(item.album?.displayAlbumArtists
                  .join(' ')
                  .toLowerCase()
                  .contains(query) ??
              false)) {
        continue;
      }
      // Match indexWhere's first occurrence, including cross-source identities.
      positions.putIfAbsent((item.sourceId, item.key), () => visible.length);
      visible.add(item);
      hasAlbumArtists |= item.album?.displayAlbumArtists.isNotEmpty ?? false;
      hasDirectory |= item.relativeDirectory.isNotEmpty;
      hasUnavailable |= item.availability != 'available';
    }
    _items = items;
    _query = query;
    _presentation = presentation;
    return _snapshot = LocalCatalogSnapshot._(
      List.unmodifiable(visible),
      positions,
      hasAlbumArtists,
      hasDirectory,
      hasUnavailable,
    );
  }
}

class LocalCatalogSnapshot {
  LocalCatalogSnapshot._(
    this.items,
    this._positions,
    this.hasAlbumArtists,
    this.hasDirectory,
    this.hasUnavailable,
  );

  final List<LocalCollectionSummary> items;
  final Map<(String, String), int> _positions;
  final bool hasAlbumArtists, hasDirectory, hasUnavailable;

  int? indexOf((String, String) identity) => _positions[identity];
}
