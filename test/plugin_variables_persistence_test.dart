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
module.exports={platform:'$name',userVariables:[{key:'apikey',name:'Key'}],
probe:()=>({key:env.getUserVariables().apikey || '',direct:env.userVariables.apikey || ''})};
''', kind: 'native');
    }
    final id = bridge.pluginCatalog
        .singleWhere((p) => p.platform == 'Configured')
        .id;
    const values = {'apikey': 'fixture-configured-key'};
    Future<void> expectRuntime() async {
      expect(await bridge.callEntry('Configured', 'probe', []), {
        'key': values['apikey'],
        'direct': values['apikey'],
      });
      expect(await bridge.callEntry('Other', 'probe', []), {
        'key': '',
        'direct': '',
      });
    }

    await bridge.setPluginVariables(id, values);
    await expectRuntime();
    final prefs = await SharedPreferences.getInstance();
    final registry = prefs.getString('plugins.sources.v1')!;
    final saved = (jsonDecode(registry) as List).cast<Map>().singleWhere(
      (p) => p['platform'] == id,
    );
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
    expect(prefs.getString('plugins.sources.v1'), registry);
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
