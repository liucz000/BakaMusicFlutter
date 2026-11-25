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
      lx = bridge.installedPluginInfo(
        bridge.installedPlugins.singleWhere(
          (plugin) => plugin['kind'] == 'lx',
        )['platform']!,
      )!;
      other = bridge.pluginCatalog.singleWhere(
        (plugin) => plugin.platform == 'Metadata Other',
      );
      await bridge.setPluginEnabled(native.id, false);
    });
    addTearDown(() async {
      for (final plugin in [native, lx, other]) {
        await bridge.removePlugin(plugin.id);
      }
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
    expect(find.text('1.2 · Baka · 已停用'), findsOneWidget);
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
    expect(find.text('3.4 · LX Author · 已停用'), findsOneWidget);
    final titleBefore = tester.getTopLeft(find.text('3.4 · LX Author · 已停用'));
    await tester.tap(find.byKey(ValueKey('plugin-switch-${lx.id}')));
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 30));
      final toggle = tester.widget<Switch>(
        find.byKey(ValueKey('plugin-switch-${lx.id}')),
      );
      // The label updates optimistically before native activation/persistence.
      // Do not start teardown while the actual mutation still owns the bridge.
      if (toggle.onChanged != null && !bridge.pluginMutationInProgress) break;
    }
    expect(bridge.pluginMutationInProgress, isFalse);
    expect(bridge.selectedLxId, lx.id);
    expect(
      tester
          .widget<Switch>(find.byKey(ValueKey('plugin-switch-${lx.id}')))
          .onChanged,
      isNotNull,
    );
    expect(tester.getTopLeft(find.text('3.4 · LX Author · 已启用')), titleBefore);
    expect(tester.takeException(), isNull);
  });

  for (final width in [320.0, 900.0]) {
    testWidgets(
      'LX switches are exclusive without a separate use action at $width',
      (tester) async {
        final bridge = RustBridge.instance;
        final ids = <String>[];
        await tester.runAsync(() async {
          for (final name in ['First LX', 'Second LX']) {
            await bridge.importPlugin('$name.js', '''
/**
 * @name $name
 */
lx.on(lx.EVENT_NAMES.request, async()=> 'https://example.test/audio');
lx.send(lx.EVENT_NAMES.inited,{sources:{tx:{actions:['musicUrl'],qualitys:['128k']}}});
''');
            ids.add(bridge.installedPlugins.last['platform']!);
          }
        });
        addTearDown(() async {
          for (final id in ids) {
            await bridge.removePlugin(id);
          }
        });
        tester.view.physicalSize = Size(width, 1100);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          const MiuixSystemTheme(child: MaterialApp(home: PluginsPage())),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('LX 音源 2'));
        await tester.pumpAndSettle();
        Switch switchFor(String id) =>
            tester.widget<Switch>(find.byKey(ValueKey('plugin-switch-$id')));
        void expectNoUseAction() {
          expect(find.text('使用'), findsNothing);
          expect(find.text('使用中'), findsNothing);
          expect(find.text('重置'), findsNothing);
          expect(tester.takeException(), isNull);
        }

        Future<void> settleToggle(String id, String? selected) async {
          await tester.tap(find.byKey(ValueKey('plugin-switch-$id')));
          await tester.pump();
          // The optimistic preview also stays exclusive while saving.
          expect(
            ids.where((id) => switchFor(id).value),
            selected == null ? isEmpty : [selected],
          );
          expect(ids.every((id) => switchFor(id).onChanged == null), isTrue);
          for (var i = 0; i < 100; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump(const Duration(milliseconds: 30));
            if (switchFor(id).onChanged != null) break;
          }
          await tester.pumpAndSettle();
          expect(bridge.selectedLxId, selected);
          expect(
            ids.where((id) => switchFor(id).value),
            selected == null ? isEmpty : [selected],
          );
          expectNoUseAction();
        }

        expect(ids.every((id) => !switchFor(id).value), isTrue);
        expect(find.text('使用普通插件'), findsOneWidget);
        expectNoUseAction();
        await settleToggle(ids.first, ids.first);
        expect(find.text('First LX'), findsNWidgets(2));
        await settleToggle(ids.last, ids.last);
        expect(find.text('Second LX'), findsNWidgets(2));
        expect(find.text('First LX'), findsOneWidget);
        await settleToggle(ids.last, null);
        expect(find.text('使用普通插件'), findsOneWidget);
      },
    );
  }

  testWidgets('ambiguous automatic import offers explicit plugin types', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MiuixSystemTheme(child: MaterialApp(home: PluginsPage())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('添加插件'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('粘贴代码'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(2));
    await tester.enterText(fields.first, 'unknown.js');
    await tester.enterText(fields.last, 'const value = 1;');
    await tester.tap(find.text('导入插件'));
    // Native LX initialization has the desktop 10-second deadline. Pumping
    // fake widget time does not advance the Rust timer running in an isolate.
    final deadline = Stopwatch()..start();
    while (deadline.elapsed < const Duration(seconds: 12)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (find.text('请选择插件类型后重新导入。').evaluate().isNotEmpty) {
        break;
      }
    }
    expect(find.text('请选择插件类型后重新导入。'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, '普通插件'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'LX 音源'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'LX 音源'));
    await tester.pump();
    expect(find.text('请选择插件类型后重新导入。'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'short plugin import retains code through IME rotation and submits once',
    (tester) async {
      tester.view.physicalSize = const Size(568, 320);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const platform = 'Landscape imported with a long name for rotations';
      const code =
          "module.exports={platform:'$platform',description:'Fixture details',search:async()=>({data:[]})};";
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(1.6),
                padding: EdgeInsets.fromLTRB(
                  44,
                  0,
                  0,
                  MediaQuery.viewInsetsOf(context).bottom > 0 ? 0 : 21,
                ),
                viewPadding: const EdgeInsets.fromLTRB(44, 0, 0, 21),
              ),
              child: child!,
            ),
            home: const PluginsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final state = tester.state(find.byType(PluginsPage));
      await tester.tap(find.byTooltip('添加插件'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('粘贴代码'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('粘贴代码'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).first,
        'landscape-import.js',
      );
      await tester.enterText(find.byType(TextField).last, code);
      final input = tester
          .widget<TextField>(find.byType(TextField).first)
          .controller;
      final script = tester
          .widget<TextField>(find.byType(TextField).last)
          .controller;
      tester.view.viewInsets = const FakeViewPadding(bottom: 160);
      for (final size in [const Size(390, 844), const Size(844, 390)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(PluginsPage)), same(state));
        expect(input!.text, 'landscape-import.js');
        expect(script!.text, code);
        expect(tester.takeException(), isNull);
      }
      await tester.ensureVisible(find.text('导入插件'));
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(find.text('导入插件')).dy,
        lessThanOrEqualTo(230),
      );
      await tester.tap(find.text('导入插件'));
      final deadline = Stopwatch()..start();
      while (deadline.elapsed < const Duration(seconds: 3)) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
        if (RustBridge.instance.pluginCatalog.any(
          (plugin) => plugin.platform == platform,
        )) {
          break;
        }
      }
      await tester.pumpAndSettle();
      final bridge = RustBridge.instance;
      final plugin = bridge.pluginCatalog.singleWhere(
        (p) => p.platform == platform,
      );
      addTearDown(() => bridge.removePlugin(plugin.id));
      expect(find.byType(TextField), findsNothing);
      final scroll = find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text(platform),
        140,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text(platform)).dx,
        greaterThanOrEqualTo(44),
      );
      final card = find
          .ancestor(of: find.text(platform), matching: find.byType(Container))
          .first;
      final menu = find.descendant(of: card, matching: find.byTooltip('插件选项'));
      await tester.ensureVisible(menu);
      await tester.pumpAndSettle();
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('插件信息'));
      await tester.pumpAndSettle();
      expect(find.text('关闭').hitTestable(), findsOneWidget);
      expect(tester.getBottomLeft(find.text('关闭')).dy, lessThanOrEqualTo(230));
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
