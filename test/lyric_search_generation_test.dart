import 'dart:async';
import 'dart:convert';

import 'package:baka_music/features/search/lyric_search_result.dart';
import 'package:baka_music/features/search/search_page.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RustBridge bridge;
  const firstProvider = 'test.lyric-generation.first';
  const secondProvider = 'test.lyric-generation.second';

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    bridge = await RustBridge.ensure({});
    for (final provider in [firstProvider, secondProvider]) {
      final displayName = provider == firstProvider ? 'First' : 'Second';
      await bridge.importPlugin('$provider.js', '''
// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'$provider',sourceId:'generation.v1',name:'$displayName',author:'Fixture author',version:'1.0.0',supportedSearchType:['lyric'],capabilities:['search','lyrics.get']},handlers:{
search:async({query})=>({items:[{id:query,title:query}],nextCursor:null}),
lyrics:{get:async()=>({rawLrc:'[00:01.00]Generation fixture'})}}};
''');
    }
  });

  Future<LyricText?> probeResult(
    WidgetTester tester,
    Future<LyricText?> pending,
  ) async {
    var completed = false;
    LyricText? value;
    unawaited(
      pending.then((result) {
        value = result;
        completed = true;
      }),
    );
    for (var attempt = 0; attempt < 100 && !completed; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(completed, isTrue, reason: 'Probe must finish native lyric parsing');
    return value;
  }

  Future<LyricSearchResult> resultFor(
    WidgetTester tester,
    String query,
    String provider,
  ) async {
    for (var attempt = 0; attempt < 50; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      final rows = tester.widgetList<LyricSearchResult>(
        find.byType(LyricSearchResult),
      );
      for (final row in rows) {
        if (row.track.title == query && row.track.providerId == provider) {
          final loaded = await probeResult(tester, row.probes.load(row.track));
          expect(loaded?.parsedLines, isNotEmpty);
          await tester.pump();
          return row;
        }
      }
    }
    throw StateError('Search did not present $query on $provider');
  }

  testWidgets('page retires probe reuse on query, source, home and fallback', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'search.lyricSelection.v2',
      jsonEncode({'kind': 'music', 'providerId': firstProvider}),
    );
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: SearchPage(
            padding: EdgeInsets.zero,
            snackbarHost: MiuixSnackbarHostState(),
            initialQuery: 'First query',
            selectLyric: true,
          ),
        ),
      ),
    );

    final first = await resultFor(tester, 'First query', firstProvider);
    final firstFuture = first.probes.load(first.track);
    expect(identical(firstFuture, first.probes.load(first.track)), isTrue);
    await tester.enterText(find.byType(TextField), 'Second query');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    final second = await resultFor(tester, 'Second query', firstProvider);
    expect(second.probes, same(first.probes));
    final afterQuery = second.probes.load(first.track);
    expect(identical(afterQuery, firstFuture), isFalse);
    await probeResult(tester, afterQuery);

    final secondFuture = second.probes.load(second.track);
    await tester.tap(find.byKey(const ValueKey('search-tab-$secondProvider')));
    final switched = await resultFor(tester, 'Second query', secondProvider);
    expect(switched.probes, same(first.probes));
    final afterSource = switched.probes.load(second.track);
    expect(identical(afterSource, secondFuture), isFalse);
    await probeResult(tester, afterSource);

    final switchedFuture = switched.probes.load(switched.track);
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pump();
    expect(find.byType(LyricSearchResult), findsNothing);
    final afterHome = switched.probes.load(switched.track);
    expect(identical(afterHome, switchedFuture), isFalse);
    await probeResult(tester, afterHome);

    await tester.enterText(find.byType(TextField), 'Fallback query');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    final fallback = await resultFor(tester, 'Fallback query', secondProvider);
    final fallbackFuture = fallback.probes.load(fallback.track);
    await tester.runAsync(() => bridge.setPluginEnabled(secondProvider, false));
    final recovered = await resultFor(tester, 'Fallback query', firstProvider);
    expect(recovered.probes, same(first.probes));
    final afterFallback = recovered.probes.load(fallback.track);
    expect(identical(afterFallback, fallbackFuture), isFalse);
    await probeResult(tester, afterFallback);

    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });
}
