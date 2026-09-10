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
        "module.exports={platform:'$name',search:async()=>({data:[]})}",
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
      expect(selected(), 'First');
      await tester.tap(find.byTooltip('切换推荐平台'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Second').last);
      await settle();
      expect(selected(), 'Second');
      final id = bridge.pluginFor('Second')!.id;
      expect(
        (await SharedPreferences.getInstance()).getString('home.platform.v1'),
        id,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(bridge.restorePlugins);
      await tester.pumpWidget(view());
      await settle();
      expect(selected(), 'Second');
      await tester.runAsync(
        () => bridge.reorderPlugins(
          bridge.installedPlugins.reversed.map((p) => p['platform']!).toList(),
        ),
      );
      await settle();
      expect(selected(), 'Second');
      await tester.runAsync(() => bridge.setPluginEnabled(id, false));
      await settle();
      expect(selected(), 'First');
      await tester.runAsync(() => bridge.setPluginEnabled(id, true));
      await settle();
      expect(selected(), 'Second');
      expect(tester.takeException(), isNull);
    },
  );
}
