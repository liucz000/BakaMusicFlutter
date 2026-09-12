import 'package:baka_music/rust/bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'batch deletion rolls back all plugins when persistence fails',
    () async {
      const channel = MethodChannel('plugins.flutter.io/shared_preferences');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final saved = <String, Object>{};
      var failSave = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = (call.arguments as Map?)?.cast<String, Object?>();
        switch (call.method) {
          case 'getAll':
            return Map<String, Object>.of(saved);
          case 'setString':
            if (failSave) {
              failSave = false;
              return false;
            }
            saved[args!['key'] as String] = args['value']!;
            return true;
          default:
            throw StateError('Unexpected call: ${call.method}');
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      SharedPreferences.resetStatic();
      final bridge = await RustBridge.ensure({});
      for (final name in ['One', 'Two', 'Keep']) {
        await bridge.importPlugin(
          '$name.js',
          "module.exports={platform:'$name',search:async()=>({data:[]})}",
        );
      }
      final before = bridge.installedPlugins;
      final prefs = await SharedPreferences.getInstance();
      final registry = prefs.getString('plugins.sources.v1');
      final ids = before.take(2).map((p) => p['platform']!).toList();
      failSave = true;
      await expectLater(bridge.removePlugins(ids), throwsStateError);
      expect(bridge.installedPlugins, before);
      expect(prefs.getString('plugins.sources.v1'), registry);
      for (final id in ids) {
        expect(bridge.installedPluginInfo(id), isNotNull);
      }
      final revision = bridge.catalogRevision.value;
      await bridge.removePlugins([]);
      expect(bridge.catalogRevision.value, revision);
      await bridge.removePlugins(ids);
      expect(bridge.installedPlugins.single['name'], 'Keep.js');
      expect(bridge.catalogRevision.value, revision + 1);
      for (final id in ids) {
        expect(bridge.installedPluginInfo(id), isNull);
      }
    },
  );
}
