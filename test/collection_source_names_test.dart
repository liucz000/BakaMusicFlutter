import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/features/search/search_page.dart';
import 'package:baka_music/features/search/search_tabs.dart';
import 'package:baka_music/l10n/strings.dart';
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
  const providerId = 'test.collection.display-name';

  Future<void> install(String name) => bridge.importPlugin(
    'collection-display.js',
    v2Fixture(
      id: providerId,
      name: name,
      capabilities: ['collections.members', 'auth.status', 'search'],
      metadata: const {
        'supportedSearchType': ['music', 'album', 'artist', 'sheet'],
      },
      prelude: 'let calls=0;',
      handlers:
          '''
auth:{status:()=>calls},
search:({kind})=>({items:[{id:7,title:'Search '+kind,
  platformName:'Stale provider',...(kind==='album'?{date:'2026-11-28'}:{})}],nextCursor:null}),
collections:{members:({entity,kind})=>{
  calls++;
  if(entity.providerId!=='$providerId'||entity.id!==7)throw Error('lost typed owner');
  return {items:kind==='album'
    ?[{id:'album',title:'Artist album'}]
    :Array.from({length:80},(_,id)=>({id,title:'Song '+id})),nextCursor:null};
}}
''',
    ),
    expectedId: providerId,
  );

  setUpAll(() async {
    activeLanguage = 'zh-Hans';
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp(
      'baka-collection-display-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final db = await LibraryDb.open();
    addTearDown(() async {
      await db.database.close();
      await directory.delete(recursive: true);
    });
    bridge = await RustBridge.ensure({});
    PlayerService.init(BakaAudioHandler(), bridge);
  });

  tearDown(() async {
    if (bridge.installedPluginInfo(providerId) != null) {
      await bridge.removePlugin(providerId);
    }
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
  }

  test(
    'entity presentation keeps creators, dates and local captions',
    () async {
      await install('Current provider');
      MusicEntity entity(Map<String, dynamic> raw) => MusicEntity(
        providerId: providerId,
        kind: SearchKind.album,
        raw: {'id': 7, ...raw},
      );
      final noCreator = entity({
        'platformName': 'Stale provider',
        'date': ' 2026-11-28 ',
      });
      expect(noCreator.subtitle, 'Current provider');
      expect(noCreator.searchSubtitle, 'Current provider · 2026-11-28');
      expect(noCreator.toPluginJson()['providerId'], providerId);
      expect(noCreator.toPluginJson()['id'], 7);
      expect(noCreator.raw['platformName'], 'Stale provider');
      expect(noCreator.raw['date'], ' 2026-11-28 ');
      expect(entity({'author': '<em>Creator</em>'}).subtitle, 'Creator');
      expect(
        entity({
          'artist': [
            {'name': '<em>One</em>'},
            {'nickname': 'Two'},
          ],
        }).subtitle,
        'One / Two',
      );
      expect(
        const MusicEntity.local(
          ownerId: 'baka',
          kind: SearchKind.sheet,
          raw: {'artist': '我的音乐库'},
        ).subtitle,
        '我的音乐库',
      );
      expect(
        const MusicEntity.local(
          ownerId: Track.localProviderId,
          kind: SearchKind.sheet,
          raw: {},
        ).subtitle,
        '本地音乐',
      );
      await install('Provider <em>name</em>');
      expect(noCreator.subtitle, 'Provider <em>name</em>');
      expect(noCreator.searchSubtitle, 'Provider <em>name</em> · 2026-11-28');
    },
  );

  testWidgets('search creator fallbacks and selectors follow current names', (
    tester,
  ) async {
    await tester.runAsync(() => install('Original provider'));
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: SearchPage(
            padding: EdgeInsets.zero,
            snackbarHost: MiuixSnackbarHostState(),
            initialQuery: 'browse',
          ),
        ),
      ),
    );
    await settle(tester);

    Future<void> expectResults(String name) async {
      for (final kind in [
        SearchKind.artist,
        SearchKind.album,
        SearchKind.sheet,
      ]) {
        tester
            .widgetList<SearchTabs>(find.byType(SearchTabs))
            .singleWhere((tabs) => !tabs.secondary)
            .onSelected(kind.key);
        await settle(tester);
        final row = find
            .ancestor(
              of: find.text('Search ${kind.key}'),
              matching: find.byType(InkWell),
            )
            .first;
        expect(
          find.descendant(
            of: row,
            matching: find.text(
              kind == SearchKind.album ? '$name · 2026-11-28' : name,
            ),
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widgetList<SearchTabs>(find.byType(SearchTabs))
              .singleWhere((tabs) => tabs.secondary)
              .labels[providerId],
          name,
        );
        expect(find.text(providerId), findsNothing);
        expect(find.text('fixture.v1'), findsNothing);
        expect(find.text('Stale provider'), findsNothing);
      }
    }

    await expectResults('Original provider');
    await tester.runAsync(() => install('Renamed provider'));
    await settle(tester);
    expect(find.text('Original provider'), findsNothing);
    await expectResults('Renamed provider');
    await tester.tap(find.text('Search sheet'));
    await settle(tester);
    final page = tester.widget<CollectionPage>(find.byType(CollectionPage));
    expect(page.entity.providerId, providerId);
    expect(page.entity.id, 7);
    expect(page.entity.kind, SearchKind.sheet);
    expect(
      tester.widget<CollectionView>(find.byType(CollectionView)).subtitle,
      'Renamed provider · ${SearchKind.sheet.label}',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (kind, chart) in [
    (SearchKind.artist, false),
    (SearchKind.sheet, true),
    (SearchKind.sheet, false),
    (SearchKind.album, false),
  ]) {
    testWidgets(
      '$kind chart=$chart detail refreshes only names after plugin changes',
      (tester) async {
        await tester.runAsync(() => install('Original provider'));
        tester.view.physicalSize = const Size(430, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final entity = MusicEntity(
          providerId: providerId,
          kind: kind,
          raw: {
            'id': 7,
            'title': 'Collection',
            'platformName': 'Stale provider',
            if (chart) 'type': 'chart',
            if (chart) '_discoveryTopList': true,
          },
        );
        await tester.pumpWidget(
          MaterialApp(home: CollectionPage(entity: entity)),
        );
        await settle(tester);
        CollectionView view() =>
            tester.widget<CollectionView>(find.byType(CollectionView));
        void expectName(String name) {
          expect(view().subtitle, '$name · ${kind.label}');
          expect(find.text(providerId), findsNothing);
          expect(find.text('fixture.v1'), findsNothing);
          expect(find.text('Stale provider'), findsNothing);
        }

        expectName('Original provider');
        expect(view().tracks, hasLength(80));
        final originalTracks = List<Track>.of(view().tracks);
        expect(originalTracks.first.providerId, providerId);
        expect(originalTracks.first.id, 0);
        expect(
          await tester.runAsync(
            () => bridge.callProviderCapability(providerId, 'auth.status', {}),
          ),
          1,
        );

        ListTile? albumRow;
        if (kind == SearchKind.artist) {
          tester
              .widget<SegmentedButton<bool>>(find.byType(SegmentedButton<bool>))
              .onSelectionChanged!({true});
          await settle(tester);
          albumRow = tester.widget<ListTile>(
            find.widgetWithText(ListTile, 'Artist album'),
          );
          expect((albumRow.subtitle! as Text).data, 'Original provider');
        } else {
          await tester.drag(
            find.byType(CustomScrollView),
            const Offset(0, -500),
          );
          await tester.pumpAndSettle();
        }
        final scroll = view().controller!;
        final offset = scroll.offset;
        void expectRetainedContent() {
          if (kind == SearchKind.artist) {
            expect(view().albumMode, isTrue);
            expect(
              find.widgetWithText(ListTile, 'Artist album'),
              findsOneWidget,
            );
          } else {
            expect(view().tracks, orderedEquals(originalTracks));
          }
        }

        await tester.runAsync(() => install('Renamed provider'));
        await settle(tester);
        expectName('Renamed provider');
        expect(scroll.offset, closeTo(offset, .01));
        expectRetainedContent();
        expect(
          await tester.runAsync(
            () => bridge.callProviderCapability(providerId, 'auth.status', {}),
          ),
          0,
          reason: 'display metadata changes must not refetch collection pages',
        );
        if (albumRow != null) {
          expect(
            (tester
                        .widget<ListTile>(
                          find.widgetWithText(ListTile, 'Artist album'),
                        )
                        .subtitle!
                    as Text)
                .data,
            'Renamed provider',
          );
        }

        await tester.runAsync(() => bridge.setPluginEnabled(providerId, false));
        await settle(tester);
        expect(bridge.pluginFor(providerId), isNull);
        expectName('Renamed provider');
        expectRetainedContent();
        expect(scroll.offset, closeTo(offset, .01));

        await tester.runAsync(() => bridge.removePlugin(providerId));
        await settle(tester);
        expectName('音乐插件');
        expectRetainedContent();
        expect(scroll.offset, closeTo(offset, .01));
        expect(entity.providerId, providerId);
        expect(entity.toPluginJson()['id'], 7);
        if (kind == SearchKind.artist) {
          tester
              .widget<SegmentedButton<bool>>(find.byType(SegmentedButton<bool>))
              .onSelectionChanged!({false});
          await settle(tester);
          expect(view().tracks, orderedEquals(originalTracks));
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
