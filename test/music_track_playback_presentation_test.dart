import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/widgets/current_track_locator.dart';
import 'package:baka_music/widgets/music_track_row.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:baka_music/widgets/track_artwork.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

final _track = Track(
  providerId: 'fixture',
  id: 7,
  title: 'Current song',
  artists: const ['Artist'],
  album: 'Album',
  raw: const {
    'qualities': {'flac': true},
  },
);
final _next = Track(providerId: 'fixture', id: 8, title: 'Next song');

Widget _app({
  Track? current,
  Track? located,
  bool scoped = true,
  bool selecting = false,
  bool selected = false,
  bool reducedMotion = false,
  Brightness brightness = Brightness.light,
  Color? surface,
  VoidCallback? onTap,
  VoidCallback? onToggleSelected,
}) {
  Widget content = Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      MusicTrackTile(
        track: _track,
        onTap: onTap,
        selecting: selecting,
        selected: selected,
        onToggleSelected: onToggleSelected,
        surface: surface,
        onMore: () {},
      ),
      MusicTrackTile(track: _next, onTap: () {}),
    ],
  );
  if (scoped) {
    content = CurrentTrackPresentation(
      currentTrack: current,
      locatedTrack: located,
      child: content,
    );
  }
  return MiuixTheme(
    data: MiuixThemeData.of(brightness),
    child: MaterialApp(
      theme: ThemeData(brightness: brightness),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reducedMotion),
        child: Scaffold(body: content),
      ),
    ),
  );
}

