import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/data/model/music_comment.dart';
import 'package:baka_music/features/comments/music_comments_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

MusicComment comment(
  String id,
  String content, {
  List<Map<String, dynamic>> replies = const [],
}) => MusicComment.fromJson({
  'id': id,
  'nickName': 'Listener',
  'avatar': '',
  'comment': content,
  'like': 3,
  'createAt': null,
  'location': '',
  'replies': replies,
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
            loader: (_, page) async {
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
          loader: (_, _) async => const MusicCommentPage([], null),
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
    expect(find.text('当前歌曲的插件暂不支持评论'), findsOneWidget);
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
          loader: (_, _) async => MusicCommentPage([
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
              loader: (_, page) async {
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
}
