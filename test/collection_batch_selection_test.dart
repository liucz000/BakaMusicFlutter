import 'package:baka_music/services/plugin_discovery.dart';
import 'package:baka_music/ui/adaptive/adaptive_dialog.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dart:async';

import 'support/local_collection_setup.dart';
import 'local_track_list_test.dart' as local_fixture;

import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/features/local_music/local_playback_intent.dart';

class _HeldFavorites extends local_fixture.Library {
  final calls = <String>[];
  @override
  Future<void> setFavorite({
    required String trackId,
    required String assetId,
    required bool favorite,
  }) {
    calls.add(trackId);
    return super.setFavorite(
      trackId: trackId,
      assetId: assetId,
      favorite: favorite,
    );
  }
}

void main() {
  setUpAll(initializeLocalCollectionPlayer);

  for (final local in [false, true]) {
    testWidgets(
      '${local ? 'local' : 'online'} song swipe ranges are paired and clicks stay independent',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final library = _HeldFavorites()
          ..favorites.addAll(['a', 'b', 'c', 'd', 'e']);
        final release = Completer<void>();
        final tracks = List.generate(
          5,
          (i) => Track(providerId: 'fixture', id: i, title: 'Song $i'),
        );
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              home: local
                  ? LocalTrackList(
                      library: library,
                      source: null,
                      collectionDetail: true,
                      onPlay: (_) async {},
                    )
                  : CollectionPage(
                      entity: const MusicEntity(
                        providerId: 'fixture',
                        kind: SearchKind.sheet,
                        raw: {'id': 'range-fixture', 'title': 'Playlist'},
                      ),
                      localLoader: () async => tracks,
                      removeTrack: (_) => release.future,
                    ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        CollectionView view() =>
            tester.widget<CollectionView>(find.byType(CollectionView));
        view().onSelectionStart!();
        await tester.pumpAndSettle();
        Finder row(int index) => find.byType(MusicTrackTile).at(index);
        Future<void> swipe(int index) async {
          await tester.ensureVisible(row(index));
          await tester.drag(row(index), const Offset(-36, 7));
          await tester.pumpAndSettle();
        }

        await tester.tap(row(4));
        await tester.pump();
        await swipe(0);
        expect(view().selectedCount, 2, reason: 'Click does not start a range');
        await swipe(2);
        expect(
          view().selectedCount,
          4,
          reason: 'Inclusive range preserves independent selection',
        );
        await swipe(4);
        expect(
          view().selectedCount,
          3,
          reason: 'Selected start deselects immediately',
        );
        await swipe(3);
        expect(
          view().selectedCount,
          3,
          reason: 'Reverse deselection never selects a previously unselected endpoint',
        );
        for (var i = 0; i < 5; i++) {
          expect(tester.widget<MusicTrackTile>(row(i)).selected, i < 3);
        }
        await swipe(0);
        await tester.tap(
          row(0),
        ); // Restore start manually, keep deselect intent.
        await tester.tap(
          row(1),
        ); // A hole must remain deselected across the range.
        await tester.pumpAndSettle();
        await swipe(2);
        expect(
          view().selectedCount,
          0,
          reason: 'The entire mixed range is cleared',
        );
        await swipe(4);
        await swipe(4);
        expect(
          view().selectedCount,
          1,
          reason: 'Same endpoint finishes a selecting pair',
        );
        await swipe(4);
        await swipe(4);
        expect(
          view().selectedCount,
          0,
          reason: 'Same endpoint also finishes a clearing pair',
        );
        view().onSelectAll!();
        await tester.pumpAndSettle();
        await swipe(4);
        view().onSelectAll!(); // Clear pending deselect anchor while selecting all.
        await tester.pumpAndSettle();
        await swipe(3);
        expect(
          view().selectedCount,
          4,
          reason: 'Select-all resets the pending pair',
        );
        await swipe(1);
        expect(view().selectedCount, 2);
        for (var i = 0; i < 5; i++) {
          expect(
            tester.widget<MusicTrackTile>(row(i)).selected,
            i == 0 || i == 4,
          );
        }
        view().onSelectionDone!();
        await tester.pumpAndSettle();
        view().onSelectionStart!();
        await tester.pumpAndSettle();
        await swipe(3);
        expect(
          view().selectedCount,
          1,
          reason: 'New selection clears the anchor',
        );
        if (local) library.favoritePending = release;
        final pending = view().onBatchRemove!();
        await tester.pump();
        expect(view().selectionBusy, isTrue);
        // Busy input must leave both selection and the range endpoint unchanged.
        await tester.drag(row(0), const Offset(-160, 0));
        await tester.pump();
        await tester.tap(row(1));
        await tester.pump();
        expect(view().selectedCount, 1);
        release.complete();
        await pending;
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final hide in [true, false]) {
    testWidgets(
      'local favorite batch retires on ${hide ? 'hide' : 'intent change'}',
      (tester) async {
        final library = _HeldFavorites()..favorites.addAll(['a', 'b']);
        final release = Completer<void>();
        library.favoritePending = release;
        var visible = true;
        var revision = 0;
        late StateSetter updateOwner;
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              home: StatefulBuilder(
                builder: (context, update) {
                  updateOwner = update;
                  return LocalPlaybackIntent(
                    revision: revision,
                    child: TickerMode(
                      enabled: visible,
                      child: LocalTrackList(
                        library: library,
                        source: null,
                        collectionDetail: true,
                        onPlay: (_) async {},
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        CollectionView view() =>
            tester.widget<CollectionView>(find.byType(CollectionView));
        view().onSelectionStart!();
        await tester.pump();
        view().onSelectAll!();
        await tester.pump();
        final pending = view().onBatchRemove!();
        await tester.pump();
        expect(library.calls, ['track-a']);
        updateOwner(() {
          if (hide) {
            visible = false;
          } else {
            revision++;
          }
        });
        await tester.pump();
        release.complete();
        await pending;
        await tester.pump();
        expect(library.calls, ['track-a']);
        expect(library.favorites, {'b'});
        expect(view().selecting, isFalse);
        expect(view().selectionBusy, isFalse);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('hidden collection retires a held batch before another removal', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final release = Completer<void>();
    var visible = true;
    late StateSetter updateVisibility;
    final calls = <Object?>[];
    final tracks = List.generate(
      2,
      (i) => Track(providerId: 'fixture', id: i, title: 'Song $i'),
    );
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: StatefulBuilder(
            builder: (context, update) {
              updateVisibility = update;
              return TickerMode(
                enabled: visible,
                child: CollectionPage(
                  entity: const MusicEntity(
                    providerId: 'fixture',
                    kind: SearchKind.sheet,
                    raw: {'id': 'held-batch', 'title': 'Playlist'},
                  ),
                  localLoader: () async => tracks,
                  removeTrack: (track) async {
                    calls.add(track.id);
                    await release.future;
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    CollectionView view() =>
        tester.widget<CollectionView>(find.byType(CollectionView));
    view().onSelectionStart!();
    await tester.pump();
    view().onSelectAll!();
    await tester.pump();
    final pending = view().onBatchRemove!();
    await tester.pump();
    expect(calls, [0]);
    updateVisibility(() => visible = false);
    await tester.pump();
    release.complete();
    await pending;
    await tester.pump();
    expect(calls, [0]);
    expect(view().selecting, isFalse);
    expect(view().selectionBusy, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'collection selection freezes typed identities and retains failed removals',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final numeric = Track(providerId: 'fixture', id: 1, title: 'Number');
      final text = Track(providerId: 'fixture', id: '1', title: 'String');
      var tracks = [numeric, text];
      final revision = ValueNotifier(0);
      addTearDown(revision.dispose);
      final removed = <Track>[];
      var changed = 0;
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: CollectionPage(
              entity: const MusicEntity(
                providerId: 'fixture',
                kind: SearchKind.sheet,
                raw: {'id': 'batch-fixture', 'title': 'Playlist'},
              ),
              localLoader: () async => tracks,
              localRevision: revision,
              onTracksChanged: () async => changed++,
              removeTrack: (track) async {
                if (track.id is String) throw StateError('held failure');
                removed.add(track);
                tracks = tracks
                    .where((item) => !identical(item, track))
                    .toList();
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      CollectionView view() =>
          tester.widget<CollectionView>(find.byType(CollectionView));
      view().onSelectionStart!();
      await tester.pump();
      tracks = [text, numeric];
      revision.value++;
      await tester.pumpAndSettle();
      expect(view().tracks, [numeric, text]);
      view().onSelectAll!();
      await tester.pump();
      expect(view().selectedCount, 2);
      await view().onBatchRemove!();
      await tester.pumpAndSettle();
      expect(removed, [numeric]);
      expect(changed, 1, reason: 'Parent reload runs once for a batch');
      expect(view().tracks, [text]);
      expect(view().selectedCount, 1);
      expect(view().selecting, isTrue);
      expect(view().selectionBusy, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'title selection freezes actions and consumes confirmation back $scale',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        var selecting = false;
        var selected = false;
        var plays = 0;
        var removes = 0;
        final track = Track(providerId: 'fixture', id: 1, title: 'Song');
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Scaffold(
                body: MiuixPopupScope(
                  establishRoot: true,
                  child: MiuixPopupHost(
                    child: StatefulBuilder(
                      builder: (context, update) => CollectionView(
                        title: 'Playlist',
                        subtitle: 'Collection',
                        count: 5,
                        loadedCount: 1,
                        itemCount: 1,
                        tracks: [track],
                        onBack: () {},
                        onRefresh: () {},
                        sort: 'title',
                        onSort: (_) {},
                        selecting: selecting,
                        selectedCount: selected ? 1 : 0,
                        selectionLimited: true,
                        onSelectionStart: () => update(() => selecting = true),
                        onSelectionDone: () => update(() {
                          selecting = false;
                          selected = false;
                        }),
                        onSelectAll: () => update(() => selected = !selected),
                        onBatchRemove: () async {
                          removes++;
                        },
                        itemBuilder: (_, i) => MusicTrackTile(
                          track: track,
                          selecting: selecting,
                          selected: selected,
                          onToggleSelected: () =>
                              update(() => selected = !selected),
                          onTap: () => plays++,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final entry = find.byKey(const ValueKey('collection-selection-entry'));
        await tester.ensureVisible(entry);
        await tester.longPress(entry);
        await tester.pumpAndSettle();
        expect(selecting, isTrue);
        expect(find.byTooltip('排序'), findsNothing);
        await tester.ensureVisible(find.byType(MusicTrackTile));
        await tester.tap(find.byType(MusicTrackTile));
        await tester.pumpAndSettle();
        expect(selected, isTrue);
        expect(plays, 0);
        final remove = find.byKey(const ValueKey('collection-batch-remove'));
        await tester.ensureVisible(remove);
        await tester.tap(remove);
        await tester.pumpAndSettle();
        expect(find.byType(AdaptiveOverlayDialog), findsOneWidget);
        expect(removes, 0);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(selecting, isTrue);
        expect(removes, 0);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(selecting, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
