import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
import 'package:baka_music/l10n/app_locale.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/model/models.dart';
import '../features/collections/collection_page.dart';
import '../plugins/plugin_display_name.dart';
import '../rust/bridge.dart';
import '../services/plugin_discovery.dart';
import '../services/library_service.dart';
import '../services/local_library_service.dart';
import '../services/player_service.dart';
import '../features/local_music/local_track_list.dart';
import 'baka_menu.dart';
import 'track_file_quality.dart';

/// Native storage/providers own identity and album grouping; the host renders
/// localized headings and adapts native entities into the shared detail route.
class TrackIdentityMenu {
  TrackIdentityMenu(this.data, this.providerId);
  final Map<String, dynamic> data;
  final String providerId;

  static Future<TrackIdentityMenu> load(
    Track track, {
    LocalLibraryService? localLibrary,
  }) async {
    if (track.isLocal) {
      final library =
          localLibrary ??
          await (await LibraryService.open()).localLibraryFor(track);
      final assetId = track.raw['assetId'] as String;
      var details = await library.trackDetails(assetId);
      if ((details['asset'] as Map)['trackId'] != track.id) {
        throw StateError('local_playback_identity_mismatch');
      }
      // Old indexes lack names/quality. Refresh only this explicitly opened
      // original through the platform's existing authorization adapter.
      if ((details['metadata'] as Map?)?['fileName'] == null) {
        try {
          await library.resolveMetadata(assetId);
          details = await library.trackDetails(assetId);
        } catch (_) {
          /* Offline metadata remains useful. */
        }
      }
      return _LocalTrackIdentityMenu(details, library, track);
    }
    final bridge = RustBridge.instance;
    final result = await bridge.callEntry(track.providerId, '__musicIdentity', [
      {
        // Do not synthesize an artist string over the desktop list fallback.
        ...(track.raw.isEmpty ? track.toPluginJson() : track.raw),
        'providerId': track.providerId,
        'kind': 'music',
        'id': track.id,
        // Registry IDs route requests; catalog names label public identity.
        // Disabled plugins retain display metadata without executing scripts.
        'providerName': pluginDisplayName(track.providerId),
      },
    ]);
    return TrackIdentityMenu(
      (result as Map).cast<String, dynamic>(),
      track.providerId,
    );
  }

  List<Map<String, dynamic>> get artists =>
      (data['artist']['children'] as List).cast<Map<String, dynamic>>();

  // Only the host-owned heading is localized. Rust-formatted identifiers,
  // artist/album names, navigation entities and clipboard payloads stay intact.
  String _heading(String kind, String message, String prefix) {
    final title = data[kind]['title'] as String;
    return title.startsWith(prefix)
        ? tr(message, [title.substring(prefix.length)])
        : title;
  }

  BakaMenuItem<String>? get fileQuality => null;
  TrackFileQuality? get fileQualityDetails => null;

  List<BakaMenuItem<String>> get items => [
    BakaMenuItem(
      'identity:copy:song',
      data['song']['title'] as String,
      icon: Icons.badge_outlined,
      summary: tr("单击或长按复制 ID"),
      copyValue: 'identity:copy:song',
    ),
    BakaMenuItem(
      'identity:artist',
      _heading('artist', '作者: {0}', '作者: '),
      icon: Icons.person_outline_rounded,
      summary: artists.isEmpty
          ? tr("单击或长按复制作者名称")
          : tr("单击{0} · 长按复制 ID", [
              artists.length > 1 ? tr('选择作者') : tr('进入作者页面'),
            ]),
      copyValue: 'identity:copy:artist',
    ),
    if (data['album']['visible'] == true)
      BakaMenuItem(
        'identity:album',
        _heading('album', '专辑: {0}', '专辑: '),
        icon: Icons.album_outlined,
        summary: data['album']['entity'] == null
            ? tr("单击或长按复制专辑名称")
            : tr("单击进入专辑页面 · 长按复制 ID"),
        copyValue: 'identity:copy:album',
      ),
  ];

  Future<void> copy(BuildContext context, String payload) async {
    try {
      // Desktop helper treats an empty payload as a failed copy.
      if (payload.isEmpty) throw StateError('empty payload');
      await Clipboard.setData(ClipboardData(text: payload));
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr("已复制到剪贴板"))));
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr("复制到剪贴板失败"))));
    }
  }

  Future<void> open(
    BuildContext context,
    Map<String, dynamic> raw,
    SearchKind kind,
  ) => Navigator.of(context).push<void>(
    AdaptivePageRoute(
      builder: (_) => CollectionPage(
        entity: MusicEntity(providerId: providerId, kind: kind, raw: raw),
      ),
    ),
  );

  Future<void> handle(BuildContext context, String action) async {
    if (action.startsWith('identity:copy:')) {
      await copy(context, data[action.split(':').last]['copy'] as String);
    } else if (action == 'identity:album') {
      final entity = data['album']['entity'];
      if (entity == null) {
        await copy(context, data['album']['copy'] as String);
      } else {
        await open(
          context,
          (entity as Map).cast<String, dynamic>(),
          SearchKind.album,
        );
      }
    } else if (action == 'identity:artist') {
      if (artists.isEmpty) {
        await copy(context, data['artist']['copy'] as String);
      } else if (artists.length == 1) {
        await open(
          context,
          (artists.first['entity'] as Map).cast<String, dynamic>(),
          SearchKind.artist,
        );
      } else {
        final selected = await showBakaChoices<String>(
          context,
          title: _heading('artist', '作者: {0}', '作者: '),
          items: [
            for (var i = 0; i < artists.length; i++)
              BakaMenuItem(
                'open:$i',
                artists[i]['title'] as String,
                icon: Icons.person_outline_rounded,
                summary: tr("单击进入作者页面 · 长按复制 ID"),
                copyValue: 'copy:$i',
              ),
          ],
        );
        if (selected == null || !context.mounted) return;
        final artist = artists[int.parse(selected.split(':').last)];
        if (selected.startsWith('copy:')) {
          await copy(context, artist['copy'] as String);
        } else {
          await open(
            context,
            (artist['entity'] as Map).cast<String, dynamic>(),
            SearchKind.artist,
          );
        }
      }
    }
  }
}

