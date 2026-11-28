import 'package:baka_music/features/home/discovery_widgets.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:baka_music/widgets/track_artwork.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

MusicEntity _sheet(Map<String, dynamic> raw) =>
    MusicEntity(providerId: 'fixture', kind: SearchKind.sheet, raw: raw);

DiscoveryMetadata _metadata(Map<String, dynamic> raw) =>
    DiscoveryMetadata(_sheet(raw));

void main() {
  setUp(() {
    final previous = activeLanguage;
    activeLanguage = 'en';
    addTearDown(() => activeLanguage = previous);
  });

  test(
    'provider play counts remain plays and listener counts remain people',
    () {
      for (final field in ['playCount', 'play_count', 'listennum', 'playcnt']) {
        expect(_metadata({field: '12,300'}).popularity, '12.3K plays');
      }
      for (final field in ['listenCount', 'listenerCount']) {
        expect(_metadata({field: '1200'}).popularity, '1.2K listeners');
      }
      expect(
        _metadata({'listenCount': 23, 'playCount': 456}).popularity,
        '23 listeners',
      );
      expect(_metadata({'playCount': ' 4.5万 '}).popularity, 'Popularity 4.5万');
    },
  );

  test('English compact counts use K, M and B without redundant decimals', () {
    for (final entry in <int, String>{
      0: '0',
      999: '999',
      1000: '1K',
      12500: '12.5K',
      1000000: '1M',
      1250000: '1.3M',
      1000000000: '1B',
      2500000000: '2.5B',
    }.entries) {
      expect(
        _metadata({'playCount': entry.key}).popularity,
        '${entry.value} plays',
      );
    }
    activeLanguage = 'zh-Hans';
    expect(_metadata({'playCount': 12300}).popularity, '1.2万次播放');
    expect(_metadata({'listenCount': 100000000}).popularity, '1亿人听过');
  });

  test('missing and invalid counts hide the badge; compact provider strings survive', () {
    for (final value in [
      null,
      -1,
      1.5,
      double.nan,
      double.infinity,
      '-1e3',
      '1.5e-2',
      'NaN',
      'Infinity',
      '-Infinity',
      true,
      <String, dynamic>{},
    ]) {
      expect(_metadata({'playCount': value}).popularity, isNull);
      expect(_metadata({'playCount': value}).countLabel, isNull);
    }
    expect(_metadata({}).countLabel, isNull);
    expect(_metadata({'playCount': '4.5万'}).countLabel, '4.5万');
    expect(
      _metadata({'worksNums': 30, 'createTime': 1730981418}).countLabel,
      isNull,
    );
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'three narrow cards keep cover metadata inside artwork $brightness',
      (tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        var taps = 0;
        final entity = _sheet({
          'title': 'A long playlist title for a narrow cover',
          'playCount': 123456789,
          'worksNums': 1200,
          'updateTime': '2026-09-11',
        });
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              theme: ThemeData(brightness: brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(2)),
                child: child!,
              ),
              home: Scaffold(
                body: Padding(
                  padding: const EdgeInsets.all(16),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final size = (constraints.maxWidth - 20) / 3;
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (var i = 0; i < 3; i++) ...[
                            if (i > 0) const SizedBox(width: 10),
                            SizedBox(
                              width: size,
                              child: DiscoverySheetCard(
                                entity: entity,
                                size: size,
                                compact: true,
                                onTap: () => taps++,
                              ),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(DiscoverySheetCard), findsNWidgets(3));
        final cards = find.byType(DiscoverySheetCard);
        for (var i = 0; i < 3; i++) {
          final card = cards.at(i);
          final artwork = tester.getRect(
            find.descendant(of: card, matching: find.byType(TrackArtwork)),
          );
          final capsule = find.descendant(
            of: card,
            matching: find.byType(Tooltip),
          );
          expect(capsule, findsOneWidget);
          expect(tester.widget<Tooltip>(capsule).message, '123.5M plays');
          expect(
            find.descendant(of: card, matching: find.text('123.5M')),
            findsOneWidget,
          );
          final bounds = tester.getRect(capsule);
          expect(artwork.contains(bounds.topLeft), isTrue);
          expect(
            artwork.contains(bounds.bottomRight - const Offset(.01, .01)),
            isTrue,
          );
          expect(bounds.right, closeTo(artwork.right - 6, .01));
          expect(bounds.bottom, closeTo(artwork.bottom - 6, .01));
        }
        await tester.tap(cards.first);
        await tester.pumpAndSettle();
        expect(taps, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