Finder _row(int index) => find.byType(MusicTrackRow).at(index);
Color? _background(WidgetTester tester, [int index = 0]) => tester
    .widget<Material>(
      find.descendant(of: _row(index), matching: find.byType(Material)).first,
    )
    .color;

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('current item preserves artwork and metadata in $brightness', (
      tester,
    ) async {
      var taps = 0;
      await tester.pumpWidget(
        _app(current: _track, brightness: brightness, onTap: () => taps++),
      );
      final primary = MiuixThemeData.of(brightness).colors.primary;
      expect(
        tester.widget<Text>(find.text(_track.title)).style!.color,
        primary,
      );
      expect(find.byIcon(Icons.graphic_eq_rounded), findsOneWidget);
      final icon = tester.widget<Icon>(find.byIcon(Icons.graphic_eq_rounded));
      expect(icon.semanticLabel, tr('当前播放'));
      expect(find.byType(TrackArtwork), findsNWidgets(2));
      expect(find.text('Artist · Album'), findsOneWidget);
      expect(find.text('SQ'), findsOneWidget);
      expect(find.byIcon(Icons.more_vert_rounded), findsOneWidget);
      await tester.tap(find.text(_track.title));
      expect(taps, 1);
      await tester.pumpAndSettle();
      // The marker is static and needs no transport state or repeating ticker.
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(find.byIcon(Icons.graphic_eq_rounded), findsOneWidget);
    });
  }

  testWidgets(
    'current identity respects provider and typed ID and scope updates',
    (tester) async {
      for (final current in [
        Track(providerId: 'other', id: 7, title: 'Other provider'),
        Track(providerId: 'fixture', id: '7', title: 'String ID'),
        null,
      ]) {
        await tester.pumpWidget(_app(current: current));
        expect(find.byIcon(Icons.graphic_eq_rounded), findsNothing);
      }
      await tester.pumpWidget(
        _app(
          current: Track(providerId: 'fixture', id: 7, title: 'Same identity'),
        ),
      );
      expect(tester.widget<MusicTrackRow>(_row(0)).isCurrent, isTrue);
      final retained = tester.element(_row(0));
      await tester.pumpWidget(_app(current: _next));
      expect(tester.element(_row(0)), same(retained));
      expect(tester.widget<MusicTrackRow>(_row(0)).isCurrent, isFalse);
      expect(tester.widget<MusicTrackRow>(_row(1)).isCurrent, isTrue);
      expect(
        find.descendant(
          of: _row(1),
          matching: find.byIcon(Icons.graphic_eq_rounded),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'without scope row geometry and default presentation are preserved',
    (tester) async {
      await tester.pumpWidget(_app(scoped: false));
      final size = tester.getSize(_row(0));
      final titlePosition = tester.getTopLeft(find.text(_track.title));
      expect(find.byIcon(Icons.graphic_eq_rounded), findsNothing);
      expect(tester.widget<MusicTrackRow>(_row(0)).currentColor, isNull);
      expect(_background(tester), Colors.transparent);
      await tester.pumpWidget(_app(current: _track));
      expect(tester.getSize(_row(0)), size);
      await tester.pumpWidget(_app(scoped: false));
      expect(tester.getTopLeft(find.text(_track.title)), titlePosition);
    },
  );

  testWidgets(
    'arrival tint fades over explicit surface and leaves persistent marker',
    (tester) async {
      const surface = Color(0xffdedede);
      final primary = MiuixThemeData.light().colors.primary;
      final target = Color.alphaBlend(primary.withValues(alpha: .11), surface);
      await tester.pumpWidget(_app(current: _track, surface: surface));
      await tester.pumpWidget(
        _app(current: _track, located: _track, surface: surface),
      );
      expect(_background(tester), surface);
      await tester.pump(const Duration(milliseconds: 175));
      expect(_background(tester), isNot(surface));
      expect(_background(tester), isNot(target));
      await tester.pump(const Duration(milliseconds: 175));
      expect(_background(tester), target);
      await tester.pumpWidget(_app(current: _track, surface: surface));
      await tester.pump(const Duration(milliseconds: 350));
      expect(_background(tester), surface);
      expect(find.byIcon(Icons.graphic_eq_rounded), findsOneWidget);
    },
  );

  testWidgets(
    'batch selection suppresses arrival immediately and keeps selection actions',
    (tester) async {
      var selections = 0;
      var plays = 0;
      final primary = MiuixThemeData.light().colors.primary;
      await tester.pumpWidget(_app(current: _track, located: _track));
      await tester.pumpAndSettle();
      for (final selected in [true, false]) {
        await tester.pumpWidget(
          _app(
            current: _track,
            located: _track,
            selecting: true,
            selected: selected,
            onTap: () => plays++,
            onToggleSelected: () => selections++,
          ),
        );
        final row = tester.widget<MusicTrackRow>(_row(0));
        expect(row.isCurrent, isTrue);
        expect(row.isLocated, isFalse);
        final surface = Theme.of(tester.element(_row(0))).colorScheme.surface;
        expect(
          _background(tester),
          selected
              ? Color.alphaBlend(primary.withValues(alpha: .18), surface)
              : Colors.transparent,
        );
        expect(
          tester.widget<Text>(find.text(_track.title)).style!.color,
          primary,
        );
        expect(find.byIcon(Icons.graphic_eq_rounded), findsOneWidget);
        final decoration =
            tester
                    .widget<DecoratedBox>(
                      find
                          .ancestor(
                            of: _row(0),
                            matching: find.byType(DecoratedBox),
                          )
                          .first,
                    )
                    .decoration
                as BoxDecoration;
        expect(
          decoration.border,
          selected ? Border.all(color: primary.withValues(alpha: .65)) : null,
        );
        await tester.tap(find.text(_track.title));
      }
      expect(selections, 2);
      expect(plays, 0);
    },
  );

  testWidgets('reduced motion applies and clears arrival without transition', (
    tester,
  ) async {
    final target = MiuixThemeData.light().colors.primary.withValues(alpha: .11);
    await tester.pumpWidget(_app(current: _track, reducedMotion: true));
    await tester.pumpWidget(
      _app(current: _track, located: _track, reducedMotion: true),
    );
    expect(_background(tester), target);
    expect(
      find.descendant(
        of: _row(0),
        matching: find.byType(TweenAnimationBuilder<Color?>),
      ),
      findsNothing,
    );
    await tester.pumpWidget(_app(current: _track, reducedMotion: true));
    expect(_background(tester), Colors.transparent);
    expect(
      tester
          .widget<Material>(
            find.descendant(of: _row(0), matching: find.byType(Material)).first,
          )
          .animationDuration,
      Duration.zero,
    );
  });
}
