import 'support/v2_fixture.dart';

import 'dart:async';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/features/library/library_page.dart';
import 'package:baka_music/features/library/library_stat_card.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:baka_music/services/workspace_application.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/workspace_startup.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late LibraryDb db;
  late LibraryService library;
  late RustBridge bridge;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp(
      'baka-workspace-detail-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    library = await LibraryService.open();
    db = await LibraryDb.open();
    bridge = await RustBridge.ensureCore();
    PlayerService.init(BakaAudioHandler(), bridge);
    addTearDown(() async {
      await db.database.close();
      await directory.delete(recursive: true);
    });
  });

  testWidgets(
    'remote detail waits expire, local detail continues and library refresh stays online',
    (tester) async {
      late WorkspaceService policy;
      late WorkspaceApplication app;
      await tester.runAsync(() async {
        policy = WorkspaceService.native(bridge);
        await policy.restore();
        app = WorkspaceApplication.attach(
          policy: policy,
          bridge: bridge,
          downloads: WorkspaceStartupStep(
            WorkspaceNetworkCapability.download,
            (_, _) async {},
            stop: () async {},
          ),
        );
        await app.runtime.unlock(confirmed: true);
        await app.runtime.switchMode(WorkspaceMode.online);
        await bridge.importPlugin(
          'details.js',
          v2Fixture(
            id: 'fixture.details',
            capabilities: ['collections.members', 'auth.status'],
            prelude: 'let n=0;',
            handlers: """auth:{status:async()=>n},collections:{members:async({kind})=>{n++;return {items:kind==='album'?[{id:10,title:'Remote album',artist:'Fixture'}]:[{id:1,title:'Remote song',artist:'Fixture'}],nextCursor:null};}}""",
          ),
        );
      });
      addTearDown(() async {
        if (app.runtime.operational) await app.close();
        app.dispose();
        policy.dispose();
      });
      final provider = bridge.pluginPermitProvider!;
      var release = Completer<void>();
      var captures = 0;
      Future<Map<String, dynamic>> delayed() async {
        final token = (await policy.acquire(WorkspaceNetworkCapability.plugin))
            .toNativeToken();
        captures++;
        await release.future;
        return token;
      }

      bridge.pluginPermitProvider = delayed;
      final localRevision = ValueNotifier(0), tab = ValueNotifier(2);
      addTearDown(() {
        localRevision.dispose();
        tab.dispose();
      });
      final localTracks = <Track>[
        Track(providerId: 'local-fixture', id: 1, title: 'Local one'),
      ];
      Widget view(int index) => MiuixSystemTheme(
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: IndexedStack(
              index: index,
              children: [
                const CollectionPage(
                  entity: MusicEntity(
                    providerId: 'fixture.details',
                    kind: SearchKind.artist,
                    raw: {'id': 1, 'title': 'Remote artist'},
                  ),
                ),
                CollectionPage(
                  entity: const MusicEntity(
                    providerId: 'local-fixture',
                    kind: SearchKind.sheet,
                    raw: {'id': 2, 'title': 'Local list'},
                  ),
                  localLoader: () async => List.of(localTracks),
                  localRevision: localRevision,
                ),
                LibraryPage(
                  padding: EdgeInsets.zero,
                  tabNotifier: tab,
                  snackbarHost: MiuixSnackbarHostState(),
                ),
              ],
            ),
          ),
        ),
      );
      Future<void> settle() async {
        for (var i = 0; i < 20; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
      }

      Future<T> drive<T>(Future<T> work) async {
        var done = false;
        final result = work.whenComplete(() => done = true);
        for (var i = 0; i < 150 && !done; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(done, true, reason: 'workspace action must complete');
        return result;
      }

      CollectionView collection(String title) => tester
          .widgetList<CollectionView>(
            find.byType(CollectionView, skipOffstage: false),
          )
          .singleWhere((v) => v.title == title);
      String? favorites() => tester
          .widgetList<LibraryStatCard>(
            find.byType(LibraryStatCard, skipOffstage: false),
          )
          .singleWhere((v) => v.label == '我喜欢')
          .value;
      await tester.pumpWidget(view(0));
      await settle();
      expect(
        captures,
        1,
        reason: 'local list and database reading require no plugin permit',
      );
      expect(collection('Local list').tracks.single.title, 'Local one');
      expect(favorites(), '0 首');
      await drive(app.runtime.switchMode(WorkspaceMode.local));
      localTracks.add(
        Track(providerId: 'local-fixture', id: 2, title: 'Local two'),
      );
      localRevision.value++;
      await settle();
      expect(collection('Local list').tracks.length, 2);
      await drive(
        library.toggleFavorite(
          Track(
            providerId: 'fixture.details',
            id: 3,
            title: 'Favorite fixture',
          ),
        ),
      );
      tab.value = 1;
      tab.value = 2;
      await settle();
      expect(favorites(), '0 首');
      expect(captures, 1);
      bridge.pluginPermitProvider = provider;
      await drive(app.runtime.switchMode(WorkspaceMode.online));
      await settle();
      expect(favorites(), '1 首');
      expect(collection('Remote artist').tracks.single.title, 'Remote song');
      var count = await drive(
        bridge.callEntry('fixture.details', 'auth.status', [{}]),
      );
      release.complete();
      await settle();
      expect(
        await drive(bridge.callEntry('fixture.details', 'auth.status', [{}])),
        count,
      );
      collection('Remote artist').onSearch!();
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'retained filter');
      await tester.pump(const Duration(milliseconds: 200));
      release = Completer<void>();
      bridge.pluginPermitProvider = delayed;
      tester
          .widget<SegmentedButton<bool>>(find.byType(SegmentedButton<bool>))
          .onSelectionChanged!({true});
      await settle();
      await drive(app.runtime.switchMode(WorkspaceMode.local));
      bridge.pluginPermitProvider = provider;
      await drive(app.runtime.switchMode(WorkspaceMode.online));
      await settle();
      expect(find.text('Remote album'), findsOneWidget);
      count = await drive(
        bridge.callEntry('fixture.details', 'auth.status', [{}]),
      );
      release.complete();
      await settle();
      expect(
        await drive(bridge.callEntry('fixture.details', 'auth.status', [{}])),
        count,
      );
      tester
          .widget<SegmentedButton<bool>>(find.byType(SegmentedButton<bool>))
          .onSelectionChanged!({false});
      await tester.pump();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'retained filter',
      );
      expect(
        collection('Remote artist').tracks,
        isEmpty,
        reason: 'retained filter still applies',
      );
      await tester.pumpWidget(const SizedBox());
      await drive(app.close());
      expect(tester.takeException(), isNull);
    },
  );
}
