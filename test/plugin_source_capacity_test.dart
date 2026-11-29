import 'dart:convert';
import 'dart:io';

import 'package:baka_music/features/plugins/local_plugin_import.dart';
import 'package:baka_music/plugins/plugin_contract.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/v2_fixture.dart';

String _source(int bytes, String name, {String id = 'fixture.capacity'}) {
  final script = v2Fixture(
    id: id,
    name: name,
    capabilities: ['auth.status'],
    handlers: "auth: {status: () => ({name: '$name'})}",
  );
  return '$script/*${' ' * (bytes - utf8.encode(script).length - 4)}*/';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'local source admission, restore and guarded updates retain ten MiB',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'baka-source-capacity-',
      );
      final previousPaths = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _Paths(directory.path);
      SharedPreferences.setMockInitialValues({});
      const channel = MethodChannel('cc.baka.music/documents');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final bridge = await RustBridge.ensure({});
      addTearDown(() async {
        messenger.setMockMethodCallHandler(channel, null);
        await bridge.removePlugins(
          bridge.installedPlugins.map((row) => row['id']!),
        );
        PathProviderPlatform.instance = previousPaths;
        await directory.delete(recursive: true);
      });

      var document = _source(6 * 1024 * 1024, 'Six');
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => [
          {'name': 'capacity.js', 'payload': document},
        ],
      );
      await importLocalPlugins(importPlugin: bridge.importPluginContent);
      expect(bridge.pluginCatalog.single.displayName, 'Six');

      document = _source(pluginSourceByteLimit, 'Ten');
      expect(utf8.encode(document), hasLength(pluginSourceByteLimit));
      await importLocalPlugins(importPlugin: bridge.importPluginContent);
      expect(bridge.pluginCatalog.single.displayName, 'Ten');
      await bridge.restorePlugins();
      expect(bridge.startupPluginError, isNull);
      expect(bridge.pluginCatalog.single.displayName, 'Ten');
      expect(await bridge.callEntry('fixture.capacity', 'auth.status', [{}]), {
        'name': 'Ten',
      });

      final preferences = await SharedPreferences.getInstance();
      final saved = preferences.getString('plugins.registry.v2');
      await expectLater(
        bridge.importPlugin('oversize.js', '$document '),
        throwsFormatException,
      );
      // Byte admission must not count UTF-16 characters instead of UTF-8 bytes.
      final multibyte = '${document.substring(0, document.length - 1)}é';
      expect(multibyte.length, document.length);
      await expectLater(
        bridge.importPlugin('multibyte.js', multibyte),
        throwsFormatException,
      );
      await expectLater(
        bridge.importPlugin(
          'wrong-id.js',
          _source(pluginSourceByteLimit, 'Wrong', id: 'fixture.other'),
          expectedId: 'fixture.capacity',
        ),
        throwsFormatException,
      );
      expect(preferences.getString('plugins.registry.v2'), saved);
      expect(bridge.pluginCatalog.single.id, 'fixture.capacity');
      expect(await bridge.callEntry('fixture.capacity', 'auth.status', [{}]), {
        'name': 'Ten',
      });
    },
  );
}

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}
