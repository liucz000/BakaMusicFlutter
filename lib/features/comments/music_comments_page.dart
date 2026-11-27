import 'package:baka_music/l10n/app_locale.dart';
import 'package:flutter/material.dart';

import '../../data/model/models.dart';
import '../../data/model/music_comment.dart';
import '../../rust/bridge.dart';
import '../../widgets/track_artwork.dart';

typedef CommentLoader = Future<MusicCommentPage> Function(
  Track track,
  String? cursor,
);

class MusicCommentsPage extends StatefulWidget {
  const MusicCommentsPage({super.key, required this.track, this.loader});
  final Track track;
  final CommentLoader? loader;

  @override
  State<MusicCommentsPage> createState() => _MusicCommentsPageState();
}

class _MusicCommentsPageState extends State<MusicCommentsPage> {
  final _items = <MusicComment>[];
  final _ids = <String>{};
  String? _cursor;
  bool _loading = false;
  bool _end = false;
  bool _supported = true;
  Object? _error;
  bool _retryRefresh = false;

  @override
  void initState() {
    super.initState();
    _supported =
        widget.loader != null ||
        (RustBridge.isReady &&
            RustBridge.instance.canGetMusicComments(widget.track));
    if (_supported) _load();
  }

  Future<void> _load({bool refresh = false}) async {
    if (_loading || !_supported || (_end && !refresh)) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result =
          await (widget.loader ?? RustBridge.instance.getMusicComments)(
            widget.track,
            refresh ? null : _cursor,
          );
      if (!mounted) return;
      setState(() {
        if (refresh) {
          _items.clear();
          _ids.clear();
          _cursor = null;
        }
        for (final item in result.items) {
          if (item.id.isEmpty || _ids.add(item.id)) _items.add(item);
        }
        _cursor = result.nextCursor;
        _end = result.isEnd;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error;
          _retryRefresh = refresh;
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      appBar: AppBar(
        title: Text(tr("歌曲评论")),
        centerTitle: true,
        backgroundColor: Theme.of(context).colorScheme.surface,
        scrolledUnderElevation: 0,
        actions: [
          IconButton(
            tooltip: tr("刷新评论"),
            onPressed: !_supported || _loading
                ? null
                : () => _load(refresh: true),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, bounds) {
            final compact = bounds.maxHeight < 400;
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: RefreshIndicator(
                  onRefresh: () => _load(refresh: true),
                  child: ListView.builder(
                    key: const PageStorageKey('music-comments-scroll'),
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(24, compact ? 8 : 16, 24, 24),
                    itemCount: _items.length + 2,
                    itemBuilder: (context, index) {
                      if (index == 0) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: EdgeInsets.only(
                                top: 8,
                                bottom: compact ? 12 : 28,
                              ),
                              child: Row(
                                children: [
                                  TrackArtwork(
                                    url: widget.track.artwork,
                                    size: compact ? 56 : 80,
                                    radius: 16,
                                  ),
                                  const SizedBox(width: 18),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          widget.track.title,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleLarge
                                              ?.copyWith(
                                                fontSize: compact ? 18 : 21,
                                                fontWeight: FontWeight.w700,
                                                letterSpacing: 0,
                                              ),
                                        ),
                                        const SizedBox(height: 8),
                                        Text(
                                          widget.track.artists.isEmpty
                                              ? tr("未知歌手")
                                              : widget.track.artists.join(
                                                  ' / ',
                                                ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodyMedium
                                              ?.copyWith(
                                                color: Theme.of(context)
                                                    .colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Divider(
                              height: 1,
                              color: Theme.of(context)
                                  .colorScheme
                                  .outlineVariant
                                  .withValues(alpha: .5),
                            ),
                            Padding(
                              padding: EdgeInsets.only(
                                top: compact ? 12 : 24,
                                bottom: 8,
                              ),
                              child: Text(
                                tr("评论"),
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                            ),
                          ],
                        );
                      }
                      if (index <= _items.length) {
                        return _CommentTile(comment: _items[index - 1]);
                      }
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 32),
                        child: Center(
                          child: !_supported
                              ? _CommentStatus(
                                  icon: Icons.speaker_notes_off_outlined,
                                  text: tr("当前歌曲的插件暂不支持评论"),
                                )
                              : _loading
                              ? const SizedBox.square(
                                  dimension: 24,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : _error != null
                              ? Column(
                                  children: [
                                    _CommentStatus(
                                      icon: Icons.cloud_off_rounded,
                                      text: tr("评论加载失败"),
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      '$_error',
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall,
                                    ),
                                    TextButton.icon(
                                      onPressed: () =>
                                          _load(refresh: _retryRefresh),
                                      icon: const Icon(Icons.refresh_rounded),
                                      label: Text(tr("重试")),
                                    ),
                                  ],
                                )
                              : _items.isEmpty && _end
                              ? _CommentStatus(
                                  icon: Icons.chat_bubble_outline_rounded,
                                  text: tr("暂无评论"),
                                )
                              : _end
                              ? Text(
                                  tr("没有更多评论了"),
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant,
                                      ),
                                )
                              : TextButton.icon(
                                  onPressed: () => _load(),
                                  icon: const Icon(Icons.expand_more_rounded),
                                  label: Text(tr("加载更多")),
                                ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _CommentTile extends StatelessWidget {
  const _CommentTile({required this.comment, this.depth = 0});
  final MusicComment comment;
  final int depth;

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);

    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final date = comment.createdAt == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(comment.createdAt!).toLocal();
    final details = [
      if (date != null)
        '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
      if (comment.location.isNotEmpty) comment.location,
    ].join(' · ');
    return Padding(
      padding: EdgeInsets.only(top: depth == 0 ? 20 : 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (comment.avatar.isNotEmpty)
                TrackArtwork(
                  url: comment.avatar,
                  size: depth == 0 ? 36 : 28,
                  radius: 18,
                )
              else
                CircleAvatar(
                  radius: depth == 0 ? 18 : 14,
                  backgroundColor: colors.surfaceContainerHighest,
                  child: Icon(
                    Icons.person_outline_rounded,
                    size: depth == 0 ? 22 : 18,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  comment.author.isEmpty ? tr("匿名用户") : comment.author,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.labelLarge?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (comment.likes != null) ...[
                const SizedBox(width: 8),
                Icon(
                  Icons.thumb_up_outlined,
                  size: 15,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: 4),
                Text(
                  '${comment.likes}',
                  style: text.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
          Padding(
            padding: EdgeInsets.only(left: depth == 0 ? 48 : 0, top: 10),
            child: SelectableText(
              key: PageStorageKey((
                'comment-body',
                comment.id,
                comment.content,
                depth,
              )),
              comment.content,
              style: text.bodyMedium?.copyWith(
                fontSize: 15,
                height: 1.65,
                letterSpacing: 0,
                color: colors.onSurface,
              ),
            ),
          ),
          if (details.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: 10, left: depth == 0 ? 48 : 0),
              child: Text(
                details,
                style: text.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  height: 1.5,
                ),
              ),
            ),
          if (comment.replies.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(left: depth == 0 ? 48 : 0, top: 12),
              child: ExpansionTile(
                key: PageStorageKey((comment.id, comment.content, depth)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                collapsedShape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                backgroundColor: depth == 0 ? colors.surfaceContainerLow : null,
                collapsedBackgroundColor: depth == 0
                    ? colors.surfaceContainerLow
                    : null,
                iconColor: colors.primary,
                collapsedIconColor: colors.primary,
                tilePadding: const EdgeInsets.symmetric(horizontal: 12),
                childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                title: Text(
                  tr("{0} 条回复", [comment.replies.length]),
                  style: text.labelMedium?.copyWith(color: colors.primary),
                ),
                children: comment.replies
                    .map(
                      (reply) => _CommentTile(comment: reply, depth: depth + 1),
                    )
                    .toList(),
              ),
            ),
          if (depth == 0)
            Padding(
              padding: const EdgeInsets.only(left: 48, top: 20),
              child: Divider(
                height: 1,
                color: colors.outlineVariant.withValues(alpha: .45),
              ),
            ),
        ],
      ),
    );
  }
}

class _CommentStatus extends StatelessWidget {
  const _CommentStatus({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);

    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(
        children: [
          Icon(
            icon,
            size: 36,
            color: colors.onSurfaceVariant.withValues(alpha: .6),
          ),
          const SizedBox(height: 16),
          Text(
            text,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: colors.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
