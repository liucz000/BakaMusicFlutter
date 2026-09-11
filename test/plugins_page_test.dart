import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/features/plugins/plugins_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await RustBridge.ensure({});
  });
  for (final width in [320.0, 900.0]) {
    testWidgets('plugin empty state and import controls fit width $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const MiuixSystemTheme(child: MaterialApp(home: PluginsPage())),
      );
      await tester.pumpAndSettle();
      expect(find.text('插件管理'), findsOneWidget);
      expect(find.text('添加插件'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(find.text('还没有普通插件'), findsOneWidget);
      await tester.tap(find.text('添加插件'));
      await tester.pumpAndSettle();
      expect(find.text('链接 / 订阅'), findsOneWidget);
      expect(find.text('导入插件'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('disabled native and LX plugins keep their display metadata', (
    tester,
  ) async {
    final bridge = RustBridge.instance;
    late PluginCatalogItem native;
    late PluginCatalogItem lx;
    late PluginCatalogItem other;
    await tester.runAsync(() async {
      await bridge.importPlugin(
        'metadata-native.js',
        "module.exports={platform:'Metadata Native',version:'1.2',author:'Baka',description:'普通插件说明',search:async()=>({data:[]})}",
      );
      await bridge.importPlugin(
        'metadata-other.js',
        "module.exports={platform:'Metadata Other',description:'另一个插件',search:async()=>({data:[]})}",
      );
      await bridge.importPlugin('metadata-lx.js', '''
/**
 * @name Metadata LX
 * @version 3.4
 * @author LX Author
 * @description LX 插件说明
 */
lx.on(lx.EVENT_NAMES.request, async()=>({url:'https://example.test/audio'}));
lx.send(lx.EVENT_NAMES.inited,{sources:{tx:{actions:['musicUrl'],qualitys:['320k']}}});
''');
      native = bridge.pluginCatalog.singleWhere(
        (plugin) => plugin.platform == 'Metadata Native',
      );
      lx = bridge.pluginCatalog.singleWhere(
        (plugin) => plugin.platform == 'Metadata LX',
      );
      other = bridge.pluginCatalog.singleWhere(
        (plugin) => plugin.platform == 'Metadata Other',
      );
      await bridge.setPluginEnabled(native.id, false);
      await bridge.setPluginEnabled(lx.id, false);
    });

    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MiuixSystemTheme(child: MaterialApp(home: PluginsPage())),
    );
    await tester.pumpAndSettle();
    expect(find.text('Metadata Native'), findsOneWidget);
    expect(find.text('普通插件说明'), findsOneWidget);
    expect(find.text('v1.2 · Baka · 已停用'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(
      tester
          .widget<Switch>(find.byKey(ValueKey('plugin-switch-${other.id}')))
          .onChanged,
      isNotNull,
      reason: 'plugin switches remain independently interactive',
    );

    await tester.tap(find.text('LX 音源 1'));
    await tester.pumpAndSettle();
    expect(find.text('Metadata LX'), findsOneWidget);
    expect(find.text('LX 插件说明'), findsOneWidget);
    expect(find.text('v3.4 · LX Author · 已停用'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
