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

  List<Track> filter(List<Track> tracks, String query) {
    if (query.isEmpty) {
      _folded.clear();
      return List.of(tracks);
    }
    final needle = _foldText(query);
    final previous = _folded;
    final retained = <String, String>{};
    final matches = <Track>[];
    for (final track in tracks) {
      final text = _searchableText(track);
      final folded = text.length <= 4096
          ? retained.putIfAbsent(text, () => previous[text] ?? _foldText(text))
          : _foldText(text);
      if (folded.contains(needle)) matches.add(track);
    }
    _folded = retained;
    return matches;
  }
}
