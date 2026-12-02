import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/features/library/library_page.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/widgets/current_track_locator.dart';
import 'package:baka_music/widgets/music_track_row.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/local_collection_setup.dart';

final _first = Track(
  providerId: 'fixture',
  id: 1,
  title: 'First library song',
  artists: const ['Library artist'],
  album: 'Library album',
);
final _second = Track(
  providerId: 'fixture',
  id: 2,
  title: 'Second library song',
);

Future<void> _waitFor(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 200; i++) {
    // Native reads and JSON decoding complete outside the widget fake clock.
    await tester.runAsync(() async {
      await (await LibraryDb.open()).database.rawQuery('SELECT 1');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    });
    await tester.pump(const Duration(milliseconds: 20));
    if (ready() && !tester.binding.hasScheduledFrame) break;
  }
  expect(ready(), isTrue);
  await tester.pumpAndSettle();
}

Future<void> _setCurrent(WidgetTester tester, Track? track) async {
  await tester.runAsync(() async {
    // Notification favorite refreshes issue real SQLite reads synchronously
    // from this notifier. Keep their lock deadlines outside the fake clock,
    // and await a queued read before returning control to widget assertions.
    PlayerService.instance.currentTrack.value = track;
    if (track != null) await LibraryService.instance.isFavorite(track);
    await (await LibraryDb.open()).database.rawQuery('SELECT 1');
  });
}

Finder _songRow(Track track) => find.descendant(
  of: find.byKey(ValueKey((track.providerId, track.id))),
  matching: find.byType(MusicTrackRow),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await initializeLocalCollectionPlayer();
    for (final track in [_first, _second]) {
      await LibraryService.instance.toggleFavorite(track);
      await LibraryService.instance.recordPlayed(track);
    }
  });

  for (final favorite in [true, false]) {
    testWidgets(
      'Library ${favorite ? 'favorites' : 'history'} entry retains live current song presentation',
      (tester) async {
        final tabs = ValueNotifier(2);
        final snackbar = MiuixSnackbarHostState();
        await _setCurrent(tester, null);
        tester.view.physicalSize = const Size(400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await _setCurrent(tester, null);
          tabs.dispose();
          tester.view.reset();
        });
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              home: MiuixScaffold(
                snackbarHost: MiuixSnackbarHost(state: snackbar),
                content: (padding) => LibraryPage(
                  padding: padding,
                  tabNotifier: tabs,
                  snackbarHost: snackbar,
                ),
              ),
            ),
          ),
        );
        await _waitFor(
          tester,
          () => find.text(tr('我喜欢')).evaluate().isNotEmpty,
        );
        await tester.tap(find.text(tr(favorite ? '我喜欢' : '最近播放')));
        await _waitFor(
          tester,
          () =>
              _songRow(_first).evaluate().isNotEmpty &&
              _songRow(_second).evaluate().isNotEmpty,
        );

        // The public overview entries push CollectionPage; its actual shared
        // collection rows must receive the locator's presentation scope.
        expect(find.byType(CollectionPage), findsOneWidget);
        expect(find.byType(CurrentTrackPresentation), findsOneWidget);
        expect(
          tester.widget<MusicTrackRow>(_songRow(_first)).isCurrent,
          isFalse,
        );
        final retained = tester.element(_songRow(_first));
        await _setCurrent(tester, _first);
        await tester.pumpAndSettle();
        final primary = MiuixTheme.of(tester.element(_songRow(_first)))
            .colors
            .primary;
        expect(tester.element(_songRow(_first)), same(retained));
        expect(
          tester.widget<MusicTrackRow>(_songRow(_first)).isCurrent,
          isTrue,
        );
        expect(
          tester
              .widget<Text>(
                find.descendant(
                  of: _songRow(_first),
                  matching: find.text(_first.title),
                ),
              )
              .style!
              .color,
          primary,
        );
        expect(
          find.descendant(
            of: _songRow(_first),
            matching: find.byIcon(Icons.graphic_eq_rounded),
          ),
          findsOneWidget,
        );
        expect(find.text('Library artist · Library album'), findsOneWidget);

        await _setCurrent(tester, _second);
        await tester.pumpAndSettle();
        expect(
          tester.widget<MusicTrackRow>(_songRow(_first)).isCurrent,
          isFalse,
        );
        expect(
          tester.widget<MusicTrackRow>(_songRow(_second)).isCurrent,
          isTrue,
        );
        expect(
          find.descendant(
            of: _songRow(_first),
            matching: find.byIcon(Icons.graphic_eq_rounded),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: _songRow(_second),
            matching: find.byIcon(Icons.graphic_eq_rounded),
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widgetList<MusicTrackTile>(find.byType(MusicTrackTile))
              .every((tile) => tile.onMore != null && tile.onTap != null),
          isTrue,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
