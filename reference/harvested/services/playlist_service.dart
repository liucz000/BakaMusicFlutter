import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../models/playlist.dart';
import '../models/track.dart';

/// Local playlist management backed by a single Hive box.
///
/// Storage layout (box name: `baka_playlists`):
///   - key `metas` → `List<Map>` with id/name/coverUrl/creator/trackCount/playCount
///   - key `tracks_{id}` → `List<Map>` of track maps
///
/// Keeping metas and tracks separate avoids rewriting whole track lists
/// when metadata changes.
class PlaylistService extends ChangeNotifier {
  PlaylistService._();
  static final instance = PlaylistService._();

  static const _boxName = 'baka_playlists';
  static const _kMetas = 'metas';
  static const _favouritesId = 'favourites';

  Box? _box;
  final List<Playlist> _playlists = [];

  List<Playlist> get playlists => List.unmodifiable(_playlists);

  Future<Box> _openBox() async {
    if (_box != null && _box!.isOpen) return _box!;
    _box = Hive.isBoxOpen(_boxName)
        ? Hive.box(_boxName)
        : await Hive.openBox(_boxName);
    return _box!;
  }

  /// Call once at app startup (after Hive.initFlutter).
  Future<void> load() async {
    final box = await _openBox();
    final raw = box.get(_kMetas);
    _playlists
      ..clear()
      ..addAll((raw is List ? raw : const [])
          .whereType<Map>()
          .map((m) => Playlist.fromMap(m)));

    // Ensure default Favourites playlist exists
    if (!_playlists.any((p) => p.id == _favouritesId)) {
      _playlists.insert(
        0,
        const Playlist(
          id: _favouritesId,
          name: '我喜欢的音乐',
          trackCount: 0,
        ),
      );
      await _persistMetas();
    }

    notifyListeners();
  }

  Future<void> _persistMetas() async {
    final box = await _openBox();
    await box.put(
      _kMetas,
      _playlists.map((p) => p.toMap()..remove('tracks')).toList(),
    );
  }

  String _tracksKey(String id) => 'tracks_$id';

  Future<List<Track>> getTracks(String playlistId) async {
    final box = await _openBox();
    final raw = box.get(_tracksKey(playlistId));
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((m) => Track.fromMap(m)).toList();
  }

  Future<Playlist> createPlaylist(String name, {String? coverUrl}) async {
    final id = DateTime.now().millisecondsSinceEpoch.toString();
    final pl = Playlist(
      id: id,
      name: name,
      coverUrl: coverUrl,
      trackCount: 0,
    );
    _playlists.add(pl);
    await _persistMetas();
    notifyListeners();
    return pl;
  }

  Future<void> deletePlaylist(String id) async {
    if (id == _favouritesId) return; // Favourites is always present
    _playlists.removeWhere((p) => p.id == id);
    final box = await _openBox();
    await box.delete(_tracksKey(id));
    await _persistMetas();
    notifyListeners();
  }

  Future<void> renamePlaylist(String id, String newName) async {
    final idx = _playlists.indexWhere((p) => p.id == id);
    if (idx == -1) return;
    _playlists[idx] = _playlists[idx].copyWith(name: newName);
    await _persistMetas();
    notifyListeners();
  }

  Future<void> addTrack(String playlistId, Track track) async {
    final box = await _openBox();
    final current = await getTracks(playlistId);
    if (current.contains(track)) return;
    final next = [...current, track];
    await box.put(
      _tracksKey(playlistId),
      next.map((t) => t.toMap()).toList(),
    );
    _updateTrackCount(playlistId, next.length);
    await _persistMetas();
    notifyListeners();
  }

  Future<void> removeTrack(String playlistId, Track track) async {
    final box = await _openBox();
    final current = await getTracks(playlistId);
    final next = current.where((t) => t != track).toList();
    await box.put(
      _tracksKey(playlistId),
      next.map((t) => t.toMap()).toList(),
    );
    _updateTrackCount(playlistId, next.length);
    await _persistMetas();
    notifyListeners();
  }

  /// Toggle Track in the default Favourites playlist.
  Future<bool> toggleFavourite(Track track) async {
    final tracks = await getTracks(_favouritesId);
    final exists = tracks.contains(track);
    if (exists) {
      await removeTrack(_favouritesId, track);
    } else {
      await addTrack(_favouritesId, track);
    }
    return !exists;
  }

  Future<bool> isFavourite(Track track) async {
    final tracks = await getTracks(_favouritesId);
    return tracks.contains(track);
  }

  void _updateTrackCount(String id, int count) {
    final idx = _playlists.indexWhere((p) => p.id == id);
    if (idx == -1) return;
    final old = _playlists[idx];
    _playlists[idx] = Playlist(
      id: old.id,
      name: old.name,
      coverUrl: old.coverUrl,
      creator: old.creator,
      trackCount: count,
      playCount: old.playCount,
    );
  }
}
