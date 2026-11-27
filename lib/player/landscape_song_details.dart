import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/model/models.dart';
import '../l10n/app_locale.dart';
import '../services/plugin_discovery.dart';
import '../widgets/track_artwork.dart';
import '../widgets/track_identity_menu.dart';
import 'artwork_network.dart';

/// The landscape information page uses the same native identities and detail
/// routes as the song menu. Display names never become navigation identifiers.
class LandscapeSongDetails extends StatefulWidget {
  const LandscapeSongDetails({
    super.key,
    required this.track,
    required this.audioInfo,
    required this.onShowCover,
    required this.onSettings,
    required this.onPlaybackDetails,
    this.onMore,
    this.loadIdentity = TrackIdentityMenu.load,
  });

  final Track? track;
  final ValueListenable<Map<String, dynamic>> audioInfo;
  final VoidCallback onShowCover, onSettings, onPlaybackDetails;
  final VoidCallback? onMore;
  final Future<TrackIdentityMenu> Function(Track) loadIdentity;

  @override
  State<LandscapeSongDetails> createState() => _LandscapeSongDetailsState();
}

class _LandscapeSongDetailsState extends State<LandscapeSongDetails> {
  Future<TrackIdentityMenu>? _identity;
  bool _openingCollection = false;

  @override
  void initState() {
    super.initState();
    _loadIdentity();
  }

