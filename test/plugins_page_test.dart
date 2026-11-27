// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/features/plugins/plugins_page.dart';

String _package(String id, String name, String kind) {
  final source = kind == 'provider' ? "sourceId:'qq.v1'" : "sources:['qq.v1']";
  final caps = kind == 'provider'
      ? "['search','media.prepare','media.resolve']"
      : "['media.resolve']";
  final handlers = kind == 'provider'
      ? "{search:()=>({items:[],nextCursor:null}),media:{prepare:r=>r,resolve:()=>({url:'https://example.test/owner'})}}"
      : "{media:{resolve:()=>({url:'https://example.test/resolver'})}}";
  return "// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'$kind',id:'$id',name:'$name',author:'Baka',version:'1.2.0',description:'Fixture details',$source,capabilities:$caps},handlers:$handlers};";
}

Future<void> _waitMutation(WidgetTester tester) async {
  for (var i = 0; i < 150; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 30));
    if (!RustBridge.instance.pluginMutationInProgress) break;
  }
  expect(RustBridge.instance.pluginMutationInProgress, isFalse);
  await tester.pumpAndSettle();
}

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
      expect(find.text('还没有音乐插件'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('添加插件'));
      await tester.pumpAndSettle();
      expect(find.text('链接 / 订阅'), findsOneWidget);
      expect(find.text('导入插件'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
    'disabled providers and resolvers preserve metadata while switches remain independent',
    (tester) async {
      final bridge = RustBridge.instance;
      await tester.runAsync(() async {
        await bridge.importPlugin(
          'provider.js',
          _package('test.metadata', 'Metadata Provider', 'provider'),
        );
        await bridge.importPlugin(
          'other.js',
          _package('test.other', 'Metadata Other', 'provider'),
        );
        await bridge.importPlugin(
          'resolver.js',
          _package('test.resolver', 'Metadata Resolver', 'resolver'),
        );
        await bridge.setPluginEnabled('test.metadata', false);
        await bridge.setPluginEnabled('test.resolver', false);
      });
      addTearDown(
        () => bridge.removePlugins([
          'test.metadata',
          'test.other',
          'test.resolver',
        ]),
      );
      tester.view.physicalSize = const Size(430, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const MiuixSystemTheme(child: MaterialApp(home: PluginsPage())),
      );
      await tester.pumpAndSettle();
      expect(find.text('Metadata Provider'), findsOneWidget);
      expect(find.text('1.2.0 · Baka · 已停用'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(
        tester
            .widget<Switch>(
              find.byKey(const ValueKey('plugin-switch-test.other')),
            )
            .onChanged,
        isNotNull,
      );
      await tester.tap(find.text('解析器 1'));
      await tester.pumpAndSettle();
      expect(find.text('Metadata Resolver'), findsOneWidget);
      expect(find.text('Fixture details'), findsOneWidget);
      final before = tester.getTopLeft(find.text('1.2.0 · Baka · 已停用'));
      await tester.tap(
        find.byKey(const ValueKey('plugin-switch-test.resolver')),
      );
      await _waitMutation(tester);
      expect(bridge.pluginFor('test.resolver')?.id, 'test.resolver');
      expect(bridge.resolverBindings, isEmpty);
      expect(tester.getTopLeft(find.text('1.2.0 · Baka · 已启用')), before);
      expect(tester.takeException(), isNull);
    },
  );
  for (final width in [320.0, 900.0]) {
    testWidgets(
      'resolver switches remain independent and binding belongs to provider at $width',
      (tester) async {
        final bridge = RustBridge.instance;
        await tester.runAsync(() async {
          await bridge.importPlugin(
            'provider.js',
            _package('cc.baka.qq', 'Owner', 'provider'),
          );
          await bridge.importPlugin(
            'internal.js',
            _package('lyra.mesh.qq', 'Internal', 'provider'),
          );
          await bridge.importPlugin(
            'first.js',
            _package('test.first', 'First resolver', 'resolver'),
          );
          await bridge.importPlugin(
            'second.js',
            _package('test.second', 'Second resolver', 'resolver'),
          );
          await bridge.bindResolver('cc.baka.qq', 'test.first');
        });
        addTearDown(
          () => bridge.removePlugins([
            'cc.baka.qq',
            'lyra.mesh.qq',
            'test.first',
            'test.second',
          ]),
        );
        tester.view.physicalSize = Size(width, 1100);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          const MiuixSystemTheme(child: MaterialApp(home: PluginsPage())),
        );
        await tester.pumpAndSettle();
        expect(find.byTooltip('选择解析器'), findsOneWidget);
        expect(bridge.resolverFor('cc.baka.qq')?.id, 'test.first');
        await tester.tap(find.text('解析器 2'));
        await tester.pumpAndSettle();
        Switch control(String id) =>
            tester.widget<Switch>(find.byKey(ValueKey('plugin-switch-$id')));
        expect(control('test.first').value, isTrue);
        expect(control('test.second').value, isTrue);
        await tester.tap(
          find.byKey(const ValueKey('plugin-switch-test.second')),
        );
        await _waitMutation(tester);
        expect(control('test.first').value, isTrue);
        expect(control('test.second').value, isFalse);
        expect(bridge.resolverFor('cc.baka.qq')?.id, 'test.first');
        await tester.tap(
          find.byKey(const ValueKey('plugin-switch-test.first')),
        );
        await _waitMutation(tester);
        expect(bridge.resolverBindings, isEmpty);
        expect(control('test.first').onChanged, isNotNull);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'legacy pasted imports fail without offering old execution modes',
    (tester) async {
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
      await tester.enterText(fields.first, 'old.js');
      await tester.enterText(fields.last, "module.exports={platform:'Old'}");
      await tester.tap(find.text('导入插件'));
      for (var i = 0; i < 100; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 30));
        if (find
            .textContaining('exact V2 source marker required')
            .evaluate()
            .isNotEmpty) {
          break;
        }
      }
      expect(
        find.textContaining('exact V2 source marker required'),
        findsWidgets,
      );
      expect(find.widgetWithText(OutlinedButton, '普通插件'), findsNothing);
      expect(find.widgetWithText(OutlinedButton, 'LX 音源'), findsNothing);
      expect(RustBridge.instance.pluginCatalog, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'short plugin import retains code through IME rotation and submits once',
    (tester) async {
      tester.view.physicalSize = const Size(568, 320);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const platform = 'Landscape imported with a long name for rotations';
      final code = _package('test.rotation', platform, 'provider');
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
          (plugin) => plugin.displayName == platform,
        )) {
          break;
        }
      }
      await tester.pumpAndSettle();
      final bridge = RustBridge.instance;
      final plugin = bridge.pluginCatalog.singleWhere(
        (p) => p.displayName == platform,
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
      final menu = find.byTooltip('插件选项');
      await tester.scrollUntilVisible(menu, 100, scrollable: scroll);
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
