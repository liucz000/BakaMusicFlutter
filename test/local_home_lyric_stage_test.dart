import 'dart:async';

import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/local_music/local_home_lyric_stage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late StreamController<Duration> positions;
  late ValueNotifier<int> offset, revision;
  Track track(String id) => Track(
    platform: Track.localPlatform,
    id: id,
    title: 'Local $id',
    raw: {'assetId': 'asset-$id'},
  );
  List<LyricLine> lines(String prefix) => [
    for (var index = 0; index < 4; index++)
      LyricLine(
        startTime: Duration(seconds: index * 3),
        text: '$prefix $index',
        translation: 'Translation $index',
      ),
  ];
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    positions = StreamController<Duration>.broadcast(sync: true);
    offset = ValueNotifier(0);
    revision = ValueNotifier(0);
  });
  tearDown(() async {
    await positions.close();
    offset.dispose();
    revision.dispose();
  });
  Future<void> mount(
    WidgetTester tester, {
    required Track selected,
    required Future<List<LyricLine>> Function(Track) load,
    bool visible = true,
    bool reduced = false,
    double scale = 1,
    Brightness brightness = Brightness.light,
  }) => tester.pumpWidget(
    MiuixTheme(
      data: brightness == Brightness.dark
          ? MiuixThemeData.dark()
          : MiuixThemeData.light(),
      child: MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: const Size(320, 700),
            textScaler: TextScaler.linear(scale),
            disableAnimations: reduced,
          ),
          child: Scaffold(
            body: TickerMode(
              enabled: visible,
              child: SingleChildScrollView(
                child: SizedBox(
                  width: 288,
                  child: LocalHomeLyricStage(
                    track: selected,
                    load: load,
                    positionStream: positions.stream,
                    position: Duration.zero,
                    offsetMs: offset,
                    sourceRevision: revision,
                    artwork: const ColoredBox(color: Colors.blue),
                    onOpen: () {},
                    playbackControl: const SizedBox(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets(
    'loads without opening the player, follows native time and offset',
    (tester) async {
      var reads = 0;
      await mount(
        tester,
        selected: track('a'),
        load: (_) async {
          reads++;
          return lines('Line');
        },
      );
      await tester.pumpAndSettle();
      expect(reads, 1);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('home-lyric-0'))).data,
        'Line 0',
      );
      positions.add(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('home-lyric-0'))).data,
        'Line 2',
      );
      // The shared offset uses the same sign and Rust math as the full player.
      offset.value = 3000;
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('home-lyric-0'))).data,
        'Line 3',
      );
      await tester.pump(const Duration(seconds: 10));
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('home-lyric-0'))).data,
        'Line 3',
      );
      expect(reads, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('late lyrics cannot cross tracks or a retained hidden tab', (
    tester,
  ) async {
    final pending = Completer<List<LyricLine>>();
    var reads = 0;
    Future<List<LyricLine>> load(Track value) {
      reads++;
      return value.id == 'a' ? pending.future : Future.value(lines('New'));
    }

    await mount(tester, selected: track('a'), load: load);
    await mount(tester, selected: track('b'), load: load);
    await tester.pumpAndSettle();
    pending.complete(lines('Old'));
    await tester.pumpAndSettle();
    expect(find.text('Old 0'), findsNothing);
    expect(find.text('New 0'), findsOneWidget);
    await mount(tester, selected: track('b'), load: load, visible: false);
    expect(positions.hasListener, false);
    final hiddenReads = reads;
    revision.value++;
    positions.add(const Duration(seconds: 8));
    await tester.pump();
    expect(reads, hiddenReads);
    await mount(tester, selected: track('b'), load: load);
    await tester.pumpAndSettle();
    expect(positions.hasListener, true);
    expect(reads, hiddenReads + 1);
    await tester.pumpWidget(const SizedBox());
  });

  for (final brightness in Brightness.values) {
    testWidgets('missing lyric and large type stay usable: $brightness', (
      tester,
    ) async {
      await mount(
        tester,
        selected: track('a'),
        load: (_) async => [],
        reduced: true,
        scale: 2,
        brightness: brightness,
      );
      await tester.pumpAndSettle();
      expect(find.text('Local a'), findsOneWidget);
      expect(find.byKey(const ValueKey('home-lyric-0')), findsNothing);
      expect(tester.takeException(), isNull);
      revision.value++;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('remote selections never invoke the local homepage loader', (
    tester,
  ) async {
    var reads = 0;
    await mount(
      tester,
      selected: Track(platform: 'remote', id: 'x', title: 'Remote'),
      load: (_) async {
        reads++;
        return lines('Remote');
      },
    );
    await tester.pumpAndSettle();
    expect(reads, 0);
    await tester.pumpWidget(const SizedBox());
  });
}
