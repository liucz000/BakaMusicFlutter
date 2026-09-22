import 'dart:async';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

LocalMetadataEntry entry(String id, {bool available = true}) =>
    LocalMetadataEntry.fromJson({
      'asset': {
        'id': id,
        'trackId': 'track-$id',
        'sourceId': 's',
        'available': available,
        'metadataRevision': 0,
        'observed': {'locator': 'private/$id.flac', 'size': 1, 'modifiedMs': 0},
      },
      'metadata': null,
      'stale': true,
    });

class Library extends Fake implements LocalLibraryService {
  final requests = <(String, String?, int)>[];
  final searchRequests = <(String, String, String?, int)>[];
  bool failing = false;
  bool offline = false;
  Completer<List<LocalMetadataEntry>>? pending;
  @override
  Future<LocalSource> source(String id) async => LocalSource.fromJson({
    'id': id,
    'label': 'Source $id',
    'kind': 'directory',
    'grantRef': 'fixture',
    'availability': offline ? 'offline' : 'available',
    'generation': '1',
  });
  @override
  Future<List<LocalMetadataEntry>> metadataPage(
    String source, {
    String? afterId,
    int limit = 100,
  }) async {
    requests.add((source, afterId, limit));
    if (failing) throw StateError('private/path');
    if (pending != null) return pending!.future;
    if (source == 'other') return [entry('other')];
    if (afterId != null) return [entry('last', available: false)];
    return List.generate(50, (i) => entry('$i'));
  }

  @override
  Future<List<LocalMetadataEntry>> searchMetadata(
    String source,
    String query, {
    String? afterId,
    int limit = 100,
  }) async {
    searchRequests.add((source, query, afterId, limit));
    if (afterId != null) return [entry('search-next', available: false)];
    return List.generate(50, (i) => entry('search-$i'));
  }
}

Widget host(
  Library library, {
  String source = 's',
  Future<void> Function(Track)? play,
  int revision = 0,
}) => MiuixSystemTheme(
  child: MaterialApp(
    home: Scaffold(
      body: LocalTrackList(
        library: library,
        source: source,
        revision: revision,
        onPlay: play ?? (_) async {},
      ),
    ),
  ),
);

void main() {
  testWidgets(
    'bounded paging retries same cursor and sends stable local identity',
    (tester) async {
      final library = Library();
      Track? played;
      await tester.pumpWidget(
        host(
          library,
          play: (track) async {
            played = track;
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(library.requests.single, ('s', null, 50));
      await tester.tap(find.text('播放').first);
      await tester.pumpAndSettle();
      expect(played?.id, 'track-0');
      expect(played?.raw, {'assetId': '0'});
      expect(played?.isLocal, isTrue);
      library.failing = true;
      await tester.tap(find.text('下一页'));
      await tester.pumpAndSettle();
      expect(find.text('曲目读取失败，请重试。'), findsOneWidget);
      expect(find.textContaining('private/path'), findsNothing);
      library.failing = false;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(library.requests.last, ('s', '49', 50));
      expect(find.text('文件缺失'), findsOneWidget);
      expect(
        tester
            .widget<MiuixTextButton>(find.widgetWithText(MiuixTextButton, '播放'))
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('上一页'));
      await tester.pumpAndSettle();
      expect(library.requests.last, ('s', null, 50));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'old source response cannot replace new source and offline blocks play',
    (tester) async {
      final library = Library()
        ..pending = Completer<List<LocalMetadataEntry>>();
      final old = library.pending!;
      await tester.pumpWidget(host(library));
      await tester.pump();
      library.pending = null;
      library.offline = true;
      await tester.pumpWidget(host(library, source: 'other'));
      await tester.pumpAndSettle();
      old.complete([entry('old')]);
      await tester.pumpAndSettle();
      expect(find.text('Source other'), findsOneWidget);
      expect(find.text('来源离线'), findsOneWidget);
      expect(
        tester
            .widget<MiuixTextButton>(find.widgetWithText(MiuixTextButton, '播放'))
            .onPressed,
        isNull,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('search is debounced and preserves the keyset cursor', (
    tester,
  ) async {
    final library = Library();
    await tester.pumpWidget(host(library));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('local-library-search')), 'music');
    await tester.pump(const Duration(milliseconds: 249));
    expect(library.searchRequests, isEmpty);
    await tester.pump(const Duration(milliseconds: 2));
    await tester.pumpAndSettle();
    expect(library.searchRequests, [('s', 'music', null, 50)]);

    await tester.tap(find.text('下一页'));
    await tester.pumpAndSettle();
    expect(library.searchRequests.last, ('s', 'music', 'search-49', 50));
    expect(find.text('文件缺失'), findsOneWidget);

    await tester.tap(find.byTooltip('清除'));
    await tester.pump(const Duration(milliseconds: 251));
    await tester.pumpAndSettle();
    expect(library.requests.last, ('s', null, 50));
  });

  testWidgets('play errors stay inline and 200 percent narrow layout fits', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final library = Library();
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(2)),
            child: Scaffold(
              body: LocalTrackList(
                library: library,
                source: 'other',
                onPlay: (_) async {
                  throw StateError('private/path');
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('播放'));
    await tester.tap(find.text('播放'));
    await tester.pumpAndSettle();
    expect(find.text('本地播放失败，请检查文件和目录访问状态。'), findsOneWidget);
    expect(find.textContaining('private/path'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
