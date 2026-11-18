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
            'platform': name,
            'name': '$name.js',
            'kind': 'native',
            'source':
                '''
const storage=require('baka/storage');
module.exports={platform:'$name',read:async key=>storage.getItem(key),write:async(key,value)=>storage.setItem(key,value)};
''',
          },
      ];
      SharedPreferences.setMockInitialValues({
        'plugins.sources.v1': jsonEncode(plugins),
      });
      final bridge = await RustBridge.ensure({});
      await bridge.callEntry('StorageA', 'write', [
        'user-a',
        'registered-device',
      ]);
      expect(await bridge.callEntry('StorageB', 'read', ['user-a']), isNull);
      await bridge.restorePlugins();
      expect(
        await bridge.callEntry('StorageA', 'read', ['user-a']),
        'registered-device',
      );
      expect(await bridge.callEntry('StorageA', 'read', ['user-b']), isNull);
    },
  );
}
