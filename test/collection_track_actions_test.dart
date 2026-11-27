import 'dart:async';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/local_collection_setup.dart';

Future<void> _waitFor(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 200 && !ready(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(ready(), isTrue, reason: 'track action must complete');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeLocalCollectionPlayer);

  for (final shrink in [false, true]) {
    testWidgets(
      'remove targets the opened song after a ${shrink ? 'shrinking' : 'reordered'} refresh',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(400, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final revision = ValueNotifier(0);
        addTearDown(revision.dispose);
        final original = List.generate(
          3,
          (i) => Track(providerId: 'fixture', id: i, title: 'Song $i'),
        );
        var tracks = List.of(original);
        final removed = <Track>[];
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              home: CollectionPage(
                entity: const MusicEntity(
                  providerId: 'fixture',
                  kind: SearchKind.sheet,
                  raw: {'id': 'menu-refresh', 'title': 'Playlist'},
                ),
                localLoader: () async => List.of(tracks),
                localRevision: revision,
                removeTrack: (track) async {
                  removed.add(track);
                  tracks.removeWhere((item) => item.id == track.id);
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        CollectionView view() =>
            tester.widget<CollectionView>(find.byType(CollectionView));
        final selected = shrink ? original.last : original.first;
        final row = tester
            .widgetList<MusicTrackTile>(find.byType(MusicTrackTile))
            .singleWhere((tile) => tile.track.id == selected.id);
        var finished = false;
        final menu = (row.onMore! as dynamic)() as Future<void>;
        unawaited(menu.then((_) => finished = true));
        await _waitFor(tester, () => find.text('从列表移除').evaluate().isNotEmpty);
        await tester.pumpAndSettle();

        // Simulate an imported playlist syncing while its song menu is open.
        tracks = shrink ? [original.first] : original.reversed.toList();
        revision.value++;
        await tester.pumpAndSettle();
        expect(view().tracks.map((track) => track.id), tracks.map((t) => t.id));
        expect(find.text('从列表移除'), findsOneWidget);
        await tester.ensureVisible(find.text('从列表移除'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('从列表移除'));
        await _waitFor(tester, () => finished);
        await tester.pumpAndSettle();

        expect(removed, [same(selected)]);
        expect(view().tracks.map((track) => track.id), shrink ? [0] : [2, 1]);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('leaving during removal completes without reloading the page', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final release = Completer<void>();
    addTearDown(() {
      if (!release.isCompleted) release.complete();
    });
    final track = Track(providerId: 'fixture', id: 1, title: 'Pending removal');
    var loads = 0, removals = 0;
    Track? removed;
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: CollectionPage(
            entity: const MusicEntity(
              providerId: 'fixture',
              kind: SearchKind.sheet,
              raw: {'id': 'pending-removal', 'title': 'Playlist'},
            ),
            localLoader: () async {
              loads++;
              return [track];
            },
            removeTrack: (selected) async {
              removed = selected;
              removals++;
              await release.future;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    var finished = false;
    final row = tester.widget<MusicTrackTile>(find.byType(MusicTrackTile));
    final menu = (row.onMore! as dynamic)() as Future<void>;
    unawaited(menu.then((_) => finished = true));
    await _waitFor(tester, () => find.text('从列表移除').evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('从列表移除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从列表移除'));
    await _waitFor(tester, () => removals == 1);
    expect(finished, isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    release.complete();
    await _waitFor(tester, () => finished);
    expect(removals, 1);
    expect(removed, same(track));
    expect(loads, 1);
    expect(tester.takeException(), isNull);
  });
}
