import 'dart:convert';
import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'baka storage survives registry restoration and isolates plugin IDs',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'baka-plugin-storage-',
      );
      final previous = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _Paths(directory.path);
      addTearDown(() async {
        PathProviderPlatform.instance = previous;
        await directory.delete(recursive: true);
      });
      final plugins = [
        for (final name in ['StorageA', 'StorageB'])
          {
            'id': 'test.${name.toLowerCase()}',
            'name': '$name.js',
            'enabled': true,
            'variables': {},
            'source':
                '''
// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.${name.toLowerCase()}',name:'$name',author:'Tests',sourceId:'fixture.v1',version:'1.0.0',capabilities:['auth.status']},handlers:{auth:{status:async(r,sdk)=>r.value===undefined?sdk.storage.get(r.key):sdk.storage.set(r.key,r.value)}}};
''',
          },
      ];
      SharedPreferences.setMockInitialValues({
        'plugins.registry.v2': jsonEncode({
          'version': 2,
          'plugins': plugins,
          'bindings': [],
        }),
      });
      final bridge = await RustBridge.ensure({});
      await bridge.callEntry('test.storagea', 'auth.status', [
        {'key': 'user-a', 'value': 'registered-device'},
      ]);
      expect(
        await bridge.callEntry('test.storageb', 'auth.status', [
          {'key': 'user-a'},
        ]),
        isNull,
      );
      await bridge.restorePlugins();
      expect(
        await bridge.callEntry('test.storagea', 'auth.status', [
          {'key': 'user-a'},
        ]),
        'registered-device',
      );
      expect(
        await bridge.callEntry('test.storagea', 'auth.status', [
          {'key': 'user-b'},
        ]),
        isNull,
      );
    },
  );
}
