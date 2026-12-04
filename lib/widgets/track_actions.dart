import '../features/local_music/local_playlists_page.dart';
import '../features/queue/queue_insertion_feedback.dart';

import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
import 'package:baka_music/l10n/app_locale.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../features/search/search_page.dart';
import '../services/backup_file_service.dart';
import '../download/download_postprocess.dart';
import 'saved_track_artwork.dart';
import 'track_download_icon.dart';
import 'track_action_icon.dart';
import 'lyric_offset_sheet.dart';

import 'baka_menu.dart';
import 'track_quality_picker.dart';
import 'track_identity_menu.dart';

import '../data/model/models.dart';
import '../services/library_service.dart';
import '../services/local_library_service.dart';
import '../services/local_track_media_editor.dart';
import '../services/player_service.dart';
import '../services/track_share_service.dart';
import '../rust/bridge.dart';
import '../features/mv/mv_player_page.dart';
import '../download/download_service.dart';

Future<void> showTrackActions(
  BuildContext context,
  Track track, {
  Future<void> Function()? onRemove,
  bool fromPlayer = false,
  bool allowLocalSearch = false,
  LocalLibraryService? localLibrary,
  void Function(String message)? onFeedback,
  List<BakaMenuItem<String>> extraItems = const [],
  Future<void> Function(String action)? onExtraAction,
}) async {
  final ownerRoute = ModalRoute.of(context);
  bool ownerActive() => context.mounted && (ownerRoute?.isCurrent ?? true);
  void feedback(String message) {
    if (!context.mounted) return;
    if (onFeedback != null) {
      onFeedback(message);
    } else {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  TrackIdentityMenu? identity;
  try {
    identity = await TrackIdentityMenu.load(track, localLibrary: localLibrary);
  } catch (e) {
    if (!context.mounted) return;
    if (!track.isLocal) feedback(tr("歌曲信息加载失败：{0}", [e]));
  }
  if (!context.mounted || !ownerActive()) return;
  final bool favorite;
  try {
    favorite = track.isLocal && localLibrary != null
        ? await localLibrary.isFavorite(track.id as String)
        : await LibraryService.instance.isFavorite(track);
  } catch (e) {
    feedback(
      track.isLocal ? tr("本地曲库暂时不可用，请返回曲库后重试。") : tr("收藏状态加载失败：{0}", [e]),
    );
    return;
  }
  if (!context.mounted || !ownerActive()) return;
  final action = await showBakaChoices<String>(
    context,
    title: track.title,
    header: Padding(
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 12),
      child: Row(
        children: [
          SavedTrackArtwork(track: track, size: 56),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  track.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  [
                    track.artists.join(' / '),
                    track.album,
                  ].whereType<String>().where((s) => s.isNotEmpty).join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: MiuixTheme.of(context)
                        .colors
                        .onSurfaceVariantSummary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
    quickActions: [
      BakaMenuItem(
        'favorite',
        favorite ? tr("取消收藏") : tr("收藏"),
        iconWidget: TrackActionIcon(
          favorite
              ? TrackActionIconKind.favoriteFilled
              : TrackActionIconKind.favorite,
        ),
      ),
      BakaMenuItem(
        'playlist',
        tr("加入歌单"),
        iconWidget: const TrackActionIcon(TrackActionIconKind.addToPlaylist),
      ),
      BakaMenuItem(
        'next',
        tr("下一首播放"),
        iconWidget: const TrackActionIcon(TrackActionIconKind.playNext),
      ),
      if (!track.isLocal)
        BakaMenuItem(
          'download',
          tr("下载"),
          iconWidget: const TrackActionIcon(TrackActionIconKind.download),
        ),
    ],
    items: [
      ...?identity?.items,
      ...extraItems,
      if (fromPlayer)
        BakaMenuItem(
          'lyricOffset',
          tr("歌词偏移"),
          icon: Icons.sync_alt_rounded,
          summary: lyricOffsetLabel(
            PlayerService.instance.lyricOffsetFor(track),
          ),
        ),
      if (!track.isLocal && track.providerId != '本地')
        BakaMenuItem('share', tr("分享歌曲"), icon: Icons.share_rounded),
      if (!track.isLocal &&
          RustBridge.isReady &&
          RustBridge.instance.canPlayMusicVideo(track))
        BakaMenuItem('mv', tr("播放 MV"), icon: Icons.music_video_rounded),
      if (fromPlayer) ...[
        if (!track.isLocal || allowLocalSearch)
          BakaMenuItem(
            'search',
            tr("搜索歌词"),
            iconWidget: const TrackActionIcon(TrackActionIconKind.searchLyrics),
          ),
        if (!track.isLocal || allowLocalSearch)
          BakaMenuItem(
            'cover',
            tr("搜索封面"),
            iconWidget: const TrackActionIcon(TrackActionIconKind.searchCover),
          ),
        BakaMenuItem(
          'lrc',
          tr("下载歌词 LRC"),
          iconWidget: const TrackDownloadIcon(TrackDownloadIconKind.lyrics),
        ),
        BakaMenuItem(
          'downloadCover',
          tr("下载封面"),
          iconWidget: const TrackDownloadIcon(TrackDownloadIconKind.cover),
        ),
      ],
      for (final e in {
        if ((onRemove != null || track.isLocal) &&
            !extraItems.any((item) => item.value == 'remove'))
          'remove': (tr("从列表移除"), Icons.remove_circle_outline),
      }.entries)
        BakaMenuItem(
          e.key,
          e.value.$1,
          icon: e.value.$2,
          summary: track.isLocal && onRemove == null
              ? tr('从本地音乐移除，保留原文件')
              : null,
          destructive: e.key == 'remove',
        ),
      if (track.isLocal)
        BakaMenuItem(
          'deleteLocalFile',
          tr('删除本地文件'),
          icon: Icons.delete_forever_outlined,
          summary: tr('删除原文件，同时移除本地歌曲记录'),
          destructive: true,
        ),
    ],
  );
  // A modal's completion precedes the navigator's next route-history flush.
  // Its owner remains active while isCurrent may still be false in this tick.
  if (action == null || !context.mounted || ownerRoute?.isActive == false) {
    return;
  }
  try {
    if (extraItems.any((item) => item.value == action)) {
      await onExtraAction?.call(action);
      return;
    }
    if (action.startsWith('identity:')) {
      await identity!.handle(context, action);
      return;
    }
    switch (action) {
      case 'lyricOffset':
        final player = PlayerService.instance;
        final offset = await showLyricOffsetSheet(
          context,
          initialOffsetMs: player.lyricOffsetFor(track),
        );
        if (offset != null) await player.setLyricOffset(track, offset);
        return;
      case 'search':
      case 'cover':
        final result = await Navigator.of(context).push<Object>(
          AdaptivePageRoute(
            builder: (_) =>
                _TrackSearchPage(track: track, selectCover: action == 'cover'),
          ),
        );
        if (action == 'cover' && result is String) {
          if (track.isLocal) {
            final library =
                localLibrary ??
                await LibraryService.instance.localLibraryFor(track);
            await LocalTrackMediaEditor(
              library,
              RustBridge.instance,
              PlayerService.instance,
            ).applyCover(track, result);
          } else {
            await PlayerService.instance.updateArtwork(track, result);
          }
          if (context.mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(tr("封面已更新"))));
          }
        }
        if (action == 'search' && result is Track) {
          if (track.isLocal) {
            final library =
                localLibrary ??
                await LibraryService.instance.localLibraryFor(track);
            await LocalTrackMediaEditor(
              library,
              RustBridge.instance,
              PlayerService.instance,
            ).applyLyrics(track, result);
          } else {
            await PlayerService.instance.updateLyricSource(track, result);
          }
          if (context.mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(tr("歌词已更新"))));
          }
        }
        return;
      case 'downloadCover':
        final player = PlayerService.instance;
        final current = player.currentTrack.value;
        final source =
            current?.providerId == track.providerId && current?.id == track.id
            ? current ?? track
            : track;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tr("正在获取封面…"))));
        final cover = await fetchDownloadCover(source.artwork);
        if (!context.mounted) return;
        if (cover == null) throw StateError(tr("暂无可下载的封面"));
        final name = '${track.title} - ${track.artists.join(', ')}'.replaceAll(
          RegExp(r'[<>:"/\\|?*\x00-\x1f]'),
          '_',
        );
        final path = await BackupFileService.saveBytes(
          '$name.${cover.fileExtension}',
          cover.bytes,
          mimeType: cover.mimeType,
        );
        if (path != null && context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(tr("封面已保存：{0}", [path]))));
        }
        return;
      case 'lrc':
        final player = PlayerService.instance;
        final current = player.currentTrack.value;
        final source =
            current?.providerId == track.providerId && current?.id == track.id
            ? player.resolvedTrack.value ?? track
            : track;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tr("正在获取歌词…"))));
        final lyric = await RustBridge.instance
            .getLyric(source)
            .timeout(const Duration(seconds: 30));
        final lrc = lyric.downloadLrc;
        if (!context.mounted) return;
        if (lrc == null || lrc.trim().isEmpty) throw StateError(tr("暂无可下载的歌词"));
        final name = '${track.title} - ${track.artists.join(', ')}'.replaceAll(
          RegExp(r'[<>:"/\\|?*\x00-\x1f]'),
          '_',
        );
        final path = await BackupFileService.save(
          '$name.lrc',
          lrc,
          // Android's document picker appends .txt for text/plain because
          // .lrc is not a registered plain-text extension. Keep the given name.
          mimeType: 'application/octet-stream',
        );
        if (path != null && context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(tr("歌词已保存：{0}", [path]))));
        }
        return;
      case 'share':
        final result = await TrackShareService.share(track);
        if (!context.mounted || result == TrackShareResult.opened) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              result == TrackShareResult.copied
                  ? tr("分享内容已复制到剪贴板")
                  : tr("分享歌曲失败"),
            ),
          ),
        );
        return;
      case 'mv':
        await Navigator.of(context, rootNavigator: true).push<void>(
          AdaptivePageRoute(builder: (_) => MvPlayerPage(track: track)),
        );
        return;
      case 'next':
        final result = await PlayerService.instance.insertNext(track);
        feedback(queueInsertionMessage(result, track.title));
        return;
      case 'favorite':
        if (track.isLocal && localLibrary != null) {
          await localLibrary.setFavorite(
            trackId: track.id as String,
            assetId: track.raw['assetId'] as String,
            favorite: !favorite,
          );
        } else {
          await LibraryService.instance.toggleFavorite(track);
        }
        return;
      case 'download':
        final choice = await showTrackQualityPicker(
          context,
          track,
          title: tr("下载音质"),
          selected: PlayerService.instance.preferredQuality,
        );
        if (choice == null || !context.mounted) return;
        final queued = await DownloadService.instance.enqueue(
          choice.$1,
          quality: choice.$2,
        );
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              queued
                  ? tr("已加入下载队列 · {0}", [choice.$2.toUpperCase()])
                  : tr("该歌曲已在下载列表中"),
            ),
          ),
        );
        return;
      case 'remove':
        if (onRemove != null) {
          await onRemove();
        } else if (track.isLocal) {
          final library =
              localLibrary ??
              await LibraryService.instance.localLibraryFor(track);
          await library.removeAsset(
            assetId: track.raw['assetId'] as String,
            trackId: track.id as String,
          );
        }
        feedback(track.isLocal ? tr('已从列表移除，原文件已保留。') : tr('已完成'));
        return;
      case 'deleteLocalFile':
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(tr('删除本地文件')),
            content: Text(
              tr('将删除“{0}”的原文件，并从本地音乐和歌单中移除。此操作无法撤销。', [track.title]),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: Text(tr('取消')),
              ),
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(dialogContext).colorScheme.error,
                ),
                child: Text(tr('删除文件')),
              ),
            ],
          ),
        );
        if (confirmed != true ||
            !context.mounted ||
            ownerRoute?.isActive == false) {
          return;
        }
        // Let the confirmation route finish its history update, then require
        // the original page to still own this destructive action.
        await Future<void>.delayed(Duration.zero);
        if (!ownerActive()) return;
        final library =
            localLibrary ??
            await LibraryService.instance.localLibraryFor(track);
        if (!ownerActive()) return;
        final deleted = await library.deleteAsset(
          assetId: track.raw['assetId'] as String,
          trackId: track.id as String,
        );
        feedback(deleted ? tr('本地文件已删除。') : tr('已取消删除，原文件和歌曲记录已保留。'));
        return;
      case 'playlist':
        if (track.isLocal) {
          final library =
              localLibrary ??
              await LibraryService.instance.localLibraryFor(track);
          if (!context.mounted) return;
          final added = await Navigator.of(context).push<bool>(
            AdaptivePageRoute<bool>(
              builder: (_) => LocalPlaylistsPage(
                library: library,
                onPlay: (song) => PlayerService.instance.playFromList([song]),
                addTarget: (
                  trackId: track.id as String,
                  assetId: track.raw['assetId'] as String,
                ),
              ),
            ),
          );
          if (added == true) feedback(tr('已添加到歌单'));
          return;
        }
        final playlists = await LibraryService.instance.playlists();
        if (!context.mounted) return;
        final id = await showBakaChoices<String>(
          context,
          title: tr("加入歌单"),
          items: [
            BakaMenuItem('__new', tr("新建歌单"), icon: Icons.add_rounded),
            for (final playlist in playlists)
              BakaMenuItem(
                playlist.id,
                playlist.title,
                summary: tr("{0} 首", [playlist.trackCount]),
                icon: Icons.queue_music_rounded,
              ),
          ],
        );
        if (id == null || !context.mounted) return;
        var selected = id;
        if (id == '__new') {
          final controller = TextEditingController();
          final name = await showDialog<String>(
            context: context,
            builder: (context) => AlertDialog(
              title: Text(tr("新建歌单")),
              content: TextField(
                controller: controller,
                autofocus: true,
                decoration: InputDecoration(hintText: tr("歌单名称")),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(tr("取消")),
                ),
                TextButton(
                  onPressed: () =>
                      Navigator.pop(context, controller.text.trim()),
                  child: Text(tr("创建")),
                ),
              ],
            ),
          );
          controller.dispose();
          if (name == null || name.isEmpty) return;
          selected = await LibraryService.instance.createPlaylist(name);
        }
        await LibraryService.instance.addToPlaylist(selected, track);
    }
    feedback(tr("已完成"));
  } catch (e) {
    feedback(
      track.isLocal
          ? tr(
              action == 'playlist'
                  ? '歌单操作失败，请重试。'
                  : action == 'favorite'
                  ? '收藏更新失败，请重试。'
                  : action == 'deleteLocalFile'
                  ? '删除未完成，歌曲记录已保留。请重试或刷新列表。'
                  : '操作失败，请重试。',
            )
          : tr("操作失败：{0}", [e]),
    );
  }
}

