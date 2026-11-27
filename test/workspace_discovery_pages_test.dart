import 'support/v2_fixture.dart';

import 'dart:async';

import 'package:baka_music/features/home/home_page.dart';
import 'package:baka_music/features/search/search_page.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_application.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/workspace_startup.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'retained home and search discard old admission and resume only online',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      late RustBridge bridge;
      late WorkspaceService policy;
      late WorkspaceApplication app;
      await tester.runAsync(() async {
        bridge = await RustBridge.ensureCore();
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
          'pages.js',
          v2Fixture(
            id: 'fixture.pages',
            capabilities: [
              'auth.status',
              'collections.get',
              'search',
              'discovery.playlistTags',
              'discovery.playlists',
              'discovery.charts',
              'discovery.hotSearch',
            ],
            metadata: {
              'supportedSearchType': ['music'],
            },
            prelude: 'let n=0,s=0;',
            handlers: """auth:{status:async()=>n},collections:{get:async()=>s},
          discovery:{playlistTags:async()=>{n++;return {items:[{id:'tag'}],nextCursor:null}},
          playlists:async()=>{n++;return {items:[{id:1,title:'Page fixture'}],nextCursor:null}},
          charts:async()=>{n++;return {items:[],nextCursor:null}},hotSearch:async()=>{n++;return {items:[{id:'hot',word:'Page hot'}],nextCursor:null}}},
          search:async()=>{n++;s++;return {items:[],nextCursor:null}}""",
          ),
        );
      });
      addTearDown(() async {
        if (app.runtime.operational) await app.close();
        app.dispose();
        policy.dispose();
      });
      final provider = bridge.pluginPermitProvider!;
      final release = Completer<void>();
      var captured = 0;
      bridge.pluginPermitProvider = () async {
        final token = (await policy.acquire(WorkspaceNetworkCapability.plugin))
            .toNativeToken();
        captured++;
        await release.future;
        return token;
      };
      Widget view(int index) => MiuixSystemTheme(
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: IndexedStack(
              index: index,
              children: [
                const HomePage(padding: EdgeInsets.zero),
                SearchPage(
                  padding: EdgeInsets.zero,
                  snackbarHost: MiuixSnackbarHostState(),
                  selectCover: true,
                  initialQuery: 'initial query',
                ),
              ],
            ),
          ),
        ),
      );
      Future<void> settleWork() async {
        for (var i = 0; i < 20; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
      }

      Future<T> drive<T>(Future<T> work) async {
        var completed = false;
        final observed = work.whenComplete(() => completed = true);
        for (var i = 0; i < 150 && !completed; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(
          completed,
          true,
          reason: 'workspace action must complete while widget microtasks are pumped',
        );
        return observed;
      }

      await tester.pumpWidget(view(0));
      await settleWork();
      expect(captured, greaterThanOrEqualTo(2));
      await drive(app.runtime.switchMode(WorkspaceMode.local));
      await settleWork();
      final localCaptures = captured;
      bridge.catalogRevision.value++;
      await settleWork();
      expect(captured, localCaptures);
      bridge.pluginPermitProvider = provider;
      await drive(app.runtime.switchMode(WorkspaceMode.online));
      await settleWork();
      expect(
        find.descendant(
          of: find.byKey(const PageStorageKey('home-recommendations')),
          matching: find.text('Page fixture'),
        ),
        findsOneWidget,
      );
      final before = await drive(
        bridge.callEntry('fixture.pages', 'auth.status', [{}]),
      );
      release.complete();
      await settleWork();
      final after = await tester.runAsync(
        () => bridge.callEntry('fixture.pages', 'auth.status', [{}]),
      );
      expect(after, before);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(view(1));
      await tester.pump();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'initial query',
      );
      expect(
        await drive(bridge.callEntry('fixture.pages', 'collections.get', [{}])),
        1,
      );
      await tester.enterText(find.byType(TextField), 'retained query');
      await drive(app.runtime.switchMode(WorkspaceMode.local));
      await drive(app.runtime.switchMode(WorkspaceMode.online));
      await settleWork();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'retained query',
      );
      await tester.pumpWidget(const SizedBox());
      await drive(app.close());
      expect(tester.takeException(), isNull);
    },
  );
}
