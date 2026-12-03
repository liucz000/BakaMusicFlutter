import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:baka_music/features/plugins/plugins_page.dart';
import 'package:baka_music/rust/bridge.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RustBridge bridge;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    bridge = await RustBridge.ensure({});
  });

  Future<void> showPage(WidgetTester tester, double width) async {
    tester.view.physicalSize = Size(width, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MiuixSystemTheme(child: MaterialApp(home: PluginsPage())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('批量管理'));
    await tester.pumpAndSettle();
  }

  for (final size in [Size(320, 640), Size(900, 540), Size(568, 320)]) {
    testWidgets('batch actions stay reachable after scrolling at $size', (
      tester,
    ) async {
      await tester.runAsync(() async {
        for (var i = 0; i < 18; i++) {
          await bridge.importPlugin(
            '$i.js',
            "// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',id:'test.scroll$i',name:'Music source $i',author:'Tests',sourceId:'fixture.v1',version:'1.0.0',capabilities:['search']},handlers:{search:()=>({items:[],nextCursor:null})}}",
          );
        }
      });
      addTearDown(
        () => bridge.removePlugins(
          bridge.installedPlugins.map((p) => p['id']!).toList(),
        ),
      );
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(size.height < 400 ? 1.6 : 1),
              ),
              child: child!,
            ),
            home: const PluginsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('批量管理'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('plugin-batch-select-all')));
      await tester.pumpAndSettle();
      final update = find.byKey(const ValueKey('plugin-batch-update'));
      final before = tester.getRect(update);
      await tester.drag(
        find.byKey(const ValueKey('plugin-list')),
        const Offset(0, -2400),
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(update), before);
      expect(update.hitTestable(), findsOneWidget);
      expect(
        find.byKey(const ValueKey('plugin-batch-delete')).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('plugin-batch-select-all')).hitTestable(),
        findsOneWidget,
      );
      expect(find.byTooltip('完成选择').hitTestable(), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('plugin-batch-delete')));
      await tester.pumpAndSettle();
      expect(find.text('删除选中的 18 个插件？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
  for (final width in [320.0, 900.0]) {
    testWidgets('batch selection and confirmed atomic deletion at $width', (
      tester,
    ) async {
      await tester.runAsync(() async {
        for (final name in ['First', 'Second']) {
          await bridge.importPlugin(
            '$name.js',
            "// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',id:'test.${name.toLowerCase()}',name:'$name',author:'Tests',sourceId:'fixture.v1',version:'1.0.0',capabilities:['search']},handlers:{search:()=>({items:[],nextCursor:null})}}",
          );
        }
        await bridge.importPlugin(
          'resolver.js',
          "// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'resolver',id:'test.resolver',name:'Batch resolver',author:'Tests',sources:['fixture.v1'],version:'1.0.0',capabilities:['media.resolve']},handlers:{media:{resolve:()=>({url:'https://example.test/audio'})}}}",
        );
      });
      addTearDown(
        () => bridge.removePlugins(
          bridge.installedPlugins.map((p) => p['id']!).toList(),
        ),
      );
      await showPage(tester, width);
      expect(find.byType(Checkbox), findsNWidgets(2));
      for (final checkbox in tester.widgetList<Checkbox>(
        find.byType(Checkbox),
      )) {
        expect(checkbox.shape, isA<CircleBorder>());
      }
      expect(find.byTooltip('全选'), findsOneWidget);
      expect(find.text('全选'), findsNothing);
      expect(find.byIcon(Icons.select_all_rounded), findsOneWidget);
      expect(tester.widget<Text>(find.text('已选择 0 个插件')).style?.fontSize, 17);
      expect(find.byIcon(Icons.check_box_outline_blank_rounded), findsNothing);
      expect(
        tester
            .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, '批量删除'))
            .onPressed,
        isNull,
      );
      final controls = ['select-all', 'clear', 'update', 'delete'];
      final before = [
        for (final control in controls)
          tester.getRect(find.byKey(ValueKey('plugin-batch-$control'))),
      ];
      await tester.tap(find.byKey(const ValueKey('plugin-batch-select-all')));
      await tester.pumpAndSettle();
      expect(find.text('已选择 2 个插件'), findsOneWidget);
      expect([
        for (final control in controls)
          tester.getRect(find.byKey(ValueKey('plugin-batch-$control'))),
      ], before);

      expect(
        tester
            .widgetList<Switch>(find.byType(Switch))
            .every((s) => s.onChanged == null),
        isTrue,
      );
      await tester.tap(find.byKey(const ValueKey('plugin-batch-select-all')));
      await tester.pumpAndSettle();
      expect(find.text('已选择 0 个插件'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('plugin-batch-select-all')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('解析插件 1'));
      await tester.pumpAndSettle();
      expect(find.text('已选择 2 个插件'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('plugin-batch-select-all')));
      await tester.pumpAndSettle();
      expect(find.text('已选择 3 个插件'), findsOneWidget);
      await tester.tap(find.byTooltip('清空选择'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('音乐插件 2'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('plugin-batch-select-all')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('批量删除'));
      await tester.pumpAndSettle();
      expect(find.text('删除选中的 2 个插件？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(bridge.installedPlugins, hasLength(3));
      await tester.tap(find.text('批量删除'));
      await tester.pumpAndSettle();
      final revision = bridge.catalogRevision.value;
      await tester.tap(find.text('删除'));
      for (var i = 0; i < 100; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        if (find.text('已删除 2 个插件').evaluate().isNotEmpty) break;
      }
      await tester.pumpAndSettle();
      expect(bridge.installedPlugins.single['kind'], 'resolver');
      expect(bridge.catalogRevision.value, revision + 1);
      expect(find.text('已删除 2 个插件'), findsOneWidget);
      expect(find.text('已选择 0 个插件'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(
        (jsonDecode(prefs.getString('plugins.registry.v2')!) as Map)['plugins'],
        hasLength(1),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('batch update continues after failures and skips local plugins', (
    tester,
  ) async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    late HttpServer server;
    final requests = <String>[];
    final goodRequested = Completer<void>();
    await tester.runAsync(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        requests.add(request.uri.path);
        if (request.uri.path == '/bad.js') {
          await goodRequested.future.timeout(const Duration(seconds: 5));
          request.response.statusCode = 500;
        } else {
          goodRequested.complete();
          request.response.write(
            "// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',id:'test.good',name:'Good',author:'Tests',sourceId:'fixture.v1',version:'2.0.0',capabilities:['search']},handlers:{search:()=>({items:[],nextCursor:null})}}",
          );
        }
        await request.response.close();
      });
      for (final name in ['Bad', 'Good', 'Local']) {
        await bridge.importPlugin(
          '$name.js',
          "// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',id:'test.${name.toLowerCase()}',name:'$name',author:'Tests',sourceId:'fixture.v1',version:'1.0.0',capabilities:['search']},handlers:{search:()=>({items:[],nextCursor:null})}}",
          srcUrl: name == 'Local'
              ? ''
              : 'http://127.0.0.1:${server.port}/${name.toLowerCase()}.js',
        );
      }
      await bridge.setPluginEnabled(bridge.installedPlugins[1]['id']!, false);
    });
    addTearDown(() async {
      await server.close(force: true);
      await bridge.removePlugins(
        bridge.installedPlugins.map((p) => p['id']!).toList(),
      );
    });
    await showPage(tester, 320);
    await tester.tap(find.byKey(const ValueKey('plugin-batch-select-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('批量更新'));
    for (var i = 0; i < 200; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      if (find.textContaining('批量更新完成：').evaluate().isNotEmpty) break;
    }
    await tester.pumpAndSettle();
    expect(requests, unorderedEquals(['/bad.js', '/good.js']));
    expect(find.textContaining('test.bad:'), findsOneWidget);
    expect(bridge.installedPlugins, hasLength(3));
    expect(bridge.installedPlugins[1]['enabled'], 'false');
    expect(
      bridge.installedPluginInfo(bridge.installedPlugins[1]['id']!)?.version,
      '2.0.0',
    );
    expect(find.textContaining('批量更新完成：成功 1，失败 1，跳过 1'), findsOneWidget);
    expect(find.text('已选择 2 个插件'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
