import 'dart:async';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/data/model/music_comment.dart';
import 'package:baka_music/features/comments/music_comments_page.dart';
import 'package:baka_music/widgets/track_artwork.dart';
import 'package:baka_music/widgets/baka_category_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

MusicComment comment(
  String id,
  String content, {
  List<Map<String, dynamic>> replies = const [],
  int? replyCount,
  Map<String, dynamic>? replyContext,
  Map<String, dynamic>? quote,
}) => MusicComment.fromJson({
  'id': id,
  'nickName': 'Listener',
  'avatar': '',
  'comment': content,
  'like': 3,
  'createAt': null,
  'location': '',
  'replies': replies,
  'replyCount': replyCount,
  'replyContext': replyContext,
  'quote': quote,
});

void main() {
  final track = Track(providerId: 'fixture', id: 42, title: 'Song');

  testWidgets(
    'pagination retries same page, deduplicates and refreshes after end',
    (tester) async {
      final calls = <String?>[];
      var failPage = true;
      var failRefresh = false;
      await tester.pumpWidget(
        MaterialApp(
          home: MusicCommentsPage(
            track: track,
            loader: (_, page, _, {replyContext}) async {
              calls.add(page);
              if (page == 'second' && failPage) {
                failPage = false;
                throw StateError('offline');
              }
              if (page == null && failRefresh) {
                failRefresh = false;
                throw StateError('offline');
              }
              return page == null
                  ? MusicCommentPage([comment('1', 'First')], 'second')
                  : MusicCommentPage([
                      comment('1', 'First'),
                      comment('2', 'Second'),
                    ], null);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('First'), findsOneWidget);
      await tester.tap(find.text('加载更多'));
      await tester.pumpAndSettle();
      expect(find.text('评论加载失败'), findsOneWidget);
      await tester.ensureVisible(find.text('重试'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(calls, [null, 'second', 'second']);
      expect(find.text('First'), findsOneWidget);
      expect(find.text('Second'), findsOneWidget);
      failRefresh = true;
      await tester.tap(find.byTooltip('刷新评论'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('重试'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(calls, [null, 'second', 'second', null, null]);
      expect(find.text('Second'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('empty and unsupported states', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MusicCommentsPage(
          track: track,
          loader: (_, _, _, {replyContext}) async =>
              const MusicCommentPage([], null),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('暂无评论'), findsOneWidget);
    await tester.pumpWidget(
      MaterialApp(
        home: MusicCommentsPage(
          key: const ValueKey('unsupported'),
          track: track,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('这首歌暂时无法查看评论'), findsOneWidget);
  });

  testWidgets('replies expand without overflow on a narrow screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: MusicCommentsPage(
          track: track,
          loader: (_, _, _, {replyContext}) async => MusicCommentPage([
            comment(
              '1',
              'First',
              replies: [
                {
                  'id': 'r',
                  'nickName': 'Reply author',
                  'avatar': '',
                  'comment': 'A reply',
                  'like': null,
                  'createAt': 1700000000000,
                  'location': 'Somewhere',
                  'replies': [],
                },
              ],
            ),
          ], null),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 条回复'));
    await tester.pumpAndSettle();
    expect(find.text('A reply'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final size in [const Size(568, 320), const Size(844, 390)]) {
    testWidgets(
      'landscape comments preserve replies and reach pagination at $size',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final calls = <String?>[];
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(2),
                padding: const EdgeInsets.fromLTRB(44, 0, 0, 21),
                viewPadding: const EdgeInsets.fromLTRB(44, 0, 0, 21),
              ),
              child: child!,
            ),
            home: MusicCommentsPage(
              track: Track(
                providerId: 'fixture',
                id: 43,
                title: 'Long song title / 很长的歌曲名称',
                artists: ['A long artist name'],
              ),
              loader: (_, page, _, {replyContext}) async {
                calls.add(page);
                return page == null
                    ? MusicCommentPage([
                        comment(
                          'landscape-1',
                          List.filled(6, 'A long comment / 评论正文').join('\n'),
                          replies: [
                            {
                              'id': 'landscape-reply',
                              'nickName': 'Reply author',
                              'avatar': '',
                              'comment': 'Retained reply',
                              'like': null,
                              'createAt': null,
                              'location': '',
                              'replies': [],
                            },
                          ],
                        ),
                      ], 'second')
                    : MusicCommentPage([
                        comment('landscape-2', 'Last comment'),
                      ], null);
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('评论加载失败'), findsNothing);
        final state = tester.state(find.byType(MusicCommentsPage));
        final scroll = find
            .descendant(
              of: find.byKey(const PageStorageKey('music-comments-scroll')),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.text('1 条回复'),
          180,
          scrollable: scroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('1 条回复'));
        await tester.pumpAndSettle();
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(MusicCommentsPage)), same(state));
        expect(find.text('Retained reply'), findsOneWidget);
        expect(calls, [null]);
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('加载更多'),
          180,
          scrollable: scroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('加载更多'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('没有更多评论了'),
          160,
          scrollable: scroll,
        );
        await tester.pumpAndSettle();
        expect(find.text('没有更多评论了').hitTestable(), findsOneWidget);
        expect(calls, [null, 'second']);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final (size, scale) in [
    (const Size(320, 740), 2.0),
    (const Size(800, 600), 1.0),
  ]) {
    testWidgets('comments heading stays left and sort chips right at $size', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: MusicCommentsPage(
            track: track,
            loader: (_, _, _, {replyContext}) async =>
                const MusicCommentPage([], null),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final heading = tester.getRect(find.text('评论'));
      final hot = tester.getRect(find.widgetWithText(BakaCategoryTab, '最热'));
      final latest = tester.getRect(find.widgetWithText(BakaCategoryTab, '最新'));
      final viewport = tester.getRect(find.byType(ListView));
      expect(heading.left, closeTo(viewport.left + 24, .1));
      expect(hot.left, greaterThanOrEqualTo(heading.right + 12));
      expect(latest.left, greaterThanOrEqualTo(heading.right + 12));
      expect(latest.right, closeTo(viewport.right - 24, .1));
      expect(
        tester
            .widget<BakaCategoryTab>(find.widgetWithText(BakaCategoryTab, '最热'))
            .selected,
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('hot is default; sorting resets rows, ids and cursors', (
    tester,
  ) async {
    final calls = <(MusicCommentSort, String?)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: MusicCommentsPage(
          track: track,
          loader: (_, cursor, sort, {replyContext}) async {
            calls.add((sort, cursor));
            if (sort == MusicCommentSort.latest) {
              return MusicCommentPage([comment('same', 'Newest')], 'new-page');
            }
            return cursor == null
                ? MusicCommentPage([comment('same', 'Hottest')], 'hot-page')
                : MusicCommentPage([comment('more-hot', 'More hot')], null);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, [(MusicCommentSort.hot, null)]);
    expect(
      tester
          .widget<BakaCategoryTab>(find.widgetWithText(BakaCategoryTab, '最热'))
          .selected,
      isTrue,
    );
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();
    expect(calls.last, (MusicCommentSort.hot, 'hot-page'));
    await tester.ensureVisible(find.text('最新'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('最新'));
    await tester.pumpAndSettle();
    expect(calls.last, (MusicCommentSort.latest, null));
    expect(find.text('Hottest'), findsNothing);
    expect(find.text('More hot'), findsNothing);
    expect(find.text('Newest'), findsOneWidget);
    await tester.tap(find.byTooltip('刷新评论'));
    await tester.pumpAndSettle();
    expect(calls.last, (MusicCommentSort.latest, null));
    await tester.tap(find.text('最热'));
    await tester.pumpAndSettle();
    expect(calls.last, (MusicCommentSort.hot, null));
    expect(find.text('Hottest'), findsOneWidget);
    expect(find.text('Newest'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final staleFails in [false, true]) {
    for (final staleFirst in [false, true]) {
      testWidgets('sort isolates stale ${staleFails ? 'error' : 'result'} '
          '${staleFirst ? 'before' : 'after'} active completion', (
        tester,
      ) async {
        final hot = Completer<MusicCommentPage>();
        final latest = Completer<MusicCommentPage>();
        final calls = <(MusicCommentSort, String?)>[];
        await tester.pumpWidget(
          MaterialApp(
            home: MusicCommentsPage(
              track: track,
              loader: (_, cursor, sort, {replyContext}) {
                calls.add((sort, cursor));
                return sort == MusicCommentSort.hot
                    ? hot.future
                    : latest.future;
              },
            ),
          ),
        );
        await tester.tap(find.text('最新'));
        await tester.pump();
        void finishStale() {
          if (staleFails) {
            hot.completeError(StateError('private-provider-diagnostic'));
          } else {
            hot.complete(MusicCommentPage([comment('hot', 'Stale hot')], null));
          }
        }

        if (staleFirst) {
          finishStale();
          await tester.pump();
          expect(find.byType(CircularProgressIndicator), findsOneWidget);
          expect(
            tester
                .widget<IconButton>(
                  find.byWidgetPredicate(
                    (widget) =>
                        widget is IconButton && widget.tooltip == '刷新评论',
                  ),
                )
                .onPressed,
            isNull,
          );
        }
        latest.complete(
          MusicCommentPage([comment('latest', 'Active latest')], null),
        );
        await tester.pumpAndSettle();
        if (!staleFirst) {
          finishStale();
          await tester.pumpAndSettle();
        }
        expect(calls, [
          (MusicCommentSort.hot, null),
          (MusicCommentSort.latest, null),
        ]);
        expect(find.text('Active latest'), findsOneWidget);
        expect(find.text('Stale hot'), findsNothing);
        expect(find.text('评论加载失败'), findsNothing);
        expect(
          find.textContaining('private-provider-diagnostic'),
          findsNothing,
        );
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('all replies expand with their own avatar and person fallback', (
    tester,
  ) async {
    final replies = [
      for (var i = 0; i < 3; i++)
        {
          'id': 'reply-$i',
          'nickName': 'Reply author $i',
          'avatar': i == 0 ? '' : 'invalid:avatar-$i',
          'comment': 'Reply body $i',
          'like': null,
          'createAt': null,
          'location': '',
          'replies': [],
        },
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: MusicCommentsPage(
          track: track,
          loader: (_, _, _, {replyContext}) async => MusicCommentPage([
            comment('root', 'Root body', replies: replies),
          ], null),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Reply body 0'), findsNothing);
    await tester.tap(find.text('3 条回复'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 3; i++) {
      expect(find.text('Reply author $i'), findsOneWidget);
      expect(find.text('Reply body $i'), findsOneWidget);
    }
    for (var i = 1; i < 3; i++) {
      final artwork = find.byWidgetPredicate(
        (widget) => widget is TrackArtwork && widget.url == 'invalid:avatar-$i',
      );
      expect(artwork, findsOneWidget);
      expect(
        find.descendant(
          of: artwork,
          matching: find.byIcon(Icons.person_outline_rounded),
        ),
        findsOneWidget,
      );
    }
    expect(find.byIcon(Icons.person_outline_rounded), findsNWidgets(4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('long comments fold and expand without changing content', (
    tester,
  ) async {
    final body = List.generate(12, (i) => 'Line $i — listener text').join('\n');
    await tester.pumpWidget(
      MaterialApp(
        home: MusicCommentsPage(
          track: track,
          loader: (_, _, _, {replyContext}) async =>
              MusicCommentPage([comment('long', body)], null),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('展开全文'), findsOneWidget);
    await tester.tap(find.text('展开全文'));
    await tester.pumpAndSettle();
    expect(find.text(body), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.text('收起全文').hitTestable(), findsOneWidget);
    await tester.tap(find.text('收起全文'));
    await tester.pumpAndSettle();
    expect(find.text('展开全文'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('load errors offer retry without provider diagnostics', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MusicCommentsPage(
          track: track,
          loader: (_, _, _, {replyContext}) async =>
              throw StateError('private-provider-diagnostic'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('评论加载失败'), findsOneWidget);
    expect(find.textContaining('private-provider-diagnostic'), findsNothing);
    expect(find.text('请稍后重试，或切换排序'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });

  testWidgets(
    'reply threads load on demand, retry, paginate and retain folds',
    (tester) async {
      final calls = <(MusicCommentSort, String?, Map<String, dynamic>?)>[];
      var failFirst = true;
      var failMore = true;
      Map<String, dynamic> reply(String id, String body) => {
        'id': id,
        'nickName': 'Author $id',
        'avatar': '',
        'comment': body,
        'like': null,
        'createAt': null,
        'location': '',
        'replies': [],
      };
      await tester.pumpWidget(
        MaterialApp(
          home: MusicCommentsPage(
            track: track,
            loader: (_, cursor, sort, {replyContext}) async {
              calls.add((sort, cursor, replyContext));
              if (replyContext == null) {
                return MusicCommentPage([
                  comment(
                    'thread',
                    'Root',
                    replies: [reply('a', 'Preview')],
                    replyCount: 4,
                    replyContext: {'thread': 'opaque'},
                  ),
                ], null);
              }
              if (cursor == null && failFirst) {
                failFirst = false;
                throw StateError('thread-diagnostic');
              }
              if (cursor == 'more' && failMore) {
                failMore = false;
                throw StateError('thread-diagnostic');
              }
              return cursor == null
                  ? MusicCommentPage([
                      MusicComment.fromJson(reply('a', 'Fresh A')),
                      MusicComment.fromJson(reply('b', 'Fresh B')),
                    ], 'more')
                  : MusicCommentPage([
                      MusicComment.fromJson(reply('b', 'Duplicate B')),
                      MusicComment.fromJson(reply('c', 'Fresh C')),
                      MusicComment.fromJson(reply('d', 'Fresh D')),
                    ], null);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(calls, [(MusicCommentSort.hot, null, null)]);
      await tester.tap(find.text('4 条回复'));
      await tester.pumpAndSettle();
      expect(find.text('Preview'), findsOneWidget);
      expect(find.text('回复加载失败'), findsOneWidget);
      expect(find.textContaining('thread-diagnostic'), findsNothing);
      await tester.ensureVisible(find.text('重试'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('Preview'), findsNothing);
      expect(find.text('Fresh A'), findsOneWidget);
      expect(find.text('Fresh B'), findsOneWidget);
      expect(calls.last.$1, MusicCommentSort.hot);
      expect(calls.last.$2, isNull);
      expect(calls.last.$3, {'thread': 'opaque'});
      await tester.ensureVisible(find.text('4 条回复'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('4 条回复'));
      await tester.pumpAndSettle();
      expect(find.text('Fresh A'), findsNothing);
      await tester.tap(find.text('4 条回复'));
      await tester.pumpAndSettle();
      expect(calls.length, 3);
      expect(find.text('Fresh A'), findsOneWidget);
      await tester.ensureVisible(find.text('加载更多回复'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('加载更多回复'));
      await tester.pumpAndSettle();
      expect(find.text('Fresh B'), findsOneWidget);
      await tester.ensureVisible(find.text('重试'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      for (final id in ['A', 'B', 'C', 'D']) {
        expect(find.text('Fresh $id'), findsOneWidget);
      }
      expect(find.text('Duplicate B'), findsNothing);
      expect(calls.map((call) => call.$2), [null, null, null, 'more', 'more']);
      expect(find.text('加载更多回复'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final staleFails in [false, true]) {
    testWidgets(
      'retired reply ${staleFails ? 'failure' : 'success'} cannot cross sort tabs',
      (tester) async {
        final thread = Completer<MusicCommentPage>();
        await tester.pumpWidget(
          MaterialApp(
            home: MusicCommentsPage(
              track: track,
              loader: (_, cursor, sort, {replyContext}) async {
                if (replyContext != null) return thread.future;
                return MusicCommentPage([
                  comment(
                    'same-root',
                    sort == MusicCommentSort.hot ? 'Hot root' : 'Latest root',
                    replyContext: {'thread': 'opaque'},
                  ),
                ], null);
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('查看回复'));
        await tester.pump();
        await tester.ensureVisible(find.text('最新'));
        await tester.pump();
        await tester.tap(find.text('最新'));
        await tester.pumpAndSettle();
        if (staleFails) {
          thread.completeError(StateError('retired-thread-diagnostic'));
        } else {
          thread.complete(
            MusicCommentPage([comment('old-reply', 'Old reply')], null),
          );
        }
        await tester.pumpAndSettle();
        expect(find.text('Latest root'), findsOneWidget);
        expect(find.text('Hot root'), findsNothing);
        expect(find.text('Old reply'), findsNothing);
        expect(find.text('回复加载失败'), findsNothing);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('quoted parent is separate from available reply count', (
    tester,
  ) async {
    Map<String, dynamic> item(String id, String body) => {
      'id': id,
      'nickName': 'Author $id',
      'avatar': '',
      'comment': body,
      'like': null,
      'createAt': null,
      'location': '',
      'replies': [],
    };
    await tester.pumpWidget(
      MaterialApp(
        home: MusicCommentsPage(
          track: track,
          loader: (_, _, _, {replyContext}) async => MusicCommentPage([
            comment(
              'root',
              'Child comment',
              replies: [item('reply', 'Real preview')],
              replyCount: 30,
              quote: item('parent', 'Parent quotation'),
            ),
          ], null),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('引用评论'), findsOneWidget);
    expect(find.text('Parent quotation'), findsOneWidget);
    expect(find.text('1 条回复'), findsOneWidget);
    expect(find.text('30 条回复'), findsNothing);
    await tester.tap(find.text('1 条回复'));
    await tester.pumpAndSettle();
    expect(find.text('Real preview'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'loaded reply quotations keep text state separate from expansion',
    (tester) async {
      Map<String, dynamic> item(String id, String body) => {
        'id': id,
        'nickName': 'Author $id',
        'avatar': '',
        'comment': body,
        'like': null,
        'createAt': null,
        'location': '',
        'replies': [],
      };
      final replies = Completer<MusicCommentPage>();
      final longQuote = List.generate(9, (i) => '引用第 $i 行 🎵').join('\n');
      await tester.pumpWidget(
        MaterialApp(
          home: MusicCommentsPage(
            track: track,
            loader: (_, _, _, {replyContext}) async => replyContext == null
                ? MusicCommentPage([
                    comment(
                      'root',
                      'Root body',
                      replyCount: 2,
                      replyContext: {'thread': 'root'},
                    ),
                  ], null)
                : replies.future,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('2 条回复'));
      await tester.pump(const Duration(milliseconds: 300));
      replies.complete(
        MusicCommentPage([
          for (var i = 0; i < 2; i++)
            MusicComment.fromJson({
              ...item('reply-$i', 'Reply body $i'),
              'quote': item('parent-$i', i == 0 ? 'Quoted body 0' : longQuote),
            }),
        ], null),
      );
      await tester.pumpAndSettle();
      for (var i = 0; i < 2; i++) {
        expect(find.text(i == 0 ? 'Quoted body 0' : longQuote), findsOneWidget);
        expect(find.text('Author parent-$i'), findsOneWidget);
      }
      expect(find.byType(ErrorWidget), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('展开全文'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('展开全文'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(SelectableText, longQuote), findsOneWidget);
      expect(find.byType(ErrorWidget), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('2 条回复'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('2 条回复'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('2 条回复'));
      await tester.pumpAndSettle();
      expect(find.text('Quoted body 0'), findsOneWidget);
      expect(find.text('收起全文'), findsOneWidget);
      expect(find.byType(ErrorWidget), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('nested replies retain readable width with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Map<String, dynamic> item(String id, List<Map<String, dynamic>> replies) =>
        {
          'id': id,
          'nickName': 'Author $id',
          'avatar': '',
          'comment': 'Body $id',
          'like': null,
          'createAt': null,
          'location': '',
          'replies': replies,
        };
    var branch = item('leaf', []);
    for (var i = 0; i < 6; i++) {
      branch = item('level-$i', [branch]);
    }
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: MusicCommentsPage(
          track: track,
          loader: (_, _, _, {replyContext}) async =>
              MusicCommentPage([MusicComment.fromJson(branch)], null),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (var i = 0; i < 6; i++) {
      final toggle = find.text('1 条回复').last;
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
    }
    expect(find.text('Body leaf'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