  @override
  void didUpdateWidget(LandscapeSongDetails oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.track != widget.track) _loadIdentity();
  }

  void _loadIdentity() {
    final track = widget.track;
    _identity = track == null ? null : widget.loadIdentity(track);
  }

  Future<void> _open(
    TrackIdentityMenu identity,
    Map<String, dynamic> entity,
    SearchKind kind,
  ) async {
    if (_openingCollection) return;
    _openingCollection = true;
    try {
      await identity.open(context, entity, kind);
    } finally {
      _openingCollection = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: tr('返回封面'),
              onPressed: widget.onShowCover,
              icon: const Icon(Icons.arrow_back_rounded, size: 22),
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            ),
            Expanded(
              child: Text(
                tr('歌曲信息'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
            IconButton(
              tooltip: tr('播放页设置'),
              onPressed: widget.onSettings,
              icon: const Icon(Icons.tune_rounded, size: 22),
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            ),
            if (widget.onMore != null)
              IconButton(
                tooltip: tr('歌曲选项'),
                onPressed: widget.onMore,
                icon: const Icon(Icons.more_horiz_rounded),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: FutureBuilder<TrackIdentityMenu>(
            // A new song must not briefly display the previous song's links.
            key: ObjectKey(widget.track),
            future: _identity,
            builder: (context, snapshot) => ListView(
              key: const PageStorageKey('landscape-song-details'),
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
              children: [
                _audioCard(),
                if (snapshot.hasError)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: TextButton.icon(
                      onPressed: () => setState(_loadIdentity),
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: Text(tr('重新加载歌曲信息')),
                    ),
                  ),
                const SizedBox(height: 16),
                _heading(tr('出自专辑')),
                const SizedBox(height: 8),
                _album(snapshot.data),
                const SizedBox(height: 16),
                _heading(tr('参与创作的艺术家')),
                const SizedBox(height: 8),
                ..._artists(snapshot.data),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _heading(String text) => Text(
    text,
    style: const TextStyle(
      color: Colors.white60,
      fontSize: 12,
      fontWeight: FontWeight.w500,
      letterSpacing: .5,
    ),
  );

  Widget _audioCard() => ValueListenableBuilder<Map<String, dynamic>>(
    valueListenable: widget.audioInfo,
    builder: (context, info, _) {
      final codec = '${info['codec'] ?? ''}'.trim().toUpperCase();
      final rate = info['sampleRate'];
      final bits = info['sourceBits'];
      final channels = info['sourceChannels'];
      final description = [
        if (codec.isNotEmpty) codec,
        if (rate is num && rate > 0)
          '${(rate / 1000).toString().replaceFirst(RegExp(r'\.0$'), '')} kHz',
      ].join(' · ');
      final detail = [
        if (bits is num && bits > 0) '$bits bit',
        if (channels is num && channels > 0) tr('{0} 声道', [channels]),
      ].join(' · ');
      return _surface(
        key: const ValueKey('landscape-playback-details'),
        onTap: widget.track == null ? null : widget.onPlaybackDetails,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.graphic_eq_rounded,
                    color: Colors.white70,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: _heading(tr('音频信息'))),
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: Colors.white54,
                    size: 20,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                description.isEmpty ? tr('播放详情') : description,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                ),
              ),
              if (detail.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  detail,
                  style: const TextStyle(color: Colors.white60, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
      );
    },
  );

  Widget _album(TrackIdentityMenu? identity) {
    final raw = identity?.data['album']?['entity'] as Map?;
    final entity = raw?.cast<String, dynamic>();
    final album = entity == null
        ? null
        : MusicEntity(
            providerId: identity!.providerId,
            kind: SearchKind.album,
            raw: entity,
          );
    final track = widget.track;
    final title = track?.album?.isNotEmpty == true
        ? track!.album!
        : album?.title ?? tr('未知专辑');
    final artwork = album?.artwork;
    return _surface(
      key: const ValueKey('landscape-album'),
      onTap: entity == null
          ? null
          : () => _open(identity!, entity, SearchKind.album),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            TrackArtwork(
              url: artwork?.isNotEmpty == true
                  ? artwork
                  : track == null
                  ? null
                  : artworkUrlForTrack(track),
              size: 56,
              radius: 14,
              placeholderIcon: Icons.album_outlined,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (entity != null) ...[
              const SizedBox(width: 8),
              const Icon(
                Icons.chevron_right_rounded,
                color: Colors.white54,
                size: 20,
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _artists(TrackIdentityMenu? identity) {
    final links = <(String, Map<String, dynamic>?)>[];
    for (final child in identity?.artists ?? <Map<String, dynamic>>[]) {
      final entity = (child['entity'] as Map).cast<String, dynamic>();
      final name = '${entity['name'] ?? entity['artist'] ?? ''}'.trim();
      links.add((name.isEmpty ? tr('未知艺术家') : name, entity));
    }
    // Keep name-only credits visible. Only native entities can be opened.
    for (final name in widget.track?.artists ?? <String>[]) {
      if (!links.any((link) => link.$1 == name)) links.add((name, null));
    }
    if (links.isEmpty) {
      return [
        Text(
          tr('暂无艺术家标签'),
          style: const TextStyle(color: Colors.white60, fontSize: 14),
        ),
      ];
    }
    return [
      for (var index = 0; index < links.length; index++)
        _artist(identity, links[index], index),
    ];
  }

  Widget _artist(
    TrackIdentityMenu? identity,
    (String, Map<String, dynamic>?) link,
    int index,
  ) {
    final (name, entity) = link;
    final artwork = entity == null
        ? null
        : MusicEntity(
            providerId: identity!.providerId,
            kind: SearchKind.artist,
            raw: entity,
          ).artwork;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: _surface(
        key: ValueKey('landscape-artist-$index'),
        onTap: entity == null
            ? null
            : () => _open(identity!, entity, SearchKind.artist),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              TrackArtwork(
                url: artwork,
                size: 56,
                radius: 14,
                placeholderLabel: name,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (entity != null) ...[
                const SizedBox(width: 8),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: Colors.white54,
                  size: 20,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _surface({
    required Key key,
    required Widget child,
    required VoidCallback? onTap,
  }) => Material(
    color: Colors.white.withValues(alpha: .08),
    borderRadius: BorderRadius.circular(20),
    clipBehavior: Clip.antiAlias,
    child: InkWell(key: key, onTap: onTap, child: child),
  );
}
