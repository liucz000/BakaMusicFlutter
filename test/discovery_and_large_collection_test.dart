import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scroll_to_index/scroll_to_index.dart';

import 'dart:convert';

void main() {
  test('hot search accepts plugin shapes, deduplicates and never manufactures words', () {
    expect(
      parseHotSearchWords({
        'items': [
          {'searchWord': '晚风'},
          {'first': '夏天'},
          '晚风',
          '',
          {'other': 1},
        ],
      }),
      ['晚风', '夏天'],
    );
    expect(parseHotSearchWords(null), isEmpty);
    expect(
      parseHotSearchWords({
        'items': [
          {'keyword': '月光'},
        ],
        'nextCursor': null,
      }),
      ['月光'],
    );
  });
  test('quality badge uses per-track DB > VN > HR > SQ > HQ tiers', () {
    Track t(Map<String, dynamic> raw) =>
        Track(providerId: 'p', id: 1, title: 'song', raw: raw);
    expect(trackQualityBadge(t({})), isNull);
    for (final entry in <String, String?>{
      'vinyl': 'VN',
      'dolby': 'DB',
      'hires': 'HR',
      'flac24bit': 'HR',
      'master': null,
      'dts': null,
      'atmos': null,
      'atmos_plus': null,
      'atmos_pro': null,
    }.entries) {
      final quality = entry.key;
      expect(
        trackQualityBadge(
          t({
            'qualities': {quality: {}},
          }),
        ),
        entry.value,
      );
      expect(
        trackQualityBadge(
          t({
            'source': {quality: {}},
          }),
        ),
        entry.value,
      );
    }
    expect(
      trackQualityBadge(
        t({
          'qualities': {'dolby': {}, 'hires': {}, 'flac24bit': {}},
          'source': {'vinyl': {}, 'flac': {}, '320k': {}},
        }),
      ),
      'DB',
    );
    expect(
      trackQualityBadge(
        t({
          'qualities': {'hires': {}, 'flac': {}},
          'source': {'vinyl': {}},
        }),
      ),
      'VN',
    );
    expect(
      trackQualityBadge(
        t({
          'qualities': {'master': {}, 'atmos_pro': {}, 'dts': {}},
          'source': {'flac': {}},
        }),
      ),
      'SQ',
    );
    expect(
      trackQualityBadge(
        t({
          'qualities': {'320k': {}},
        }),
      ),
      'HQ',
    );
    expect(
      trackQualityBadge(
        t({
          'qualities': {'320k': {}, 'flac': {}},
        }),
      ),
      'SQ',
    );
    expect(
      trackQualityBadge(
        t({
          'qualities': {'hires': {}, 'master': {}, 'flac': {}},
        }),
      ),
      'HR',
    );
  });
  test(
    'large library JSON decode preserves numeric IDs off UI isolate',
    () async {
      final rows = List.generate(
        1000,
        (i) => <String, Object?>{
          'provider_id': 'fixture',
          'track_json': jsonEncode({
            'providerId': 'fixture',
            'kind': 'music',
            'id': i,
            'title': 'Song $i',
            'qualities': {'hires': {}},
          }),
        },
      );
      final tracks = await decodeLibraryTracks(rows);
      expect(tracks, hasLength(1000));
      expect(tracks.last.id, 999);
    },
  );
  for (final count in [750, 3000, 6000]) {
    testWidgets(
      '$count tracks build lazily rather than expanding a song column',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        var built = 0;
        final controller = AutoScrollController();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              home: Scaffold(
                body: CollectionView(
                  controller: controller,
                  title: 'Large playlist',
                  subtitle: 'Performance fixture',
                  count: count,
                  loadedCount: count,
                  itemCount: count,
                  onBack: () {},
                  onRefresh: () {},
                  onPlay: () {},
                  itemBuilder: (context, i) {
                    built++;
                    return SizedBox(height: 76, child: Text('TRACK $i'));
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          built,
          lessThan(25),
          reason: 'Only viewport and cache items should be constructed',
        );
        final initial = built;
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -800));
        await tester.pumpAndSettle();
        expect(built, lessThan(initial + 40));
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('scrolling 6000 songs reuses rows already in the viewport', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AutoScrollController();
    addTearDown(controller.dispose);
    final builds = <int, int>{};
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CollectionView(
            controller: controller,
            title: '6000 songs',
            subtitle: '',
            count: 6000,
            loadedCount: 6000,
            itemCount: 6000,
            onBack: () {},
            onRefresh: () {},
            itemBuilder: (_, i) {
              builds.update(i, (count) => count + 1, ifAbsent: () => 1);
              return SizedBox(height: 76, child: Text('SONG $i'));
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    controller.jumpTo(800);
    await tester.pumpAndSettle();
    final initial = Map.of(builds);
    for (var frame = 0; frame < 20; frame++) {
      controller.jumpTo(801.0 + frame);
      await tester.pump();
    }
    final rebuilt = builds.entries
        .where((e) => initial.containsKey(e.key))
        .fold(0, (total, e) => total + e.value - initial[e.key]!);
    debugPrint(
      '6000 songs: rebuilt $rebuilt cached rows over 20 scroll frames',
    );
    expect(
      rebuilt,
      0,
      reason: 'Scroll layout must not rebuild cached song rows',
    );
    expect(tester.takeException(), isNull);
  });
}
