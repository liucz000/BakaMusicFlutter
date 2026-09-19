import 'dart:io';
import 'dart:convert';

import 'package:baka_music/features/plugins/plugins_page.dart';
import 'package:baka_music/rust/bridge.dart';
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

  for (final width in [320.0, 900.0]) {
    testWidgets('batch selection and confirmed atomic deletion at $width', (
      tester,
    ) async {
      await tester.runAsync(() async {
        for (final name in ['First', 'Second']) {
          await bridge.importPlugin(
            '$name.js',
            "module.exports={platform:'$name',search:async()=>({data:[]})}",
            kind: 'native',
          );
        }
        await bridge.importPlugin('lx.js', '''
/** @name Batch LX */
lx.on(lx.EVENT_NAMES.request, async()=> 'https://example.test/audio');
lx.send(lx.EVENT_NAMES.inited,{sources:{tx:{actions:['musicUrl'],qualitys:['128k']}}});
''', kind: 'lx');
      });
      addTearDown(
        () => bridge.removePlugins(
          bridge.installedPlugins.map((p) => p['platform']!).toList(),
        ),
      );
      await showPage(tester, width);
      expect(find.byType(MiuixCheckbox), findsNWidgets(3));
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
      await tester.tap(find.text('全选'));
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
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      expect(find.text('已选择 0 个插件'), findsOneWidget);
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('LX 音源 1'));
      await tester.pumpAndSettle();
      expect(find.text('已选择 2 个插件'), findsOneWidget);
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      expect(find.text('已选择 3 个插件'), findsOneWidget);
      await tester.tap(find.text('清空选择'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('普通插件 2'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全选'));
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
      expect(bridge.installedPlugins.single['kind'], 'lx');
      expect(bridge.catalogRevision.value, revision + 1);
      expect(find.text('已删除 2 个插件'), findsOneWidget);
      expect(find.text('已选择 0 个插件'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(jsonDecode(prefs.getString('plugins.sources.v1')!), hasLength(1));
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
    await tester.runAsync(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        requests.add(request.uri.path);
        if (request.uri.path == '/bad.js') {
          request.response.statusCode = 500;
        } else {
          request.response.write(
            "module.exports={platform:'Good',version:'2',search:async()=>({data:[]})}",
          );
        }
        await request.response.close();
      });
      for (final name in ['Bad', 'Good', 'Local']) {
        await bridge.importPlugin(
          '$name.js',
          "module.exports={platform:'$name',version:'1',search:async()=>({data:[]})}",
          srcUrl: name == 'Local'
              ? ''
              : 'http://127.0.0.1:${server.port}/${name.toLowerCase()}.js',
          kind: 'native',
        );
      }
      await bridge.setPluginEnabled(
        bridge.installedPlugins[1]['platform']!,
        false,
      );
    });
    addTearDown(() async {
      await server.close(force: true);
      await bridge.removePlugins(
        bridge.installedPlugins.map((p) => p['platform']!).toList(),
      );
    });
    await showPage(tester, 320);
    await tester.tap(find.text('全选'));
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
    expect(requests, ['/bad.js', '/good.js']);
    expect(bridge.installedPlugins, hasLength(3));
    expect(bridge.installedPlugins[1]['enabled'], 'false');
    expect(
      bridge
          .installedPluginInfo(bridge.installedPlugins[1]['platform']!)
          ?.version,
      '2',
    );
    expect(find.textContaining('批量更新完成：成功 1，失败 1，跳过 1'), findsOneWidget);
    expect(find.text('已选择 2 个插件'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
