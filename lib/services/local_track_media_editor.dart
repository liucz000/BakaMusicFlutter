import 'dart:convert';

import '../data/model/models.dart';
import '../download/embedded_lyric_preferences.dart';
import '../player/artwork_network.dart';
import '../rust/bridge.dart';
import 'local_library_service.dart';
import 'player_service.dart';

/// Reuses search selections while persisting local changes in the original.
class LocalTrackMediaEditor {
  LocalTrackMediaEditor(this.library, this.bridge, this.player);

  final LocalLibraryService library;
  final RustBridge bridge;
  final PlayerService player;

  Future<void> applyLyrics(Track target, Track source) async {
    // Freeze the same preference as new downloads before fetching the lyric.
    final options = await EmbeddedLyricPreferences.load();
    final lyric = await bridge
        .getLyric(source, useAssociatedSource: false)
        .timeout(const Duration(seconds: 30));
    final text = await bridge.exportEmbeddedLyrics(lyric, options.toJson());
    if (text.trim().isEmpty) throw StateError('local_media_empty_lyrics');
    await _embed(target, lyrics: text);
    // Local lyric loading reads the original, rather than saving a remote link.
    await player.updateLyricSource(target, null);
  }

  Future<void> applyCover(Track target, String url) async {
    final cover = await fetchArtworkBytes(url, maxBytes: 10 * 1024 * 1024);
    final result = await _embed(target, coverBase64: base64Encode(cover));
    await player.updateArtwork(target, result['artwork'] as String?);
  }

  Future<Map<String, dynamic>> _embed(
    Track target, {
    String? lyrics,
    String? coverBase64,
  }) async {
    final assetId = target.raw['assetId'];
    if (!target.isLocal || assetId is! String || target.id is! String) {
      throw StateError('local_media_invalid_identity');
    }
    Future<Map<String, dynamic>> write() => library.embedMedia(
      assetId: assetId,
      trackId: target.id as String,
      lyrics: lyrics,
      coverBase64: coverBase64,
    );
    final asset = await library.asset(assetId);
    final source = await library.source(asset.sourceId);
    return source.kind == LocalSourceKind.directory
        ? write()
        : player.withLocalOriginalMutation(target, write);
  }
}
