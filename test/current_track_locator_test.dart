import 'dart:collection';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/widgets/current_track_locator.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scroll_to_index/scroll_to_index.dart';

class _CountingTracks extends ListBase<Track> {
  _CountingTracks(this.items);

  final List<Track> items;
  int searches = 0;

  @override
  int get length => items.length;
  @override
  set length(int value) => items.length = value;
  @override
  Track operator [](int index) => items[index];
  @override
  void operator []=(int index, Track value) => items[index] = value;
  @override
  int indexWhere(bool Function(Track) test, [int start = 0]) {
    searches++;
    return super.indexWhere(test, start);
  }
}

class _CountingCurrent extends ValueNotifier<Track?> {
  _CountingCurrent(super.value);
  int listeners = 0;

  @override
  void addListener(VoidCallback listener) {
    listeners++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    listeners--;
    super.removeListener(listener);
  }
}

void main() {
  final current = ValueNotifier<Track?>(null);
  final tracks = List.generate(
    3000,
    (i) => Track(providerId: 'test', id: i, title: 'Song $i'),
  );
  final button = find.byTooltip('定位当前播放歌曲');

  testWidgets(
    'locator owns one current listener and transfers it on replacement',
    (tester) async {
      final first = _CountingCurrent(tracks.first);
      final second = _CountingCurrent(tracks.last);
      final scroll = AutoScrollController();
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      addTearDown(scroll.dispose);
      Future<void> show(ValueListenable<Track?>? value) async {
        await tester.pumpWidget(
          MaterialApp(
            home: CurrentTrackLocator(
              controller: scroll,
              tracks: tracks,
              currentTrack: value,
              highlightCurrentTrack: true,
              child: const SizedBox.expand(),
            ),
          ),
        );
      }

      await show(first);
      expect(first.listeners, 1);
      first.value = tracks[10];
      await tester.pump();
      expect(
        tester
            .widget<CurrentTrackPresentation>(
              find.byType(CurrentTrackPresentation),
            )
            .isCurrent(tracks[10]),
        isTrue,
      );
      await show(second);
      expect(first.listeners, 0);
      expect(second.listeners, 1);
      expect(
        tester
            .widget<CurrentTrackPresentation>(
              find.byType(CurrentTrackPresentation),
            )
            .isCurrent(tracks.last),
        isTrue,
      );
      second.value = null;
      await tester.pump();
      expect(
        tester
            .widget<CurrentTrackPresentation>(
              find.byType(CurrentTrackPresentation),
            )
            .currentTrack,
        isNull,
      );
      await show(null);
      expect(second.listeners, 0);
      expect(find.byType(CurrentTrackPresentation), findsNothing);
      await show(first);
      expect(first.listeners, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(first.listeners, 0);
      expect(tester.takeException(), isNull);
    },
  );

  tearDown(() => current.value = null);

  Future<AutoScrollController> mount(
    WidgetTester tester,
    List<Track> items, {
    int? queueIndex,
  }) async {
    final controller = AutoScrollController(suggestedRowHeight: 80);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CurrentTrackLocator(
            currentTrack: current,
            controller: controller,
            tracks: items,
            currentIndex: queueIndex,
            child: ListView.builder(
              controller: controller,
              itemCount: items.length,
              itemBuilder: (context, index) => AutoScrollTag(
                key: ValueKey(index),
                controller: controller,
                index: index,
                child: SizedBox(
                  height: index.isEven ? 72 : 96,
                  child: Text('ROW $index'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  testWidgets('scroll lookup work for a large library', (tester) async {
    final items = _CountingTracks(
      List.generate(
        50000,
        (index) => Track(providerId: 'test', id: index, title: 'Song $index'),
      ),
    );
    current.value = items.last;
    await mount(tester, items);
    for (var gesture = 0; gesture < 10; gesture++) {
      await tester.drag(find.byType(ListView), const Offset(0, -100));
      await tester.pumpAndSettle();
    }
    debugPrint('locator: 50000 tracks, 10 drags, searches=${items.searches}');
    expect(items.searches, 1);
    expect(button, findsOneWidget);
  });

  testWidgets('lookup invalidates when the same list is refreshed', (
    tester,
  ) async {
    final items = _CountingTracks(tracks.take(40).toList());
    current.value = tracks[20];
    await mount(tester, items);
    await tester.drag(find.byType(ListView), const Offset(0, -100));
    await tester.pumpAndSettle();
    expect(button, findsOneWidget);
    items.items.removeAt(20);
    await mount(tester, items);
    await tester.drag(find.byType(ListView), const Offset(0, -100));
    await tester.pumpAndSettle();
    expect(button, findsNothing);
    expect(items.searches, 2);
  });

  testWidgets('locates a distant variable-height row and hides on completion', (
    tester,
  ) async {
    current.value = tracks[2700];
    await mount(tester, tracks);
    expect(button, findsNothing);
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(button, findsOneWidget);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('ROW 2700').hitTestable(), findsOneWidget);
    expect(button, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('uses the filtered order and hides after three idle seconds', (
    tester,
  ) async {
    current.value = tracks[120];
    await mount(tester, tracks.take(150).toList().reversed.toList());
    await tester.drag(find.byType(ListView), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(button, findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(button, findsNothing);
    await tester.drag(find.byType(ListView), const Offset(0, -200));
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('ROW 29').hitTestable(), findsOneWidget);
  });

  testWidgets('does not offer a track absent from the visible source', (
    tester,
  ) async {
    current.value = Track(providerId: 'other', id: 10, title: 'Other');
    await mount(tester, tracks);
    await tester.drag(find.byType(ListView), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(button, findsNothing);
    current.value = tracks[10];
    await tester.pump();
    await tester.drag(find.byType(ListView), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(button, findsOneWidget);
    current.value = null;
    await tester.pump();
    expect(button, findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('duplicate queue tracks locate the actual current entry', (
    tester,
  ) async {
    current.value = tracks[0];
    await mount(tester, List.filled(100, tracks[0]), queueIndex: 80);
    await tester.drag(find.byType(ListView), const Offset(0, -200));
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('ROW 80').hitTestable(), findsOneWidget);
  });

  testWidgets('collection locates its first song below the pinned toolbar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    current.value = tracks.first;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CollectionView(
            currentTrack: current,
            title: 'Playlist',
            subtitle: '',
            count: 3000,
            loadedCount: 3000,
            itemCount: 3000,
            tracks: tracks,
            onBack: () {},
            onRefresh: () {},
            itemBuilder: (_, i) => SizedBox(height: 80, child: Text('SONG $i')),
          ),
        ),
      ),
    );
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1600));
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('SONG 0').hitTestable(), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('SONG 0')).dy,
      greaterThanOrEqualTo(kToolbarHeight),
    );
    expect(tester.takeException(), isNull);
  });
}
