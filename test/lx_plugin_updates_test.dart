import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

String script(String name, String version, String url) =>
    '''
/**
 * @name $name
 * @version $version
 */
lx.on('request', () => 'https://example.test/audio');
lx.send('updateAlert', {log:'new version',updateUrl:${jsonEncode(url)}});
lx.send('updateAlert', {updateUrl:'https://ignored.invalid'});
lx.send('inited',{sources:{tx:{actions:['musicUrl'],qualitys:['128k']}}});
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('LX auto update validates, preserves identity and ignores removed generations', () async {
    SharedPreferences.setMockInitialValues({});
    final bridge = await RustBridge.ensure({});
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final url = 'http://127.0.0.1:${server.port}/update.js';
    var body = script('Fixture', '2', url);
    var requests = 0;
    var status = 200;
    Completer<void>? accepted;
    Completer<void>? release;
    server.listen((request) async {
      requests++;
      accepted?.complete();
      if (release != null) await release.future;
      request.response.statusCode = status;
      request.response.write(body);
      await request.response.close();
    });
    await bridge.importPlugin(
      'fixture.js',
      script('Fixture', '1', url),
      srcUrl: url,
      kind: 'lx',
    );
    final id = bridge.installedPlugins.single['platform']!;
    await bridge.setPluginEnabled(id, true);
    await bridge.callEntry(id, '__hostLogs', []); // Wake the lazy host.
    await Future.wait([bridge.processLxUpdates(), bridge.processLxUpdates()]);
    expect(requests, 1);
    expect(bridge.installedPlugins.single['platform'], id);
    expect(bridge.installedPlugins.single['enabled'], 'true');
    expect(bridge.installedPluginInfo(id)!.version, '2');
    expect(bridge.lxUpdateError.value, isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(
      jsonDecode(prefs.getString('plugins.sources.v1')!),
      bridge.installedPlugins,
    );

    await bridge.callEntry(id, '__hostLogs', []);
    final revision = bridge.catalogRevision.value;
    await bridge.processLxUpdates(); // Identical source: no reload loop.
    expect(bridge.catalogRevision.value, revision);

    for (final failure in ['name', 'http', 'size']) {
      await bridge.importPlugin(
        'fixture.js',
        script('Fixture', '2', url),
        srcUrl: url,
        kind: 'lx',
      );
      final before = prefs.getString('plugins.sources.v1');
      body = failure == 'size'
          ? 'x' * (5 * 1024 * 1024 + 1)
          : script('Other', '3', url);
      status = failure == 'http' ? 503 : 200;
      await bridge.processLxUpdates();
      expect(bridge.lxUpdateError.value, isNotNull, reason: failure);
      expect(prefs.getString('plugins.sources.v1'), before);
      expect(bridge.installedPluginInfo(id)!.version, '2');
    }

    status = 200;
    body = script('Fixture', '3', url);
    await bridge.importPlugin(
      'fixture.js',
      script('Fixture', '2', url),
      srcUrl: url,
      kind: 'lx',
    );
    accepted = Completer<void>();
    release = Completer<void>();
    final pending = bridge.processLxUpdates();
    await accepted.future.timeout(const Duration(seconds: 5));
    await bridge.removePlugin(id);
    release.complete();
    await pending;
    expect(bridge.installedPlugins, isEmpty);
  });
}
