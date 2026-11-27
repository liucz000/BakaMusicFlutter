import 'dart:convert';
import 'dart:io';

import 'package:baka_music/plugins/plugin_import_content.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('content detection ignores names and distinguishes unrelated JSON', () {
    expect(isPluginImportContent('// @baka-provider 2\nopaqueCode()'), isTrue);
    expect(isPluginImportContent('\uFEFF{"plugins":[]}'), isTrue);
    expect(isPluginImportContent('{"backup":true}'), isFalse);
    expect(pluginSubscriptionEntries('{not valid JSON'), isNull);
  });

  test('imports extensionless URLs, misleading suffixes and local subscriptions', () async {
    SharedPreferences.setMockInitialValues({});
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    final bridge = await RustBridge.ensure({});
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final base = 'http://127.0.0.1:${server.port}';
    String script(String key) =>
        '// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:"provider",id:"test.$key",sourceId:"test.v1",name:"$key",author:"Tests",version:"1.0.0",capabilities:["search"]},handlers:{search:()=>({items:[],nextCursor:null})}};';
    server.listen((request) async {
      request.response.headers.contentType = ContentType.binary;
      request.response.add(
        utf8.encode(switch (request.uri.path) {
          '/subscription.js' =>
            '\uFEFF${jsonEncode({
              'plugins': [
                {'url': './?key=unchanged.json'},
              ],
            })}',
          '/' => script('root'),
          '/script.json' => script('misleading'),
          _ => script('extensionless'),
        }),
      );
      await request.response.close();
    });
    addTearDown(() async {
      await bridge.removePlugins(bridge.installedPlugins.map((p) => p['id']!));
      await server.close(force: true);
      HttpOverrides.global = previousOverrides;
    });
    final remote = await bridge.reloadPluginsFromUrls([
      '$base/extensionless?token=abc',
      '$base/script.json',
      '$base/subscription.js',
    ]);
    expect(remote.failures, isEmpty);
    expect(
      bridge.pluginCatalog.map((p) => p.id),
      containsAll(['test.extensionless', 'test.misleading', 'test.root']),
    );
    await bridge.importPluginContent('local-no-extension', script('local'));
    await bridge.importPluginContent(
      'subscription.txt',
      jsonEncode({
        'plugins': ['$base/extensionless?source=public'],
      }),
    );
    expect(bridge.pluginFor('test.local'), isNotNull);
    await expectLater(
      bridge.importPluginContent('local', '{"plugins":["relative"]}'),
      throwsFormatException,
    );
  });
}
