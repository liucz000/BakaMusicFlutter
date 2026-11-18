import 'support/local_collection_setup.dart';
import 'support/local_favorite_action.dart';

import 'dart:async';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/features/local_music/local_folders_page.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'local_track_list_test.dart' show Library, entry;

class Folders extends Library {
  final snapshots = <(String, String)>[];
  bool tooLarge = false;
  @override
  Future<LocalPlaylistPlayback> folderPlayback(
    String source,
    String directoryId,
  ) {
    snapshots.add((source, directoryId));
    if (tooLarge) throw RustBridgeException('local_library_folder_too_large');
    return super.favoritesPlayback();
  }

  final cursors = <String?>[];
  final members = <(String, String, String?)>[];
  bool failPage = false;
  @override
  Future<List<LocalFolder>> foldersPage(
    String source, {
    String? afterId,
    int limit = 50,
  }) async {
    cursors.add(afterId);
    if (failPage) throw StateError('private/path');
    return List.generate(
      afterId == null ? 50 : 1,
      (i) => LocalFolder.fromJson({
        'directoryId': afterId == null ? 'opaque-$i' : 'last-key',
        'relativeDirectory': afterId == null
            ? (i == 0 ? '' : 'Folder $i')
            : 'Last folder',
        'trackCount': 51,
      }),
    );
  }

  @override
  Future<List<LocalMetadataEntry>> folderTracks(
    String source,
    String directoryId, {
    String? afterId,
    int limit = 50,
  }) async {
    members.add((source, directoryId, afterId));
    return afterId == null
        ? List.generate(50, (i) => entry('$i'))
        : [entry('last', favorite: favorites.contains('last'))];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeLocalCollectionPlayer);
  testWidgets('leaving folder while snapshot loads cannot replace queue', (
    tester,
  ) async {
    final lib = Folders()..snapshotPending = Completer<LocalPlaylistPlayback>();
    final queues = <List<Track>>[];
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: LocalFoldersPage(
            library: lib,
            source: 's',
            onPlay: (_) async {},
            onPlayQueue: (tracks, {int startIndex = 0}) async =>
                queues.add(tracks),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('根目录'));
    await tester.pumpAndSettle();
    await tester.tap(collectionPlayAll());
    await tester.pump();
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    lib.snapshotPending!.complete(await Library().favoritesPlayback());
    await tester.pumpAndSettle();
    expect(queues, isEmpty);
    expect(find.text('开始播放'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'folder queue confirmation preserves native order and blocks offline or empty playback',
    (tester) async {
      final lib = Folders();
      final queues = <List<Track>>[];
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: LocalFoldersPage(
              library: lib,
              source: 's',
              onPlay: (_) async {},
              onPlayQueue: (tracks, {int startIndex = 0}) async =>
                  queues.add(tracks),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('根目录'));
      await tester.pumpAndSettle();
      final button = collectionPlayAll();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(lib.snapshots.single, ('s', 'opaque-0'));
      expect(find.textContaining('60 首歌曲，跳过 2 首'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(queues, isEmpty);
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.text('开始播放'));
      await tester.pumpAndSettle();
      expect(
        queues.single.map((t) => t.id),
        List.generate(60, (i) => 'track-$i'),
      );
      expect(queues.single.every((t) => t.isLocal), isTrue);
      expect(queues.single.last.raw['assetId'], '59');
      await tester.tap(button);
      await tester.pumpAndSettle();
      lib.offline = true;
      await tester.tap(find.text('开始播放'));
      await tester.pumpAndSettle();
      expect(queues, hasLength(1));
      lib.emptySnapshot = true;
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('文件夹曲目为空或来源暂不可用，当前队列保持不变。'), findsOneWidget);
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      lib.tooLarge = true;
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('文件夹曲目过多，请选择单曲播放。当前队列保持不变。'));
      expect(find.text('文件夹曲目过多，请选择单曲播放。当前队列保持不变。'), findsOneWidget);
      expect(queues, hasLength(1));
    },
  );

  testWidgets(
    'folder directory pages and detail retains exact group for favorite and play',
    (tester) async {
      final lib = Folders();
      final played = <Track>[];
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: LocalFoldersPage(
              library: lib,
              source: 's',
              onPlay: (t) async => played.add(t),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await reachCollectionEnd(tester);
      await tester.pumpAndSettle();
      expect(lib.cursors.last, 'opaque-49');
      await tapCollectionText(tester, 'Last folder');
      await tester.pumpAndSettle();
      expect(lib.members.last, ('s', 'last-key', null));
      expect(find.byType(TextField), findsNothing);
      await reachCollectionEnd(tester);
      await tester.pumpAndSettle();
      expect(lib.members.last, ('s', 'last-key', '49'));

      await tapLocalFavorite(tester, '收藏');
      await tester.pumpAndSettle();
      expect(lib.members.last, ('s', 'last-key', '49'));
      await tester.ensureVisible(find.byTooltip('播放').last);
      await tester.tap(find.byTooltip('播放').last);
      await tester.pumpAndSettle();
      expect(played.single.id, 'track-last');
      expect(played.single.isLocal, isTrue);
      expect(played.single.raw['assetId'], 'last');
      lib.offline = true;
      await tester.tap(find.byTooltip('播放').last);
      await tester.pumpAndSettle();
      expect(played, hasLength(1));
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      await refreshCollection(tester);
      await tester.pumpAndSettle();
      expect(lib.cursors, contains(null));
      lib.failPage = true;
      await refreshCollection(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('private/path'), findsNothing);
      lib.failPage = false;
      await tester.tap(find.text('读取失败，点击重试'));
      await tester.pumpAndSettle();
      expect(lib.cursors.last, 'opaque-49');
      expect(lib.requests, isEmpty);
      expect(lib.searchRequests, isEmpty);
    },
  );
}
