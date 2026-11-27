import '../../data/model/models.dart';
import '../../rust/search_text.dart';

String _searchableText(Track track) =>
    '${track.title} ${track.artists.join(' ')} ${track.album ?? ''}';

bool collectionTrackMatches(Track track, String query) =>
    query.isEmpty ||
    NativeSearchText.fold(_searchableText(track))
        .contains(NativeSearchText.fold(query));

class CollectionTrackFilter {
  CollectionTrackFilter({String Function(String)? foldText})
    : _foldText = foldText ?? NativeSearchText.fold;

  final String Function(String) _foldText;
  Map<String, String> _folded = {};

  List<Track> filter(List<Track> tracks, String query) =>
      _matches(tracks, query, (index) => tracks[index]);

  List<int> matchingIndices(List<Track> tracks, String query) =>
      _matches(tracks, query, (index) => index);

  List<T> _matches<T>(
    List<Track> tracks,
    String query,
    T Function(int) resultAt,
  ) {
    if (query.isEmpty) {
      _folded.clear();
      return List<T>.generate(tracks.length, resultAt);
    }
    final needle = _foldText(query);
    final previous = _folded;
    final retained = <String, String>{};
    final matches = <T>[];
    for (var index = 0; index < tracks.length; index++) {
      final track = tracks[index];
      final text = _searchableText(track);
      final folded = text.length <= 4096
          ? retained.putIfAbsent(text, () => previous[text] ?? _foldText(text))
          : _foldText(text);
      if (folded.contains(needle)) matches.add(resultAt(index));
    }
    _folded = retained;
    return matches;
  }
}

class CollectionTrackViewSnapshot<T> {
  const CollectionTrackViewSnapshot({
    required this.entries,
    required this.tracks,
    required this.visibleEntries,
    required this.visibleTracks,
  });

  final List<T> entries;
  final List<Track> tracks;
  final List<T> visibleEntries;
  final List<Track> visibleTracks;
}

/// Materializes and filters a collection only when its complete inputs change.
/// Advance [revision] for all member changes; a new order may retain the same
/// immutable entries and revision so their already-materialized tracks survive.
class CollectionTrackView<T> {
  CollectionTrackView({
    required this.materialize,
    CollectionTrackFilter? filter,
  }) : _filter = filter ?? CollectionTrackFilter();

  final Track Function(T entry) materialize;
  final CollectionTrackFilter _filter;

  List<T>? _entries;
  Object? _revision;
  String? _locale;
  String? _query;
  List<Track> _tracks = const [];
  List<T> _visibleEntries = const [];
  List<Track> _visibleTracks = const [];
  CollectionTrackViewSnapshot<T>? _snapshot;

  CollectionTrackViewSnapshot<T> update({
    required List<T> entries,
    required Object revision,
    required String locale,
    required String query,
  }) {
    if (!identical(_entries, entries) ||
        _revision != revision ||
        _locale != locale) {
      final previousTracks = Map<T, Track>.identity();
      if (_revision == revision && _locale == locale) {
        for (var index = 0; index < (_entries?.length ?? 0); index++) {
          previousTracks[_entries![index]] = _tracks[index];
        }
      }
      _entries = entries;
      _revision = revision;
      _locale = locale;
      _tracks = List<Track>.unmodifiable([
        for (final entry in entries)
          previousTracks[entry] ?? materialize(entry),
      ]);
      _query = null;
      _snapshot = null;
    }
    if (_query != query) {
      if (query.isEmpty) {
        _filter.matchingIndices(const [], '');
        _visibleEntries = entries;
        _visibleTracks = _tracks;
      } else {
        final indices = _filter.matchingIndices(_tracks, query);
        _visibleEntries = List<T>.unmodifiable([
          for (final index in indices) entries[index],
        ]);
        _visibleTracks = List<Track>.unmodifiable([
          for (final index in indices) _tracks[index],
        ]);
      }
      _query = query;
      _snapshot = CollectionTrackViewSnapshot<T>(
        entries: _entries!,
        tracks: _tracks,
        visibleEntries: _visibleEntries,
        visibleTracks: _visibleTracks,
      );
    }
    return _snapshot!;
  }
}
