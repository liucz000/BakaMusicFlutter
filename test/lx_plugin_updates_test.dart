import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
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
    const channel = MethodChannel('plugins.flutter.io/shared_preferences');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final savedPreferences = <String, Object>{};
    var failSave = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = (call.arguments as Map?)?.cast<String, Object?>();
      switch (call.method) {
        case 'getAll':
          return Map<String, Object>.of(savedPreferences);
        case 'setString':
          if (failSave && args!['key'] == 'flutter.plugins.sources.v1') {
            failSave = false;
            return false;
          }
          savedPreferences[args!['key'] as String] = args['value']!;
          return true;
        case 'remove':
          savedPreferences.remove(args!['key']);
          return true;
        default:
          throw StateError('Unexpected preferences call: ${call.method}');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    SharedPreferences.resetStatic();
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
    bridge.startLxUpdates(admission: () async => false);
    await bridge.processLxUpdates();
    expect(requests, 0);
    bridge.stopLxUpdates();
    bridge.startLxUpdates();
    addTearDown(bridge.stopLxUpdates);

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

    final beforeManual = prefs.getString('plugins.sources.v1');
    await expectLater(
      bridge.importPlugin(
        'fixture.js',
        script('Other', '3', url),
        srcUrl: url,
        kind: 'lx',
      ),
      throwsA(isA<RustBridgeException>()),
    );
    expect(prefs.getString('plugins.sources.v1'), beforeManual);
    expect(bridge.installedPluginInfo(id)!.platform, 'Fixture');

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
    // A log-only event uses the persisted original URL; a failed durable write
    // restores both the live registry and the SharedPreferences cache.
    final logOnly = script(
      'Fixture',
      '2',
      url,
    ).replaceAll('updateUrl:${jsonEncode(url)}', 'notes:"no explicit URL"');
    await bridge.importPlugin('fixture.js', logOnly, srcUrl: url, kind: 'lx');
    final beforeFailure = prefs.getString('plugins.sources.v1');
    failSave = true;
    await bridge.processLxUpdates();
    expect(failSave, isFalse);
    expect(bridge.lxUpdateError.value, isNotNull);
    expect(prefs.getString('plugins.sources.v1'), beforeFailure);
    expect(savedPreferences['flutter.plugins.sources.v1'], beforeFailure);
    expect(bridge.installedPluginInfo(id)!.version, '2');
    expect(bridge.selectedLxId, id);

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
    final beforeStop = prefs.getString('plugins.sources.v1');
    final errorBeforeStop = bridge.lxUpdateError.value;
    bridge.stopLxUpdates();
    bridge.startLxUpdates(); // Restart must not revive the old generation.
    release.complete();
    await pending;
    bridge.stopLxUpdates();
    expect(prefs.getString('plugins.sources.v1'), beforeStop);
    expect(bridge.installedPluginInfo(id)!.version, '2');
    expect(bridge.lxUpdateError.value, errorBeforeStop);
    final requestsBeforeStoppedPoll = requests;
    await bridge.processLxUpdates();
    expect(requests, requestsBeforeStoppedPoll);
    accepted = null;
    release = null;
    bridge.startLxUpdates();
    addTearDown(bridge.stopLxUpdates);
    await bridge.importPlugin(
      'fixture.js',
      script('Fixture', '2', url),
      srcUrl: url,
      kind: 'lx',
    );
    accepted = Completer<void>();
    release = Completer<void>();
    final removedPending = bridge.processLxUpdates();
    await accepted.future.timeout(const Duration(seconds: 5));
    await bridge.removePlugin(id);
    release.complete();
    await removedPending;
    expect(bridge.installedPlugins, isEmpty);
  });
}
