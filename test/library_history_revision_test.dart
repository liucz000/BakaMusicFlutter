import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/local_music/local_listen_page.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_music_session.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// The logger is supplied by the existing sqflite_common_ffi test dependency.
// ignore: depend_on_referenced_packages
import 'package:sqflite_common/sqflite_logger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _EmptyLocalLibrary implements LocalLibraryService {
  @override
  Future<List<LocalMetadataEntry>> allMetadataPage({
    String? query,
    String? afterId,
    int limit = 50,
  }) async => [];

  @override
  Future<List<LocalCollectionSummary>> collectionIndex(
    String kind, {
    String? source,
    int limit = 50000,
  }) async => [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _HistorySession extends ChangeNotifier implements LocalMusicSession {
  @override
  final LocalLibraryService library = _EmptyLocalLibrary();
  @override
  LocalSource? get selected => null;
  @override
  int get revision => 0;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Home only rereads history for history mutations', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    var historyReads = 0;
    // Test-only SQL observation; no production logger or experimental API use.
    // ignore: experimental_member_use
    databaseFactory = SqfliteDatabaseFactoryLogger(
      databaseFactoryFfi,
      options: SqfliteLoggerOptions(
        log: (event) {
          if (event is SqfliteLoggerSqlEvent &&
              event.sql.startsWith('SELECT') &&
              event.sql.contains('FROM history')) {
            historyReads++;
          }
        },
      ),
    );
    late LibraryService library;
    late Database database;
    late Directory directory;
    late BakaAudioHandler handler;
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('baka-history-reads-');
      // The logger delegates getDatabasesPath but not setDatabasesPath.
      await databaseFactoryFfi.setDatabasesPath(directory.path);
      library = await LibraryService.open();
      database = (await LibraryDb.open()).database;
      expect(database.path, startsWith(directory.path));
      handler = BakaAudioHandler();
      PlayerService.init(handler, await RustBridge.ensure({}));
    });
    addTearDown(() async {
      await handler.player.dispose();
      await database.close();
      await directory.delete(recursive: true);
    });
    final session = _HistorySession();
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: LocalListenPage(
            session: Future.value(session),
            onOpenLibrary: () {},
            onSearchLibrary: () {},
            onAddDirectory: () async {},
            onPlay: (_, _) async {},
          ),
        ),
      ),
    );
    Future<void> drain() async {
      // Wait for real database I/O as well as the history decode isolate.
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() async {
          await database.rawQuery('SELECT 1');
          await Future<void>.delayed(const Duration(milliseconds: 10));
        });
        await tester.pump();
      }
    }

    await drain();
    expect(historyReads, 1);
    expect(find.text('Original track'), findsNothing);
    final track = Track(
      providerId: Track.localProviderId,
      id: 'history-track',
      title: 'Original track',
      raw: const {'assetId': 'asset'},
    );
    await tester.runAsync(() => library.recordPlayStarted(track));
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => library.addListenedDuration(track, 15000));
    }
    await drain();
    expect(historyReads, 1);
    final stats = await tester.runAsync(() => library.listeningStatsSummary());
    expect(stats!.totalPlayCount, 1);
    expect(stats.totalListenedMs, 45000);
    for (final (mutate, visible) in <(Future<void> Function(), bool)>[
      (() => library.recordPlayed(track), true),
      (() => library.removeFromHistory(track), false),
      (() => library.recordPlayed(track), true),
      (() => library.clearHistory(), false),
      (() => library.recordPlayed(track), true),
      (() async => LibraryService.notifyPluginIdentitiesMigrated(), true),
    ]) {
      final before = historyReads;
      await tester.runAsync(mutate);
      await drain();
      expect(historyReads, before + 1);
      expect(
        find.text('Original track'),
        visible ? findsOneWidget : findsNothing,
      );
    }
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}
