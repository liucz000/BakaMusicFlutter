import 'dart:io';

import 'package:baka_music/features/plugins/plugins_page.dart';
import 'package:baka_music/rust/bridge.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _lx = r'''
const api=globalThis['l'+'x'];
const events=api['EVENT_'+'NAMES'];
api.on(events.request, ()=>'https://example.test/audio');
api.send(events.inited,{sources:{tx:{type:'music',actions:['musicUrl'],qualitys:['128k']}}});
''';
const _v2 = '''// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.panel',sourceId:'test.v1',name:'Panel V2',author:'Tests',version:'1.0.0',capabilities:['search']},handlers:{search:()=>({items:[],nextCursor:null})}};
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RustBridge bridge;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    bridge = await RustBridge.ensure({});
  });
  tearDown(() async {
    await bridge.removePlugins(
      bridge.installedPlugins.map((p) => p['id']!).toList(),
    );
  });

  Future<void> openPanel(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MiuixSystemTheme(child: MaterialApp(home: PluginsPage())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.add_rounded).first);
    await tester.pumpAndSettle();
  }

  Future<void> selectKind(WidgetTester tester, String label) async {
    await tester.ensureVisible(
      find.byKey(const ValueKey('plugin-import-kind')),
    );
    await tester.tap(find.byKey(const ValueKey('plugin-import-kind')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  Future<void> submit(WidgetTester tester) async {
    final submit = find.byKey(const ValueKey('plugin-import-submit'));
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    // Native file/FFI work must actually finish before assertions and cleanup.
    for (var i = 0; i < 200; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      if (submit.evaluate().isEmpty ||
          tester.widget<FilledButton>(submit).onPressed != null) {
        break;
      }
    }
    await tester.pumpAndSettle();
  }

  testWidgets(
    'link import is default and file entry stays outside the two tabs',
    (tester) async {
      await openPanel(tester);
      final tabs = tester.widget<SegmentedButton<bool>>(
        find.byKey(const ValueKey('plugin-import-tabs')),
      );
      expect(tabs.selected, {false});
      expect(tabs.segments.map((item) => (item.label! as Text).data), [
        '链接导入',
        '手机导入',
      ]);
      expect(find.byKey(const ValueKey('plugin-import-input')), findsOneWidget);
      expect(find.byKey(const ValueKey('plugin-import-code')), findsNothing);
      expect(
        find.byKey(const ValueKey('plugin-import-local-file')),
        Platform.isAndroid ? findsOneWidget : findsNothing,
      );
      Navigator.of(
        tester.element(find.byKey(const ValueKey('plugin-import-submit'))),
      ).pop();
      await tester.pumpAndSettle();
      expect(find.text('循声而来，遇见所爱'), findsOneWidget);
      await tester.tap(find.text('解析插件 0'));
      await tester.pumpAndSettle();
      expect(find.text('让每一份热爱，都有回响'), findsOneWidget);
      expect(find.text('循声而来，遇见所爱'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('link controls stay reachable in a landscape keyboard viewport', (
    tester,
  ) async {
    await openPanel(tester);
    tester.view.physicalSize = const Size(568, 320);
    tester.view.viewInsets = const FakeViewPadding(bottom: 140);
    await tester.pumpAndSettle();
    final input = find.byKey(const ValueKey('plugin-import-input'));
    await tester.ensureVisible(input);
    await tester.enterText(input, 'https://example.test/plugin.js');
    await tester.pumpAndSettle();
    final submit = find.byKey(const ValueKey('plugin-import-submit'));
    await tester.ensureVisible(submit);
    await tester.pumpAndSettle();
    expect(tester.getRect(submit).bottom, lessThanOrEqualTo(180));
    expect(
      tester.widget<TextField>(input).controller!.text,
      'https://example.test/plugin.js',
    );
    expect(tester.takeException(), isNull);
    FocusManager.instance.primaryFocus?.unfocus();
    tester.view.viewInsets = FakeViewPadding.zero;
    Navigator.of(tester.element(submit)).pop();
    await tester.pumpAndSettle();
  });

  testWidgets(
    'file path survives automatic detection failure for explicit LX retry',
    (tester) async {
      late Directory directory;
      late File file;
      await tester.runAsync(() async {
        directory = await Directory.systemTemp.createTemp('plugin-panel-lx-');
        file = await File('${directory.path}/opaque.js').writeAsString(_lx);
      });
      addTearDown(() => directory.delete(recursive: true));
      await openPanel(tester);
      expect(find.byKey(const ValueKey('plugin-import-mode')), findsNothing);
      expect(find.byKey(const ValueKey('plugin-import-code')), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('plugin-import-input')),
        file.path,
      );
      await submit(tester);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('plugin-import-input')),
            )
            .controller!
            .text,
        file.path,
      );
      expect(bridge.installedPlugins, isEmpty);
      expect(find.text('请选择插件类型后重新导入。'), findsOneWidget);
      await selectKind(tester, 'LX 音源');
      await submit(tester);
      expect(find.byKey(const ValueKey('plugin-import-submit')), findsNothing);
      expect(bridge.installedPlugins.single['kind'], 'resolver');
      expect(bridge.pluginCatalog.single.displayName, 'opaque.js');
      final sections = tester.widget<SegmentedButton<String>>(
        find.byType(SegmentedButton<String>),
      );
      expect(sections.selected, {'resolver'});
      expect(tester.takeException(), isNull);
    },
  );

  for (final kind in ['音乐插件', 'LX 音源']) {
    testWidgets(
      '$kind selection keeps marked V2 files in the provider section',
      (tester) async {
        late Directory directory;
        late File file;
        await tester.runAsync(() async {
          directory = await Directory.systemTemp.createTemp('plugin-panel-');
          file = await File('${directory.path}/provider.js').writeAsString(_v2);
        });
        addTearDown(() => directory.delete(recursive: true));
        await openPanel(tester);
        await selectKind(tester, kind);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('plugin-import-kind')),
            matching: find.text(kind),
          ),
          findsOneWidget,
        );
        expect(find.text('V2'), findsNothing);
        await tester.enterText(
          find.byKey(const ValueKey('plugin-import-input')),
          file.path,
        );
        await submit(tester);
        expect(bridge.pluginFor('test.panel')?.displayName, 'Panel V2');
        expect(
          find.byKey(const ValueKey('plugin-import-submit')),
          findsNothing,
        );
        expect(
          tester
              .widget<SegmentedButton<String>>(
                find.byType(SegmentedButton<String>),
              )
              .selected,
          {'provider'},
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('automatic URL import selects the resolver section', (
    tester,
  ) async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    late HttpServer server;
    await tester.runAsync(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        request.response.write('/** @name Remote LX */\n$_lx');
        await request.response.close();
      });
    });
    addTearDown(() async {
      await server.close(force: true);
      HttpOverrides.global = previousOverrides;
    });
    await openPanel(tester);
    await tester.enterText(
      find.byKey(const ValueKey('plugin-import-input')),
      'http://127.0.0.1:${server.port}/source',
    );
    await submit(tester);
    expect(find.byKey(const ValueKey('plugin-import-submit')), findsNothing);
    expect(bridge.installedPlugins.single['kind'], 'resolver');
    expect(bridge.pluginCatalog.single.displayName, 'Remote LX');
    expect(
      tester
          .widget<SegmentedButton<String>>(find.byType(SegmentedButton<String>))
          .selected,
      {'resolver'},
    );
    expect(tester.takeException(), isNull);
  });
}
