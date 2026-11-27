// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:baka_music/features/home/home_page.dart';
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
  testWidgets(
    'home provider survives recreation, reorder and temporary disable',
    (tester) async {
      Widget view() => const MiuixSystemTheme(
        child: MaterialApp(home: HomePage(padding: EdgeInsets.zero)),
      );
      Future<void> settle() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pumpAndSettle();
      }

      String? selected() => tester
          .widget<BakaMenu<String>>(find.byType(BakaMenu<String>))
          .selected;
      await tester.pumpWidget(view());
      await settle();
      expect(selected(), 'test.first');
      await tester.tap(find.byTooltip('切换推荐平台'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Second').last);
      await settle();
      expect(selected(), 'test.second');
      final id = bridge.pluginFor('test.second')!.id;
      expect(
        (await SharedPreferences.getInstance()).getString('home.platform.v1'),
        id,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(bridge.restorePlugins);
      await tester.pumpWidget(view());
      await settle();
      expect(selected(), 'test.second');
      await tester.runAsync(
        () => bridge.reorderPlugins(
          bridge.installedPlugins.reversed.map((p) => p['id']!).toList(),
        ),
      );
      await settle();
      expect(selected(), 'test.second');
      await tester.runAsync(() => bridge.setPluginEnabled(id, false));
      await settle();
      expect(selected(), 'test.first');
      await tester.runAsync(() => bridge.setPluginEnabled(id, true));
      await settle();
      expect(selected(), 'test.second');
      expect(tester.takeException(), isNull);
    },
  );
}
