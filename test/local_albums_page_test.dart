import 'package:baka_music/features/local_music/local_albums_page.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'local_track_list_test.dart' show Library, entry;

class Albums extends Library {
  final cursors = <String?>[];
  final members = <(String, String, String?)>[];
  bool failPage = false;
  @override
  Future<List<LocalAlbumGroup>> albumGroupsPage(
    String source, {
    String? afterKey,
    int limit = 50,
  }) async {
    cursors.add(afterKey);
    if (failPage) throw StateError('private/path');
    return List.generate(
      afterKey == null ? 50 : 1,
      (i) => LocalAlbumGroup.fromJson({
        'key': afterKey == null ? 'opaque-$i' : 'last-key',
        'candidate': {
          'kind': 'tagged',
          'sourceId': source,
          'album': afterKey == null ? 'album $i' : 'last album',
          'albumArtists': ['various'],
        },
        'displayAlbum': afterKey == null ? 'Album $i' : 'Last album',
        'displayAlbumArtists': ['Various'],
        'trackCount': 51,
      }),
    );
  }

  @override
  Future<List<LocalMetadataEntry>> albumGroupTracks(
    String source,
    String key, {
    String? afterId,
    int limit = 50,
  }) async {
    members.add((source, key, afterId));
    return afterId == null
        ? List.generate(50, (i) => entry('$i'))
        : [entry('last', favorite: favorites.contains('last'))];
  }
}

void main() {
  testWidgets(
    'album directory pages and detail retains exact group for favorite and play',
    (tester) async {
      final lib = Albums();
      final played = <Track>[];
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: LocalAlbumsPage(
              library: lib,
              source: 's',
              onPlay: (t) async => played.add(t),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('下一页'));
      await tester.pumpAndSettle();
      expect(lib.cursors.last, 'opaque-49');
      await tester.tap(find.text('Last album'));
      await tester.pumpAndSettle();
      expect(lib.members.last, ('s', 'last-key', null));
      expect(find.byType(TextField), findsNothing);
      await tester.tap(find.text('下一页'));
      await tester.pumpAndSettle();
      expect(lib.members.last, ('s', 'last-key', '49'));
      await tester.ensureVisible(find.byTooltip('收藏'));
      await tester.tap(find.byTooltip('收藏'));
      await tester.pumpAndSettle();
      expect(lib.members.last, ('s', 'last-key', '49'));
      await tester.ensureVisible(find.text('播放'));
      await tester.tap(find.text('播放'));
      await tester.pumpAndSettle();
      expect(played.single.id, 'track-last');
      expect(played.single.isLocal, isTrue);
      expect(played.single.raw['assetId'], 'last');
      lib.offline = true;
      await tester.tap(find.text('播放'));
      await tester.pumpAndSettle();
      expect(played, hasLength(1));
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('刷新'));
      await tester.pumpAndSettle();
      expect(lib.cursors.last, isNull);
      lib.failPage = true;
      await tester.tap(find.text('下一页'));
      await tester.pumpAndSettle();
      expect(find.textContaining('private/path'), findsNothing);
      lib.failPage = false;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(lib.cursors.last, 'opaque-49');
      expect(lib.requests, isEmpty);
      expect(lib.searchRequests, isEmpty);
    },
  );
}
