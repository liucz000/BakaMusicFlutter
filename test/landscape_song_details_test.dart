import 'dart:async';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/player/landscape_song_details.dart';
import 'package:baka_music/widgets/track_identity_menu.dart';
import 'package:baka_music/widgets/track_artwork.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

TrackIdentityMenu identity(String name) => TrackIdentityMenu({
  'album': {
    'entity': {'id': name, 'title': '$name album'},
  },
  'artist': {
    'children': [
      {
        'entity': {'id': name, 'name': '$name artist'},
      },
    ],
  },
}, 'fixture');

void main() {
  final audioInfo = ValueNotifier<Map<String, dynamic>>({});
  tearDownAll(audioInfo.dispose);

  Future<void> mount(
    WidgetTester tester,
    Track track,
    Future<TrackIdentityMenu> Function(Track) load, {
    double scale = 1,
    Size size = const Size(360, 600),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: TextScaler.linear(scale),
            ),
            child: Scaffold(
              backgroundColor: const Color(0xff18272e),
              body: LandscapeSongDetails(
                track: track,
                audioInfo: audioInfo,
                onShowCover: () {},
                onSettings: () {},
                onMore: () {},
                onPlaybackDetails: () {},
                loadIdentity: load,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('album and artist use matching collection cards', (tester) async {
    addTearDown(tester.view.reset);
    final track = Track(providerId: 'fixture', id: 'A', title: 'Song');
    await mount(tester, track, (_) async => identity('A'));
    final album = find.byKey(const ValueKey('landscape-album'));
    final artist = find.byKey(const ValueKey('landscape-artist-0'));
    Material surface(Finder entry) => tester.widget<Material>(
      find.ancestor(of: entry, matching: find.byType(Material)).first,
    );
    TrackArtwork artwork(Finder entry) => tester.widget<TrackArtwork>(
      find.descendant(of: entry, matching: find.byType(TrackArtwork)),
    );
    expect(surface(artist).color, surface(album).color);
    expect(surface(artist).color!.a, greaterThan(0));
    expect(surface(artist).borderRadius, surface(album).borderRadius);
    expect(artwork(artist).size, artwork(album).size);
    expect(artwork(artist).radius, artwork(album).radius);
    expect(tester.getSize(artist), tester.getSize(album));
    expect(
      tester.widget<Text>(find.text('A artist')).style,
      tester.widget<Text>(find.text('A album')).style,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('changing songs cannot expose stale album or artist links', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final first = Track(providerId: 'fixture', id: 'A', title: 'A');
    final second = Track(providerId: 'fixture', id: 'B', title: 'B');
    final pending = <String, Completer<TrackIdentityMenu>>{
      'A': Completer(),
      'B': Completer(),
    };
    Future<TrackIdentityMenu> load(Track track) => pending[track.id]!.future;
    await mount(tester, first, load);
    await mount(tester, second, load);
    pending['A']!.complete(identity('A'));
    await tester.pump();
    expect(find.text('A album'), findsNothing);
    expect(find.text('A artist'), findsNothing);
    expect(
      tester
          .widget<InkWell>(find.byKey(const ValueKey('landscape-album')))
          .onTap,
      isNull,
    );
    pending['B']!.complete(identity('B'));
    await tester.pump();
    await tester.pump();
    expect(find.text('B album'), findsOneWidget);
    expect(find.text('B artist'), findsOneWidget);
    expect(
      tester
          .widget<InkWell>(find.byKey(const ValueKey('landscape-album')))
          .onTap,
      isNotNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'names without native destinations stay readable without fake links',
    (tester) async {
      addTearDown(tester.view.reset);
      final track = Track(
        providerId: 'fixture',
        id: 'names',
        title: 'Song',
        album: 'A name-only album',
        artists: ['A name-only artist'],
      );
      await mount(
        tester,
        track,
        (_) async => TrackIdentityMenu({
          'album': {'entity': null},
          'artist': {'children': []},
        }, 'fixture'),
      );
      expect(find.text(track.album!), findsOneWidget);
      expect(find.text(track.artists.single), findsOneWidget);
      for (final key in ['landscape-album', 'landscape-artist-0']) {
        expect(tester.widget<InkWell>(find.byKey(ValueKey(key))).onTap, isNull);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'failed identity loading retries without losing settings or playback details',
    (tester) async {
      addTearDown(tester.view.reset);
      var attempts = 0;
      final track = Track(providerId: 'fixture', id: 'A', title: 'Song');
      await mount(tester, track, (_) async {
        if (++attempts == 1) throw StateError('offline');
        return identity('A');
      });
      expect(find.byTooltip('播放页设置').hitTestable(), findsOneWidget);
      expect(
        tester
            .widget<InkWell>(
              find.byKey(const ValueKey('landscape-playback-details')),
            )
            .onTap,
        isNotNull,
      );
      await tester.tap(find.text('重新加载歌曲信息'));
      await tester.pump();
      await tester.pump();
      expect(attempts, 2);
      expect(find.text('A album'), findsOneWidget);
      expect(find.text('重新加载歌曲信息'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'short pane with large text keeps actions visible and credits scrollable',
    (tester) async {
      addTearDown(tester.view.reset);
      final track = Track(providerId: 'fixture', id: 'A', title: 'Song');
      await mount(
        tester,
        track,
        (_) async => identity('An unusually long credit'),
        scale: 2,
        size: const Size(256, 304),
      );
      for (final label in ['返回封面', '播放页设置', '歌曲选项']) {
        expect(find.byTooltip(label).hitTestable(), findsOneWidget);
      }
      final artist = find.byKey(const ValueKey('landscape-artist-0'));
      await tester.scrollUntilVisible(artist, 160);
      await tester.pumpAndSettle();
      expect(artist.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
