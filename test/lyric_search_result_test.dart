import 'dart:async';

import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/search/lyric_search_result.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

Track candidate(int id) => Track(
  providerId: 'KG',
  id: id,
  title: '親親表哥 / A long alternative version of this song',
  artists: ['罗大佑'],
  durationMs: 291000,
  raw: const {'language': '粤语'},
);

LyricText lyrics({bool word = true}) => LyricText(
  rawLrc: '[00:01.00]Hello',
  parsedLines: [
    LyricLine(
      startTime: const Duration(seconds: 1),
      text: 'Hello',
      translation: word ? '你好' : null,
      romanization: word ? 'hello' : null,
      words: word
          ? [
              LyricWord(
                startTime: const Duration(seconds: 1),
                duration: const Duration(seconds: 1),
                text: 'Hello',
              ),
            ]
          : null,
    ),
  ],
);

void main() {
  test(
    'single-pass badges match independent scans for distributed features',
    () {
      final word = LyricWord(
        startTime: Duration.zero,
        duration: Duration.zero,
        text: 'word',
        romanWord: 'roman',
      );
      final variants = [
        LyricLine(startTime: Duration.zero, text: 'plain'),
        LyricLine(startTime: const Duration(seconds: 1), text: 'timed'),
        LyricLine(
          startTime: Duration.zero,
          text: 'duration',
          lineDuration: const Duration(seconds: 1),
        ),
        LyricLine(
          startTime: Duration.zero,
          text: 'translated',
          translation: 'translation',
        ),
        LyricLine(
          startTime: Duration.zero,
          text: 'line roman',
          romanization: 'roman',
        ),
        LyricLine(startTime: Duration.zero, text: 'word roman', words: [word]),
        LyricLine(
          startTime: Duration.zero,
          text: 'separate roman',
          romanizationWords: [word],
        ),
        LyricLine(
          startTime: const Duration(seconds: -1),
          text: 'blank',
          lineDuration: const Duration(seconds: -1),
          translation: ' \t',
          romanization: '\n',
          words: [],
          romanizationWords: [],
        ),
      ];
      for (var mask = 0; mask < 1 << variants.length; mask++) {
        final lines = [
          for (var i = 0; i < variants.length; i++)
            if (mask & (1 << i) != 0) variants[i],
        ];
        final expected = (
          word: lines.any((line) => line.hasWordByWord),
          timed: lines.any(
            (line) =>
                line.startTime > Duration.zero ||
                (line.lineDuration ?? Duration.zero) > Duration.zero,
          ),
          translation: lines.any(
            (line) => line.translation?.trim().isNotEmpty == true,
          ),
          roman: lines.any(
            (line) =>
                line.romanization?.trim().isNotEmpty == true ||
                line.romanizationWords.isNotEmpty ||
                (line.words?.any(
                      (word) => word.romanWord?.trim().isNotEmpty == true,
                    ) ??
                    false),
          ),
          wordRoman: lines.any(
            (line) =>
                line.romanizationWords.isNotEmpty ||
                (line.words?.any(
                      (word) => word.romanWord?.trim().isNotEmpty == true,
                    ) ??
                    false),
          ),
        );
        expect(lyricSearchFeatures(lines), expected, reason: 'mask=$mask');
        expect(
          lyricSearchFeatures(lines.reversed),
          expected,
          reason: 'reversed mask=$mask',
        );
      }
    },
  );

  test('feature scans observe in-place word metadata changes', () {
    final words = <LyricWord>[];
    final lines = [
      LyricLine(startTime: Duration.zero, text: 'line', words: words),
    ];
    expect(lyricSearchFeatures(lines).wordRoman, isFalse);
    words.add(
      LyricWord(
        startTime: Duration.zero,
        duration: Duration.zero,
        text: 'word',
        romanWord: 'roman',
      ),
    );
    expect(lyricSearchFeatures(lines).word, isTrue);
    expect(lyricSearchFeatures(lines).wordRoman, isTrue);
    expect(lyricSearchFeatures(lines).roman, isTrue);
    words.clear();
    expect(lyricSearchFeatures(lines).word, isFalse);
    expect(lyricSearchFeatures(lines).roman, isFalse);
  });

  test('feature aggregation visits long plain lyrics only once', () {
    var visits = 0;
    final lines = List.generate(
      10000,
      (_) => LyricLine(startTime: Duration.zero, text: 'plain'),
    );
    final counted = lines.map((line) {
      visits++;
      return line;
    });
    expect(lyricSearchFeatures(counted), (
      word: false,
      timed: false,
      translation: false,
      roman: false,
      wordRoman: false,
    ));
    expect(visits, 10000);
    debugPrint(
      'lyric badge scans: 10000 line visits; previous five scans require 50000',
    );
  });

  testWidgets(
    'retirement drops stale results and queued probes without freeing reads',
    (tester) async {
      final pending = <int, Completer<LyricText>>{};
      var active = 0;
      var maximumActive = 0;
      final probes = LyricSearchProbes((track) {
        active++;
        if (active > maximumActive) maximumActive = active;
        final result = Completer<LyricText>();
        pending[track.id as int] = result;
        return result.future.whenComplete(() => active--);
      });
      final staleTracks = List.generate(6, candidate);
      final staleResults = staleTracks.map(probes.load).toList();
      expect(
        identical(staleResults.first, probes.load(staleTracks.first)),
        isTrue,
      );
      await tester.pump();
      expect(pending.keys, unorderedEquals([0, 1, 2]));

      // The foreground timeout resolves the row but the held reads still occupy
      // all three scheduler lanes.
      await tester.pump(const Duration(seconds: 30));
      expect(await Future.wait(staleResults.take(3)), everyElement(isNull));
      expect(pending, hasLength(3));
      probes.retire();
      expect(await Future.wait(staleResults), everyElement(isNull));
      final currentTrack = candidate(7);
      final currentResult = probes.load(currentTrack);
      await tester.pump();
      expect(pending, hasLength(3));

      pending[0]!.complete(lyrics());
      await tester.pump();
      expect(pending.keys, contains(7));
      expect(pending.keys, isNot(contains(3)));
      pending[1]!.complete(lyrics());
      pending[2]!.complete(lyrics());
      pending[7]!.complete(lyrics());
      expect(await currentResult, isA<LyricText>());
      expect(maximumActive, 3);
      probes.dispose();
    },
  );

  testWidgets(
    'rapid generations skip 127 queued reads and discard old values',
    (tester) async {
      final started = <int>[];
      final pending = <Completer<LyricText>>[];
      final probes = LyricSearchProbes((track) {
        started.add(track.id as int);
        final result = Completer<LyricText>();
        pending.add(result);
        return result.future;
      });
      final firstGeneration = List.generate(
        100,
        candidate,
      ).map(probes.load).toList();
      expect(started, [0, 1, 2]);
      probes.retire();
      await tester.pump();
      expect(await Future.wait(firstGeneration), everyElement(isNull));

      for (var generation = 0; generation < 3; generation++) {
        final abandoned = List.generate(
          10,
          (index) => candidate(100 + generation * 10 + index),
        ).map(probes.load).toList();
        probes.retire();
        await tester.pump();
        expect(await Future.wait(abandoned), everyElement(isNull));
        expect(started, [0, 1, 2]);
      }

      // The same identity must read again in this generation, rather than reuse
      // either the retired visible future or the eventual old provider value.
      final current = probes.load(candidate(0));
      pending[0].complete(lyrics(word: false));
      await tester.pump();
      expect(started, [0, 1, 2, 0]);
      final currentValue = lyrics();
      pending[3].complete(currentValue);
      expect(await current, same(currentValue));

      probes.dispose();
      pending[1].complete(lyrics());
      pending[2].complete(lyrics());
      await tester.pump();
      expect(started, hasLength(4));
      expect(await probes.load(candidate(200)), isNull);
    },
  );

  testWidgets('disposing resolves queued and active probes immediately', (
    tester,
  ) async {
    final pending = <Completer<LyricText>>[];
    final probes = LyricSearchProbes((_) {
      final result = Completer<LyricText>();
      pending.add(result);
      return result.future;
    });
    final results = List.generate(6, candidate).map(probes.load).toList();
    probes.dispose();
    await tester.pump();
    expect(await Future.wait(results), everyElement(isNull));
    expect(pending, hasLength(3));
    for (final result in pending) {
      result.completeError(StateError('retired provider'));
    }
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(pending, hasLength(3));
  });

  test('completed probe retention is bounded and retry bypasses it', () async {
    var reads = 0;
    final probes = LyricSearchProbes((_) async {
      reads++;
      return lyrics();
    });
    final tracks = List.generate(130, candidate);
    final results = tracks.map(probes.load).toList();
    await Future.wait(results);
    expect(reads, 130);
    expect(identical(probes.load(tracks.last), results.last), isTrue);
    expect(reads, 130);

    // The oldest completed summary has left the bounded cache.
    await probes.load(tracks.first);
    expect(reads, 131);
    await probes.load(tracks.last, retry: true);
    expect(reads, 132);
    probes.retire();
    await probes.load(tracks.last);
    expect(reads, 133);
    probes.dispose();
  });

  testWidgets('retry forwards fresh intent without releasing timed-out reads', (
    tester,
  ) async {
    final held = <Completer<LyricText>>[];
    var ordinary = 0, fresh = 0;
    final probes = LyricSearchProbes(
      (_) {
        ordinary++;
        final result = Completer<LyricText>();
        held.add(result);
        return result.future;
      },
      refresh: (_) async {
        fresh++;
        return lyrics();
      },
    );
    addTearDown(probes.dispose);
    final pending = List.generate(3, candidate).map(probes.load).toList();
    await tester.pump(const Duration(seconds: 30));
    expect(await Future.wait(pending), everyElement(isNull));
    final retry = probes.load(candidate(0), retry: true);
    await tester.pump();
    expect(ordinary, 3);
    expect(fresh, 0);
    held.first.complete(lyrics(word: false));
    await tester.pump();
    expect(await retry, isA<LyricText>());
    expect(fresh, 1);
    held[1].complete(lyrics());
    held[2].complete(lyrics());
    await tester.pump();
  });

  for (final brightness in Brightness.values) {
    for (final width in [320.0, 900.0]) {
      testWidgets('features wrap at $width in $brightness with large text', (
        tester,
      ) async {
        tester.view.reset();
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final probes = LyricSearchProbes((_) async => lyrics());
        addTearDown(probes.dispose);
        var selected = false;
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              theme: ThemeData(brightness: brightness),
              home: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(1.6)),
                child: Scaffold(
                  body: ListView(
                    children: [
                      LyricSearchResult(
                        track: candidate(1),
                        probes: probes,
                        onTap: () => selected = true,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('4:51'), findsOneWidget);
        expect(find.textContaining('粤语'), findsNothing);
        expect(find.text('语种未知'), findsNothing);
        final badges = tester.widget<Wrap>(find.byType(Wrap));
        expect(
          find.descendant(
            of: find.byWidget(badges.children.first),
            matching: find.text('4:51'),
          ),
          findsOneWidget,
        );
        for (final label in ['逐字', '翻译', '罗马音']) {
          expect(find.text(label), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
        await tester.tap(find.text(candidate(1).title));
        expect(selected, isTrue);
      });
    }
  }

  testWidgets('failed probes retry and show confirmed missing features', (
    tester,
  ) async {
    var calls = 0;
    final pending = Completer<LyricText>();
    final probes = LyricSearchProbes((_) {
      calls++;
      return calls == 1 ? pending.future : Future.value(lyrics(word: false));
    });
    addTearDown(probes.dispose);
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: Scaffold(
            body: LyricSearchResult(
              track: candidate(1),
              probes: probes,
              onTap: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('正在读取歌词类型…'), findsOneWidget);
    expect(find.text('4:51'), findsOneWidget);
    expect(find.text('无翻译'), findsNothing);
    pending.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('类型读取失败，点击重试'));
    await tester.pumpAndSettle();
    expect(calls, 2);
    for (final label in ['逐行', '无翻译', '无罗马音']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });
}