class _LocalTrackIdentityMenu extends TrackIdentityMenu {
  _LocalTrackIdentityMenu(this.details, this.library, Track track)
    : super(_data(details, track), Track.localProviderId);
  final Map<String, dynamic> details;
  final LocalLibraryService library;

  static Map<String, dynamic> _data(Map<String, dynamic> details, Track track) {
    final metadata = details['metadata'] as Map?;
    final asset = details['asset'] as Map;
    final fileName = metadata?['fileName'] as String?;
    final authors =
        (metadata?['artists'] as List?)?.cast<String>() ?? track.artists;
    final album = metadata?['album'] as String? ?? track.album;
    return {
      'song': {
        'title': 'ID: ${tr("本地")} · ${fileName ?? tr("文件名暂不可用")}',
        'copy': fileName ?? track.title,
      },
      'artist': {
        'title': '作者: ${authors.isEmpty ? tr("未知艺术家") : authors.join(" / ")}',
        'copy': authors.join(' / '),
        'children': [
          for (final author in authors)
            {
              'title': author,
              'copy': author,
              'entity': {'sourceId': asset['sourceId'], 'artist': author},
            },
        ],
      },
      'album': {
        'title': '专辑: ${album ?? tr("未知专辑")}',
        'copy': album ?? '',
        'visible': album?.isNotEmpty == true,
        'entity': album?.isNotEmpty == true && details['albumGroup'] != null
            ? {
                'sourceId': asset['sourceId'],
                'albumGroup': details['albumGroup'],
              }
            : null,
      },
    };
  }

  @override
  TrackFileQuality get fileQualityDetails {
    final metadata = details['metadata'] as Map?;
    final label = switch (metadata?['quality']) {
      'HR' => tr('高解析无损'),
      'SQ' => tr('无损'),
      'HQ' => tr('高品质'),
      'LQ' => 'LQ',
      'MQ' => 'MQ',
      'standard' => tr('标准音质'),
      _ => tr('未分级'),
    };
    return TrackFileQuality(
      label: label,
      channels: (metadata?['channels'] as num?)?.toInt(),
      properties: [
        if (metadata?['format'] != null)
          (tr('格式'), metadata!['format'] as String),
        if (metadata?['codec'] != null &&
            metadata?['codec'] != metadata?['format'])
          (tr('编码'), metadata!['codec'] as String),
        if (metadata?['bitDepth'] != null)
          (tr('位深'), '${metadata!['bitDepth']} bit'),
        if (metadata?['sampleRate'] != null)
          (tr('采样率'), '${(metadata!['sampleRate'] as num) / 1000} kHz'),
        if (metadata?['bitrateKbps'] != null)
          (tr('码率'), '${metadata!['bitrateKbps']} kbps'),
      ],
    );
  }

  // Preserve the metadata adapter for consumers that only need plain text.
  @override
  BakaMenuItem<String> get fileQuality {
    final quality = fileQualityDetails;
    return BakaMenuItem(
      'local:file-quality',
      '${tr("文件音质")}: ${quality.label}',
      icon: Icons.graphic_eq_rounded,
      summary: quality.properties.isEmpty
          ? tr('文件信息暂不可用')
          : quality.properties.map((p) => p.$2).join(' · '),
      enabled: false,
    );
  }

  @override
  List<BakaMenuItem<String>> get items => [...super.items, fileQuality];

  @override
  Future<void> open(
    BuildContext context,
    Map<String, dynamic> raw,
    SearchKind kind,
  ) => Navigator.of(context).push<void>(
    AdaptivePageRoute(
      builder: (_) => LocalTrackList(
        library: library,
        source: raw['sourceId'] as String,
        artist: kind == SearchKind.artist ? raw['artist'] as String : null,
        album: kind == SearchKind.album
            ? LocalAlbumGroup.fromJson(
                Map<String, dynamic>.from(raw['albumGroup'] as Map),
              )
            : null,
        collectionDetail: true,
        onPlay: (track) async {
          await PlayerService.instance.playQueue([track]);
          final error = PlayerService.instance.playbackError.value;
          if (error != null) throw StateError(error);
        },
        onPlayQueue: (tracks, {int startIndex = 0}) async {
          await PlayerService.instance.playQueue(
            tracks,
            startIndex: startIndex,
          );
          final error = PlayerService.instance.playbackError.value;
          if (error != null) throw StateError(error);
        },
      ),
    ),
  );
}
