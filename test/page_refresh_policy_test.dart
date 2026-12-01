import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/features/comments/music_comments_page.dart';
import 'package:baka_music/features/search/search_page.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/v2_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RustBridge bridge;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    final directory = await Directory.systemTemp.createTemp(
      'baka-page-refresh-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final db = await LibraryDb.open();
    bridge = await RustBridge.ensure({});
    PlayerService.init(BakaAudioHandler(), bridge);
    addTearDown(() async {
      await db.database.close();
      await directory.delete(recursive: true);
    });
  });

  Future<void> waitFor(WidgetTester tester, bool Function() ready) async {
    for (var i = 0; i < 200 && !ready(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(ready(), isTrue);
    expect(tester.takeException(), isNull);
  }

  Widget host(Widget page) => MiuixSystemTheme(child: MaterialApp(home: page));

  testWidgets(
    'artist refresh replaces both tabs and hydration; failed refresh keeps content',
    (tester) async {
      const id = 'fixture.artist-refresh';
      await tester.runAsync(
        () => bridge.importPlugin(
          '$id.js',
          v2Fixture(
            id: id,
            capabilities: [
              'collections.members',
              'entities.get',
              'auth.status',
            ],
            prelude: 'let revision=1,failing=false,reads={music:0,album:0,entity:0};',
            handlers: """auth:{status:async({action})=>{if(action==='advance')revision++;if(action==='fail')failing=true;return reads}},
      entities:{get:async({entity},sdk)=>{reads.entity++;if(failing)throw Error('offline');return {...entity,description:'header '+(sdk.settings.account||'A')+' '+revision}}},
      collections:{members:async({kind},sdk)=>{reads[kind]++;if(failing)throw Error('offline');return {items:[{id:kind+revision,title:(sdk.settings.account||'A')+' '+kind+' '+revision}],nextCursor:null,entity:{songCount:revision,albumCount:revision}}}}""",
          ),
        ),
      );
      await tester.pumpWidget(
        host(
          const CollectionPage(
            entity: MusicEntity(
              providerId: id,
              kind: SearchKind.artist,
              raw: {'id': 7, 'title': 'Artist'},
            ),
          ),
        ),
      );
      CollectionView view() =>
          tester.widget<CollectionView>(find.byType(CollectionView));
      await waitFor(
        tester,
        () => view().tracks.isNotEmpty && view().description == 'header A 1',
      );
      void albums(bool value) => tester
          .widget<SegmentedButton<bool>>(find.byType(SegmentedButton<bool>))
          .onSelectionChanged!({value});
      albums(true);
      await waitFor(tester, () => find.text('A album 1').evaluate().isNotEmpty);
      await tester.runAsync(
        () => bridge.callEntry(id, 'auth.status', [
          {'action': 'advance'},
        ]),
      );
      await tester.runAsync(() async => await (view().onRefresh as dynamic)());
      await tester.pump();
      expect(find.text('A album 2'), findsOneWidget);
      expect(view().description, 'header A 2');
      albums(false);
      await tester.pump();
      expect(view().tracks.single.title, 'A music 2');
      expect(
        await tester.runAsync(() => bridge.callEntry(id, 'auth.status', [{}])),
        {'music': 2, 'album': 2, 'entity': 2},
      );
      await tester.runAsync(
        () => bridge.callEntry(id, 'auth.status', [
          {'action': 'fail'},
        ]),
      );
      await tester.runAsync(() async => await (view().onRefresh as dynamic)());
      await tester.pump();
      expect(view().tracks.single.title, 'A music 2');
      expect(view().description, 'header A 2');
      await tester.runAsync(
        () => bridge.setPluginVariables(id, {'account': 'B'}),
      );
      await waitFor(
        tester,
        () =>
            view().tracks.isNotEmpty &&
            view().tracks.single.title == 'B music 1' &&
            view().description == 'header B 1',
      );
      albums(true);
      await waitFor(tester, () => find.text('B album 1').evaluate().isNotEmpty);
      expect(find.text('A album 2'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'search manual refresh and same-ID context update reach current provider',
    (tester) async {
      const id = 'fixture.search-refresh';
      await tester.runAsync(
        () => bridge.importPlugin(
          '$id.js',
          v2Fixture(
            id: id,
            capabilities: ['search', 'discovery.hotSearch', 'auth.status'],
            metadata: {
              'supportedSearchType': ['music'],
            },
            prelude: 'let revision=1,reads=0;',
            handlers: """auth:{status:async({action})=>{if(action==='advance')revision++;return reads}},search:async(_,sdk)=>{reads++;return {items:[{id:revision,title:(sdk.settings.account||'A')+' result '+revision}],nextCursor:null}},discovery:{hotSearch:async()=>({items:[],nextCursor:null})}""",
          ),
        ),
      );
      await tester.pumpWidget(
        host(
          SearchPage(
            padding: EdgeInsets.zero,
            snackbarHost: MiuixSnackbarHostState(),
            initialQuery: 'same query',
            initialProviderId: id,
          ),
        ),
      );
      await waitFor(
        tester,
        () => find.text('A result 1').evaluate().isNotEmpty,
      );
      bridge.catalogRevision.value++;
      await tester.pump();
      expect(
        await tester.runAsync(() => bridge.callEntry(id, 'auth.status', [{}])),
        1,
      );
      await tester.runAsync(
        () => bridge.callEntry(id, 'auth.status', [
          {'action': 'advance'},
        ]),
      );
      await tester.tap(find.byTooltip('刷新结果'));
      await waitFor(
        tester,
        () => find.text('A result 2').evaluate().isNotEmpty,
      );
      expect(
        await tester.runAsync(() => bridge.callEntry(id, 'auth.status', [{}])),
        2,
      );
      await tester.enterText(find.byType(TextField), 'unsent edit');
      await tester.runAsync(
        () => bridge.setPluginVariables(id, {'account': 'B'}),
      );
      await waitFor(
        tester,
        () => find.text('B result 1').evaluate().isNotEmpty,
      );
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'unsent edit',
      );
      expect(find.text('A result 2'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'comments refresh bypasses cached roots and same-ID changes reload threads',
    (tester) async {
      const id = 'fixture.comments-refresh';
      await tester.runAsync(
        () => bridge.importPlugin(
          '$id.js',
          v2Fixture(
            id: id,
            capabilities: ['comments.list', 'auth.status'],
            prelude: 'let revision=1,reads=0;',
            handlers: """auth:{status:async({action})=>{if(action==='advance')revision++;return reads}},comments:{list:async({replyContext},sdk)=>{reads++;const account=sdk.settings.account||'A';return {items:[{id:replyContext?'reply':'root',comment:account+(replyContext?' reply ':' comment ')+revision,nickName:'Listener',replies:[],...(!replyContext?{replyCount:1,replyContext:{thread:'root'}}:{})}],nextCursor:null}}}""",
          ),
        ),
      );
      await tester.pumpWidget(
        host(
          MusicCommentsPage(
            track: Track(providerId: id, id: 1, title: 'Song'),
          ),
        ),
      );
      await waitFor(
        tester,
        () => find.text('A comment 1').evaluate().isNotEmpty,
      );
      await tester.tap(find.text('1 条回复'));
      await waitFor(tester, () => find.text('A reply 1').evaluate().isNotEmpty);
      await tester.runAsync(
        () => bridge.callEntry(id, 'auth.status', [
          {'action': 'advance'},
        ]),
      );
      await tester.tap(find.byTooltip('刷新评论'));
      await waitFor(
        tester,
        () => find.text('A comment 2').evaluate().isNotEmpty,
      );
      expect(find.text('A reply 1'), findsNothing);
      await tester.runAsync(
        () => bridge.setPluginVariables(id, {'account': 'B'}),
      );
      await waitFor(
        tester,
        () => find.text('B comment 1').evaluate().isNotEmpty,
      );
      expect(find.text('A comment 2'), findsNothing);
      await tester.tap(find.text('1 条回复'));
      await waitFor(tester, () => find.text('B reply 1').evaluate().isNotEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
