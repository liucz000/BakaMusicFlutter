import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/v2_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'plugin downloads overlap with a bound and install in input order',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({});
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final requests = <int, HttpRequest>{};
      final firstBatch = Completer<void>();
      final secondBatch = Completer<void>();
      var active = 0;
      var peak = 0;
      String source(int index) => v2Fixture(
        id: 'test.parallel$index',
        name: 'Parallel $index',
        capabilities: ['search'],
        handlers: 'search: () => ({items: [], nextCursor: null})',
        metadata: {'version': '2.0.0'},
      );
      server.listen((request) {
        final index = int.parse(request.uri.pathSegments.single);
        requests[index] = request;
        active++;
        if (active > peak) peak = active;
        if (requests.length == 3) firstBatch.complete();
        if (requests.length == 6) secondBatch.complete();
      });
      Future<void> release(int index) async {
        final response = requests[index]!.response;
        if (index == 1) {
          response.statusCode = HttpStatus.internalServerError;
        } else {
          response.write(source(index));
        }
        active--;
        await response.close();
      }

      Future<PluginReloadResult>? update;
      addTearDown(() async {
        await server.close(force: true);
        if (update != null) await update;
        await bridge.removePlugins(
          bridge.installedPlugins.map((p) => p['id']!),
        );
        HttpOverrides.global = previousOverrides;
      });
      final base = 'http://127.0.0.1:${server.port}';
      await bridge.importPlugin(
        'disabled.js',
        source(0).replaceAll('2.0.0', '1.0.0'),
        srcUrl: '$base/0',
      );
      await bridge.setPluginEnabled('test.parallel0', false);
      await bridge.setPluginVariables('test.parallel0', {'keep': 'value'});
      update = bridge.reloadPluginsFromUrls([
        for (var i = 0; i < 6; i++) '$base/$i',
        '$base/0', // Duplicate URLs still fetch only once.
      ]);
      await firstBatch.future.timeout(const Duration(seconds: 10));
      expect(requests.keys, unorderedEquals([0, 1, 2]));
      expect(active, 3);
      expect(bridge.installedPlugins, hasLength(1));
      // Complete in reverse order; installation must still follow input order.
      await release(2);
      await release(1);
      expect(requests, hasLength(3));
      await release(0);
      await secondBatch.future.timeout(const Duration(seconds: 10));
      expect(bridge.installedPlugins.map((p) => p['id']), [
        'test.parallel0',
        'test.parallel2',
      ]);
      await release(5);
      await release(4);
      await release(3);
      final result = await update.timeout(const Duration(seconds: 10));
      expect(peak, 3);
      expect(result.failures, hasLength(1));
      expect(result.failures.single, contains('$base/1'));
      expect(result.restoredUrls, {
        for (final i in [0, 2, 3, 4, 5]) '$base/$i',
      });
      expect(bridge.installedPlugins.map((p) => p['id']), [
        for (final i in [0, 2, 3, 4, 5]) 'test.parallel$i',
      ]);
      expect(bridge.installedPlugins.first['enabled'], 'false');
      expect(jsonDecode(bridge.installedPlugins.first['variables']!), {
        'keep': 'value',
      });
      expect(bridge.installedPluginInfo('test.parallel0')?.version, '2.0.0');
      final prefs = await SharedPreferences.getInstance();
      final registry =
          jsonDecode(prefs.getString('plugins.registry.v2')!) as Map;
      expect((registry['plugins'] as List).map((p) => p['id']), [
        for (final i in [0, 2, 3, 4, 5]) 'test.parallel$i',
      ]);
    },
  );
}
