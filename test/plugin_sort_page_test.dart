// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:baka_music/features/plugins/plugins_page.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/widgets/baka_menu.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RustBridge bridge;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    bridge = await RustBridge.ensure({});
    for (final name in ['First', 'Second']) {
      await bridge.importPlugin(
        '$name.js',
        "// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',id:'test.${name.toLowerCase()}',name:'$name',author:'Tests',sourceId:'fixture.v1',version:'1.0.0',capabilities:['search']},handlers:{search:()=>({items:[],nextCursor:null})}}",
      );
    }
  });
  testWidgets('drag handle commits plugin order globally', (tester) async {
    tester.view.physicalSize = const Size(400, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MiuixSystemTheme(child: MaterialApp(home: PluginsPage())),
    );
    await tester.pumpAndSettle();
    final handles = find.byType(ReorderableDragStartListener);
    final listElement = tester.element(find.byType(SliverReorderableList));
    final revision = bridge.catalogRevision.value;
    for (final menu in tester.widgetList<BakaMenu<String>>(
      find.byType(BakaMenu<String>),
    )) {
      expect(menu.items.map((item) => item.value), isNot(contains('up')));
      expect(menu.items.map((item) => item.value), isNot(contains('down')));
    }
    expect(handles, findsNWidgets(2));
    final from = tester.getCenter(handles.first);
    final to = tester.getCenter(handles.last) + const Offset(0, 70);
    final gesture = await tester.startGesture(from);
    await gesture.moveBy(const Offset(0, 10));
    await tester.pump(const Duration(milliseconds: 100));
    for (var step = 1; step <= 10; step++) {
      await gesture.moveTo(Offset.lerp(from, to, step / 10)!);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(
        tester.element(find.byType(SliverReorderableList)),
        same(listElement),
      );
    }
    await gesture.up();
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      bridge.platforms,
      ['test.second', 'test.first'],
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data)
          .join('|'),
    );
    expect(tester.takeException(), isNull);
    expect(bridge.catalogRevision.value, revision + 1);
  });
}
