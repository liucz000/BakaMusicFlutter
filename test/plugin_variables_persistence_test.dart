import 'dart:io';

import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'dart:convert';

import 'package:baka_music/rust/bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory storageDirectory;
  late PathProviderPlatform previousPaths;
  setUp(() async {
    storageDirectory = await Directory.systemTemp.createTemp(
      'baka-plugin-test-',
    );
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _PluginPaths(storageDirectory.path);
  });
  tearDown(() async {
    PathProviderPlatform.instance = previousPaths;
    await storageDirectory.delete(recursive: true);
  });

  test('plugin variables survive restore and failed writes retain old runtime values', () async {
    const channel = MethodChannel('plugins.flutter.io/shared_preferences');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final durable = <String, Object>{};
    var failSave = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = (call.arguments as Map?)?.cast<String, Object?>();
      switch (call.method) {
        case 'getAll':
          return Map<String, Object>.of(durable);
        case 'setString':
          if (failSave) {
            failSave = false;
            return false;
          }
          durable[args!['key'] as String] = args['value']!;
          return true;
        default:
          throw StateError('Unexpected call: ${call.method}');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    SharedPreferences.resetStatic();
    final bridge = await RustBridge.ensure({});
    for (final name in ['Configured', 'Other']) {
      await bridge.importPlugin('$name.js', '''
// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.${name.toLowerCase()}',name:'$name',author:'Tests',sourceId:'fixture.v1',version:'1.0.0',capabilities:['auth.status'],userVariables:[{key:'apikey',name:'Key'}]},handlers:{auth:{status:(r,sdk)=>({key:sdk.settings.apikey || '',direct:sdk.settings.apikey || ''})}}};
''');
    }
    final id = bridge.pluginCatalog
        .singleWhere((p) => p.displayName == 'Configured')
        .id;
    const values = {'apikey': 'fixture-configured-key'};
    Future<void> expectRuntime() async {
      expect(await bridge.callEntry('test.configured', 'auth.status', [{}]), {
        'key': values['apikey'],
        'direct': values['apikey'],
      });
      expect(await bridge.callEntry('test.other', 'auth.status', [{}]), {
        'key': '',
        'direct': '',
      });
    }

    await bridge.setPluginVariables(id, values);
    await expectRuntime();
    final prefs = await SharedPreferences.getInstance();
    final registry = prefs.getString('plugins.registry.v2')!;
    final saved = ((jsonDecode(registry) as Map)['plugins'] as List)
        .cast<Map>()
        .singleWhere((p) => p['id'] == id);
    expect(jsonDecode(saved['variables'] as String), values);
    await prefs.reload();
    await bridge.restorePlugins();
    await expectRuntime();

    failSave = true;
    await expectLater(
      bridge.setPluginVariables(id, {'apikey': 'fixture-rejected'}),
      throwsStateError,
    );
    expect(failSave, isFalse);
    expect(prefs.getString('plugins.registry.v2'), registry);
    await expectRuntime();
    await prefs.reload();
    await bridge.restorePlugins();
    await expectRuntime();
  });
}

class _PluginPaths extends PathProviderPlatform {
  _PluginPaths(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}