class _TrackSearchPage extends StatefulWidget {
  const _TrackSearchPage({required this.track, required this.selectCover});
  final Track track;
  final bool selectCover;
  @override
  State<_TrackSearchPage> createState() => _TrackSearchPageState();
}

class _TrackSearchPageState extends State<_TrackSearchPage> {
  final _snackbar = MiuixSnackbarHostState();
  bool _resetting = false;

  Future<void> _reset() async {
    if (_resetting) return;
    setState(() => _resetting = true);
    try {
      final player = PlayerService.instance;
      if (widget.selectCover) {
        String? artwork = widget.track.raw['_bakaOriginalArtwork'] as String?;
        if (!widget.track.raw.containsKey('_bakaOriginalArtwork')) {
          final info = await RustBridge.instance
              .getMusicInfo(
                Track.fromJson(
                  {
                    ...widget.track.toPluginJson(),
                    'artwork': widget.track.raw['_bakaOriginalArtwork'],
                  }..remove('_bakaOriginalArtwork'),
                  providerId: widget.track.providerId,
                ),
              )
              .timeout(const Duration(seconds: 20));
          artwork = info.artwork;
        }
        await player.updateArtwork(widget.track, artwork, reset: true);
      } else {
        await player.updateLyricSource(widget.track, null);
      }
      if (mounted) {
        _snackbar.showSnackbar(
          tr("已恢复默认{0}", [widget.selectCover ? tr('封面') : tr('歌词')]),
        );
      }
    } catch (error) {
      if (mounted) _snackbar.showSnackbar(tr("重置失败：{0}", [error]));
    } finally {
      if (mounted) setState(() => _resetting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return MiuixScaffold(
      topBar: MiuixSmallTopAppBar(
        title: widget.selectCover ? tr("搜索封面") : tr("搜索歌词"),
        actions: [
          if (!widget.track.isLocal)
            Tooltip(
              message: tr("恢复默认{0}", [
                widget.selectCover ? tr('封面') : tr('歌词'),
              ]),
              child: MiuixIconButton(
                onPressed: _resetting ? null : _reset,
                child: const Icon(Icons.restart_alt_rounded),
              ),
            ),
        ],
        navigationIcon: IconButton(
          tooltip: tr("返回"),
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.arrow_back_rounded),
        ),
      ),
      snackbarHost: MiuixSnackbarHost(state: _snackbar),
      content: (padding) => SearchPage(
        padding: padding,
        snackbarHost: _snackbar,
        initialQuery: widget.selectCover
            ? '${widget.track.title} ${widget.track.artists.join(' ')}'.trim()
            : widget.track.lyricSearchKeyword,
        selectCover: widget.selectCover,
        selectLyric: !widget.selectCover,
        lyricTarget: widget.selectCover ? null : widget.track,
      ),
    );
  }
}
