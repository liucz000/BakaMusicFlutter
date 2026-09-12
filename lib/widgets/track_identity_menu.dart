import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
import 'package:baka_music/l10n/app_locale.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/model/models.dart';
import '../features/collections/collection_page.dart';
import '../rust/bridge.dart';
import '../services/plugin_discovery.dart';
import 'baka_menu.dart';

/// Rust owns all field aliases, formatting, copy payloads and navigation data.
class TrackIdentityMenu {
  TrackIdentityMenu(this.data, this.platform);
  final Map<String, dynamic> data;
  final String platform;

  static Future<TrackIdentityMenu> load(Track track) async {
    final result = await RustBridge.instance.callEntry(
      track.platform,
      '__musicIdentity',
      [
        {
          // Do not synthesize an artist string over the desktop list fallback.
          ...(track.raw.isEmpty ? track.toPluginJson() : track.raw),
          'platform': track.platform,
        },
      ],
    );
    return TrackIdentityMenu(
      (result as Map).cast<String, dynamic>(),
      track.platform,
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
        entity: MusicEntity(platform: platform, kind: kind, raw: raw),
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
