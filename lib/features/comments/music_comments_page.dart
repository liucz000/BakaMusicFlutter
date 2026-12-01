import 'dart:async';

import 'package:baka_music/l10n/app_locale.dart';
import 'package:flutter/material.dart';

import '../../data/model/models.dart';
import '../../data/model/music_comment.dart';
import '../../rust/bridge.dart';
import '../../services/workspace_application.dart';
import '../../services/workspace_page_requests.dart';
import '../../widgets/track_artwork.dart';
import 'comment_images.dart';

typedef CommentLoader = Future<MusicCommentPage> Function(
  Track track,
  String? cursor,
  MusicCommentSort sort, {
  Map<String, dynamic>? replyContext,
});

typedef _ReplyLoader = Future<MusicCommentPage> Function(
  String? cursor,
  Map<String, dynamic> context, {
  bool refresh,
});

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
  MusicCommentSort _sort = MusicCommentSort.hot;
  int _generation = 0;
  final _scrollController = ScrollController();

  WorkspacePageRequests? _requests;
  final _visitedCursors = <String>{};

  Future<MusicCommentPage> _readComments(
    String? cursor,
    MusicCommentSort sort, {
    Map<String, dynamic>? replyContext,
    CachePolicy cachePolicy = CachePolicy.preferCache,
    int? generation,
  }) async {
    if (!mounted || (generation != null && generation != _generation)) {
      throw StateError('comment_page_request_expired');
    }
    final request = _requests?.capture();
    if (_requests != null && request == null) {
      throw StateError('comment_page_request_expired');
    }
    final permit = await request?.permit();
    if (!mounted ||
        request?.current == false ||
        (generation != null && generation != _generation)) {
      throw StateError('comment_page_request_expired');
    }
    final result = widget.loader != null
        ? await widget.loader!(
            widget.track,
            cursor,
            sort,
            replyContext: replyContext,
          )
        : await RustBridge.instance.getMusicComments(
            widget.track,
            cursor,
            sort,
            replyContext: replyContext,
            workspacePermit: permit,
            cachePolicy: cachePolicy,
          );
    if (!mounted ||
        request?.current == false ||
        (generation != null && generation != _generation)) {
      throw StateError('comment_page_request_expired');
    }
    return result;
  }

  @override
  void initState() {
    super.initState();
    _supported =
        widget.loader != null ||
        (RustBridge.isReady &&
            RustBridge.instance.canGetMusicComments(widget.track));
    if (widget.loader == null && RustBridge.isReady) {
      _requests = WorkspacePageRequests(
        bridge: RustBridge.instance,
        runtime: WorkspaceApplication.current?.runtime,
        onChanged: _contextChanged,
      );
    }
    if (_supported) unawaited(_load());
  }

  void _contextChanged(bool active) {
    _generation++;
    if (!mounted) return;
    setState(() {
      _loading = false;
      _cursor = null;
      _end = false;
      _error = null;
      _retryRefresh = true;
      _visitedCursors.clear();
      _supported = RustBridge.instance.canGetMusicComments(widget.track);
    });
    if (active && _supported) unawaited(_load(refresh: true));
  }

  Future<void> _load({
    bool refresh = false,
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async {
    if (_loading || !_supported || (_end && !refresh)) return;
    final generation = refresh ? ++_generation : _generation;
    final sort = _sort;
    final cursor = refresh ? null : _cursor;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await _readComments(
        cursor,
        sort,
        cachePolicy: cachePolicy,
        generation: generation,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        if (refresh) {
          _items.clear();
          _ids.clear();
          _cursor = null;
          _visitedCursors.clear();
        }
        if (cursor != null) _visitedCursors.add(cursor);
        for (final item in result.items) {
          if (item.id.isEmpty || _ids.add(item.id)) _items.add(item);
        }
        _cursor = result.nextCursor;
        _end =
            result.isEnd ||
            (_cursor != null && _visitedCursors.contains(_cursor));
      });
    } catch (error, stackTrace) {
      debugPrintStack(
        label: 'Loading comments failed: $error',
        stackTrace: stackTrace,
        maxFrames: 10,
      );
      if (mounted && generation == _generation) {
        setState(() {
          _error = error;
          _retryRefresh = refresh;
        });
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  void _changeSort(MusicCommentSort sort) {
    if (_sort == sort || !_supported) return;
    setState(() {
      _generation++;
      _sort = sort;
      _items.clear();
      _ids.clear();
      _cursor = null;
      _loading = false;
      _end = false;
      _error = null;
      _retryRefresh = false;
      _visitedCursors.clear();
    });
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    _load();
  }

  @override
  void dispose() {
    _generation++;
    _requests?.dispose();
    _scrollController.dispose();
    super.dispose();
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
                : () => _load(refresh: true, cachePolicy: CachePolicy.refresh),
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
                  onRefresh: () =>
                      _load(refresh: true, cachePolicy: CachePolicy.refresh),
                  child: ListView.builder(
                    key: const PageStorageKey('music-comments-scroll'),
                    controller: _scrollController,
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
                              child: Row(
                                children: [
                                  Text(
                                    tr('评论'),
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Wrap(
                                      alignment: WrapAlignment.end,
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        for (final sort
                                            in MusicCommentSort.values)
                                          ChoiceChip(
                                            label: Text(
                                              tr(
                                                sort == MusicCommentSort.hot
                                                    ? '最热'
                                                    : '最新',
                                              ),
                                            ),
                                            selected: _sort == sort,
                                            showCheckmark: false,
                                            onSelected: _supported
                                                ? (_) => _changeSort(sort)
                                                : null,
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        );
                      }
                      if (index <= _items.length) {
                        final sort = _sort;
                        final generation = _generation;
                        return _CommentTile(
                          key: PageStorageKey((
                            _generation,
                            index,
                            _items[index - 1].id,
                          )),
                          comment: _items[index - 1],
                          replyLoader:
                              (cursor, context, {bool refresh = false}) =>
                                  _readComments(
                                    cursor,
                                    sort,
                                    replyContext: context,
                                    generation: generation,
                                    cachePolicy: refresh
                                        ? CachePolicy.refresh
                                        : CachePolicy.preferCache,
                                  ),
                        );
                      }
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 32),
                        child: Center(
                          child: !_supported
                              ? _CommentStatus(
                                  icon: Icons.speaker_notes_off_outlined,
                                  text: tr("这首歌暂时无法查看评论"),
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
                                      tr('请稍后重试，或切换排序'),
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall,
                                    ),
                                    TextButton.icon(
                                      onPressed: () => _load(
                                        refresh: _retryRefresh,
                                        cachePolicy: CachePolicy.refresh,
                                      ),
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
  const _CommentTile({
    super.key,
    required this.comment,
    required this.replyLoader,
    this.depth = 0,
  });
  final MusicComment comment;
  final _ReplyLoader replyLoader;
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
                  placeholderIcon: Icons.person_outline_rounded,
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
          if (comment.content.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(left: depth == 0 ? 48 : 0, top: 10),
              child: _CommentBody(
                key: PageStorageKey((
                  'comment-body',
                  comment.id,
                  comment.content,
                  depth,
                )),
                content: comment.content,
                style: text.bodyMedium?.copyWith(
                  fontSize: 15,
                  height: 1.65,
                  letterSpacing: 0,
                  color: colors.onSurface,
                ),
              ),
            ),
          if (comment.images.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(left: depth == 0 ? 48 : 0, top: 10),
              child: CommentImages(images: comment.images),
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
          if (comment.quote case final quote?)
            Padding(
              padding: EdgeInsets.only(left: depth == 0 ? 48 : 0, top: 12),
              child: _CommentQuote(comment: quote),
            ),
          if (comment.replies.isNotEmpty || comment.replyContext != null)
            Padding(
              padding: EdgeInsets.only(left: depth == 0 ? 48 : 0, top: 12),
              child: _CommentReplies(
                key: PageStorageKey((comment.id, comment.content, depth)),
                comment: comment,
                depth: depth,
                loader: replyLoader,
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

class _CommentReplies extends StatefulWidget {
  const _CommentReplies({
    super.key,
    required this.comment,
    required this.depth,
    required this.loader,
  });
  final MusicComment comment;
  final int depth;
  final _ReplyLoader loader;

  @override
  State<_CommentReplies> createState() => _CommentRepliesState();
}

class _CommentRepliesState extends State<_CommentReplies>
    with AutomaticKeepAliveClientMixin<_CommentReplies> {
  late final _items = List<MusicComment>.of(widget.comment.replies);
  final _ids = <String>{};
  String? _cursor;
  bool _loaded = false;
  bool _loading = false;
  bool _end = false;
  bool _failed = false;
  final _visitedCursors = <String>{};

  @override
  bool get wantKeepAlive => _loaded || _loading || _failed;

  Future<void> _load({bool refresh = false}) async {
    final context = widget.comment.replyContext;
    if (context == null || _loading || (_loaded && _end)) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    updateKeepAlive();
    final cursor = _loaded ? _cursor : null;
    try {
      final page = await widget.loader(cursor, context, refresh: refresh);
      if (!mounted) return;
      setState(() {
        if (!_loaded) {
          _items.clear();
          _ids.clear();
          _visitedCursors.clear();
        }
        if (cursor != null) _visitedCursors.add(cursor);
        for (final reply in page.items) {
          if (reply.id.isEmpty || _ids.add(reply.id)) _items.add(reply);
        }
        _loaded = true;
        _cursor = page.nextCursor;
        _end =
            page.isEnd ||
            (_cursor != null && _visitedCursors.contains(_cursor));
      });
    } catch (error, stackTrace) {
      debugPrintStack(
        label: 'Loading comment replies failed: $error',
        stackTrace: stackTrace,
        maxFrames: 10,
      );
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) {
        setState(() => _loading = false);
        updateKeepAlive();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final count = widget.comment.replyContext == null
        ? _items.length
        : widget.comment.replyCount ?? _items.length;
    return ExpansionTile(
      key: PageStorageKey(('comment-thread', widget.comment.id, widget.depth)),
      maintainState: true,
      onExpansionChanged: (expanded) {
        if (expanded && !_loaded) _load();
      },
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      collapsedShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
      ),
      backgroundColor: widget.depth == 0 ? colors.surfaceContainerLow : null,
      collapsedBackgroundColor: widget.depth == 0
          ? colors.surfaceContainerLow
          : null,
      iconColor: colors.primary,
      collapsedIconColor: colors.primary,
      tilePadding: const EdgeInsets.symmetric(horizontal: 12),
      childrenPadding: EdgeInsets.fromLTRB(
        widget.depth < 2 ? 12 : 0,
        0,
        widget.depth < 2 ? 12 : 0,
        16,
      ),
      title: Text(
        count > 0 ? tr('{0} 条回复', [count]) : tr('查看回复'),
        style: text.labelMedium?.copyWith(color: colors.primary),
      ),
      children: [
        for (var i = 0; i < _items.length; i++)
          _CommentTile(
            key: ValueKey((i, _items[i].id)),
            comment: _items[i],
            depth: widget.depth + 1,
            replyLoader: widget.loader,
          ),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(16),
            child: SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else if (_failed)
          Column(
            children: [
              const SizedBox(height: 12),
              Text(tr('回复加载失败'), style: text.bodySmall),
              TextButton.icon(
                onPressed: () => _load(refresh: true),
                icon: const Icon(Icons.refresh_rounded),
                label: Text(tr('重试')),
              ),
            ],
          )
        else if (_loaded && !_end)
          TextButton(onPressed: _load, child: Text(tr('加载更多回复')))
        else if (_loaded && _items.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(tr('暂无回复'), style: text.bodySmall),
          ),
      ],
    );
  }
}

class _CommentQuote extends StatelessWidget {
  const _CommentQuote({required this.comment});
  final MusicComment comment;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr('引用评论'),
            style: text.labelSmall?.copyWith(color: colors.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              TrackArtwork(
                url: comment.avatar,
                size: 24,
                radius: 12,
                placeholderIcon: Icons.person_outline_rounded,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  comment.author.isEmpty ? tr('匿名用户') : comment.author,
                  style: text.labelMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (comment.content.isNotEmpty)
            _CommentBody(
              // SelectableText must not restore ExpansionTile's bool as an offset.
              key: PageStorageKey((
                'comment-quote-body',
                comment.id,
                comment.content,
              )),
              content: comment.content,
              style: text.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
            ),
          if (comment.images.isNotEmpty) ...[
            const SizedBox(height: 8),
            CommentImages(images: comment.images),
          ],
        ],
      ),
    );
  }
}

class _CommentBody extends StatefulWidget {
  const _CommentBody({super.key, required this.content, this.style});
  final String content;
  final TextStyle? style;

  @override
  State<_CommentBody> createState() => _CommentBodyState();
}

class _CommentBodyState extends State<_CommentBody> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final painter = TextPainter(
        text: TextSpan(
          text: widget.content,
          style: DefaultTextStyle.of(context).style.merge(widget.style),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        locale: Localizations.localeOf(context),
        maxLines: 6,
        ellipsis: '…',
      )..layout(maxWidth: bounds.maxWidth);
      final canFold = painter.didExceedMaxLines;
      painter.dispose();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_expanded || !canFold)
            SelectableText(widget.content, style: widget.style)
          else
            Text(
              widget.content,
              style: widget.style,
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
            ),
          if (canFold)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                onPressed: () => setState(() => _expanded = !_expanded),
                child: Text(tr(_expanded ? '收起全文' : '展开全文')),
              ),
            ),
        ],
      );
    },
  );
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
