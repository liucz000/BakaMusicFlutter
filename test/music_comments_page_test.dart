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
  final track = Track(platform: 'fixture', id: 42, title: 'Song');

  testWidgets(
    'pagination retries same page, deduplicates and refreshes after end',
    (tester) async {
      final calls = <int>[];
      var failPage = true;
      var failRefresh = false;
      await tester.pumpWidget(
        MaterialApp(
          home: MusicCommentsPage(
            track: track,
            loader: (_, page) async {
              calls.add(page);
              if (page == 2 && failPage) {
                failPage = false;
                throw StateError('offline');
              }
              if (page == 1 && failRefresh) {
                failRefresh = false;
                throw StateError('offline');
              }
              return page == 1
                  ? MusicCommentPage([comment('1', 'First')], false)
                  : MusicCommentPage([
                      comment('1', 'First'),
                      comment('2', 'Second'),
                    ], true);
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
      expect(calls, [1, 2, 2]);
      expect(find.text('First'), findsOneWidget);
      expect(find.text('Second'), findsOneWidget);
      failRefresh = true;
      await tester.tap(find.byTooltip('刷新评论'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('重试'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(calls, [1, 2, 2, 1, 1]);
      expect(find.text('Second'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('empty and unsupported states', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MusicCommentsPage(
          track: track,
          loader: (_, _) async => const MusicCommentPage([], true),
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
          ], true),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 条回复'));
    await tester.pumpAndSettle();
    expect(find.text('A reply'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
