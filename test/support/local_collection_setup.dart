import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/widgets/baka_pull_to_refresh.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> initializeLocalCollectionPlayer() async {
  activeLanguage = 'zh-Hans';
  SharedPreferences.setMockInitialValues({});
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('com.ryanheise.audio_session'),
        (_) async => null,
      );
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final directory = await Directory.systemTemp.createTemp('baka-local-detail-');
  await databaseFactory.setDatabasesPath(directory.path);
  await LibraryService.open();
  final db = await LibraryDb.open();
  addTearDown(() async {
    await db.database.close();
    await directory.delete(recursive: true);
  });
  final bridge = await RustBridge.ensure({});
  final handler = BakaAudioHandler();
  PlayerService.init(handler, bridge);
  addTearDown(handler.player.dispose);
}

Finder collectionPlayAll() {
  if (find.byType(CustomScrollView).evaluate().isNotEmpty) {
    return find.textContaining('播放全部 (').first;
  }
  return find.textContaining(RegExp('播放整张专辑|播放艺术家全部曲目|播放文件夹全部曲目')).first;
}

Future<void> tapCollectionText(WidgetTester tester, String text) async {
  final target = find.text(text);
  if (find.byType(CustomScrollView).evaluate().isNotEmpty) {
    await tester.scrollUntilVisible(
      target,
      400,
      scrollable: find
          .descendant(
            of: find.byType(CustomScrollView).last,
            matching: find.byType(Scrollable),
          )
          .first,
    );
  }
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      target,
      500,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 100,
    );
  }
  await tester.ensureVisible(target.last);
  await tester.tap(target.last);
  await tester.pumpAndSettle();
}

Future<void> reachCollectionEnd(WidgetTester tester) async {
  final scrollable = find.byType(Scrollable).first;
  for (var i = 0; i < 18; i++) {
    final state = tester.state<ScrollableState>(scrollable);
    state.position.jumpTo(state.position.maxScrollExtent);
    await tester.pumpAndSettle();
  }
}

Future<void> refreshCollection(WidgetTester tester) async {
  final state = tester.state<ScrollableState>(find.byType(Scrollable).first);
  state.position.jumpTo(0);
  await tester.pumpAndSettle();
  final refresh = find.byType(BakaPullToRefresh).first;
  final scrollable = find
      .descendant(of: refresh, matching: find.byType(Scrollable))
      .first;
  await tester.drag(scrollable, const Offset(0, 400));
  await tester.pumpAndSettle();
}

Future<void> resetCollectionScroll(WidgetTester tester) async {
  tester
      .state<ScrollableState>(find.byType(Scrollable).first)
      .position
      .jumpTo(0);
  await tester.pumpAndSettle();
}
