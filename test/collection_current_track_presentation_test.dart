import 'dart:async';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/widgets/current_track_locator.dart';
import 'package:baka_music/widgets/music_track_row.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scroll_to_index/scroll_to_index.dart';

class _HeldScrollController extends SimpleAutoScrollController {
  _HeldScrollController()
    : super(beginGetter: (rect) => rect.top, endGetter: (rect) => rect.bottom);

  final release = Completer<void>();
  final requested = <int>[];

  @override
  Future<void> scrollToIndex(
    int index, {
    Duration duration = const Duration(milliseconds: 250),
    AutoScrollPosition? preferPosition,
  }) async {
    requested.add(index);
    await release.future;
  }
}

void main() {
  late ValueNotifier<Track?> current;
  late List<Track> tracks;
  late AutoScrollController controller;
  final locator = find.byIcon(Icons.my_location_rounded);

  setUp(() {
    tracks = List.generate(
      120,
      (i) => Track(providerId: 'fixture', id: i, title: 'Song $i'),
    );
    current = ValueNotifier(tracks[40]);
    controller = AutoScrollController(suggestedRowHeight: 80);
  });

  tearDown(() {
    current.dispose();
    controller.dispose();
  });

  Future<void> mount(
    WidgetTester tester, {
    bool active = true,
    bool selecting = false,
    bool reducedMotion = false,
  }) async {
    tester.view.physicalSize = const Size(390, 700);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(disableAnimations: reducedMotion),
            child: child!,
          ),
          home: Scaffold(
            body: TickerMode(
              enabled: active,
              child: CollectionView(
                controller: controller,
                currentTrack: current,
                tracks: tracks,
                title: 'Playlist',
                subtitle: '',
                count: tracks.length,
                loadedCount: tracks.length,
                itemCount: tracks.length,
                selecting: selecting,
                selectedCount: selecting ? 1 : 0,
                onBack: () {},
                onRefresh: () {},
                itemBuilder: (_, i) => SizedBox(
                  height: 80,
                  child: MusicTrackTile(
                    key: ValueKey(tracks[i].id),
                    track: tracks[i],
                    selecting: selecting,
                    selected: selecting,
                    leading: const Icon(Icons.album_outlined),
                    onTap: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  CurrentTrackPresentation presentation(WidgetTester tester) =>
      tester.widget(find.byType(CurrentTrackPresentation, skipOffstage: false));

  Future<void> showLocator(WidgetTester tester) async {
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(locator, findsOneWidget);
  }

  MusicTrackRow row(WidgetTester tester, Track track) => tester.widget(
    find.descendant(
      of: find.byKey(ValueKey(track.id)),
      matching: find.byType(MusicTrackRow),
    ),
  );

  testWidgets(
    'lazy collection keeps current title marked after arrival expires',
    (tester) async {
      addTearDown(tester.view.reset);
      await mount(tester);
      await showLocator(tester);
      expect(presentation(tester).locatedTrack, isNull);
      await tester.tap(locator);
      await tester.pumpAndSettle();
      expect(find.text('Song 40').hitTestable(), findsOneWidget);
      expect(row(tester, tracks[40]).isCurrent, isTrue);
      expect(row(tester, tracks[40]).isLocated, isTrue);
      expect(locator, findsNothing);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(row(tester, tracks[40]).isLocated, isFalse);
      expect(row(tester, tracks[40]).isCurrent, isTrue);

      // Pausing does not clear the current item; identical identity stays marked.
      current.value = Track(providerId: 'fixture', id: 40, title: 'Updated');
      await tester.pump();
      expect(row(tester, tracks[40]).isCurrent, isTrue);
      current.value = tracks[41];
      await tester.pump();
      expect(row(tester, tracks[40]).isCurrent, isFalse);
      expect(row(tester, tracks[41]).isCurrent, isTrue);

      // A second locate repeats arrival feedback for the new current item.
      await showLocator(tester);
      await tester.tap(locator);
      await tester.pumpAndSettle();
      expect(presentation(tester).isLocated(tracks[41]), isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
    },
  );

  for (final retireBy in ['track', 'filter', 'hidden', 'route', 'unmount']) {
    testWidgets('locate completion retires after $retireBy changes', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      controller.dispose();
      final held = _HeldScrollController();
      controller = held;
      await mount(tester);
      await showLocator(tester);
      await tester.tap(locator);
      await tester.pump();
      expect(held.requested, [38]);
      switch (retireBy) {
        case 'track':
          current.value = tracks[41];
          await tester.pump();
        case 'filter':
          tracks = tracks.reversed.toList();
          await mount(tester);
        case 'hidden':
          await mount(tester, active: false);
        case 'route':
          unawaited(
            Navigator.of(tester.element(find.byType(CollectionView))).push(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('Other page')),
              ),
            ),
          );
          await tester.pumpAndSettle();
        case 'unmount':
          await tester.pumpWidget(const SizedBox());
      }
      held.release.complete();
      await tester.pumpAndSettle();
      expect(held.requested, [38]);
      if (retireBy != 'unmount') {
        expect(presentation(tester).locatedTrack, isNull);
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('reduced motion still locates a distant lazy row', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    await mount(tester, reducedMotion: true);
    await showLocator(tester);
    await tester.tap(locator);
    await tester.pumpAndSettle();
    expect(find.text('Song 40').hitTestable(), findsOneWidget);
    expect(row(tester, tracks[40]).isCurrent, isTrue);
    expect(row(tester, tracks[40]).isLocated, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('same-order metadata snapshots preserve an in-flight locate', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    controller.dispose();
    final held = _HeldScrollController();
    controller = held;
    await mount(tester);
    await showLocator(tester);
    await tester.tap(locator);
    await tester.pump();
    tracks = List.of(tracks);
    await mount(tester);
    held.release.complete();
    await tester.pumpAndSettle();
    expect(held.requested, [38, 40]);
    expect(presentation(tester).isLocated(tracks[40]), isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('unchanged explicit queue index survives a parent rebuild', (
    tester,
  ) async {
    controller.dispose();
    final held = _HeldScrollController();
    controller = held;
    Future<void> queue() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CurrentTrackLocator(
              controller: held,
              currentTrack: current,
              currentIndex: 40,
              tracks: tracks,
              child: ListView.builder(
                controller: held,
                itemCount: tracks.length,
                itemBuilder: (_, i) =>
                    SizedBox(height: 80, child: Text('Entry $i')),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    await queue();
    await tester.drag(find.byType(ListView), const Offset(0, -200));
    await tester.pumpAndSettle();
    await tester.tap(locator);
    await tester.pump();
    expect(held.requested, [38]);
    await queue();
    held.release.complete();
    await tester.pumpAndSettle();
    expect(held.requested, [38, 40]);
    expect(find.byType(CurrentTrackPresentation), findsNothing);
    expect(locator, findsNothing);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('filtering and selection do not misidentify the current item', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    await mount(tester);
    await showLocator(tester);
    await tester.tap(locator);
    await tester.pumpAndSettle();
    expect(presentation(tester).isLocated(tracks[40]), isTrue);
    await mount(tester, selecting: true);
    expect(row(tester, tracks[40]).isCurrent, isTrue);
    expect(row(tester, tracks[40]).isLocated, isFalse);
    tracks = tracks.where((t) => t.id != 40).toList();
    await mount(tester);
    expect(presentation(tester).locatedTrack, isNull);
    expect(locator, findsNothing);
    current.value = Track(providerId: 'other', id: 41, title: 'Song 41');
    await tester.pump();
    expect(presentation(tester).isCurrent(tracks[40]), isFalse);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });
}
