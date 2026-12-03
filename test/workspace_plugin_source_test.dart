import 'support/v2_fixture.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/plugins/plugin_contract.dart';
import 'package:baka_music/services/workspace_plugin_binding.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('plugin URL tasks use native original permits for imports, subscriptions and cancelled bodies', () async {
    SharedPreferences.setMockInitialValues({});
    final bridge = await RustBridge.ensureCore();
    final policy = WorkspaceService.native(bridge);
    await policy.restore();
    final binding = WorkspacePluginBinding(policy: policy, bridge: bridge);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final paths = <String>[];
    final held = <HttpResponse>[];
    Completer<void>? stalled;
    Completer<void>? following;
    Completer<void>? prefetched;
    final script = v2Fixture(
      id: 'fixture.urlnative',
      name: 'URL Native',
      capabilities: ['search'],
      handlers: 'search: async () => ({items: [], nextCursor: null})',
    );
    server.listen((request) async {
      final path = request.uri.path;
      paths.add(path);
      try {
        switch (path) {
          case '/subscription.json':
            request.response.write(
              jsonEncode({
                'plugins': [
                  {'url': 'complete.js'},
                ],
              }),
            );
          case '/large-subscription.json':
            request.response.write(
              jsonEncode({
                'plugins': ['ten.js'],
              }),
            );
          case '/six.js':
          case '/ten.js':
            final size = path == '/six.js'
                ? 6 * 1024 * 1024
                : pluginSourceByteLimit;
            request.response.write(
              '$script/*${' ' * (size - utf8.encode(script).length - 4)}*/',
            );
          case '/children.json':
            request.response.write(
              jsonEncode({
                'plugins': [
                  {'url': 'child-stall.js'},
                  {'url': 'child-next.js'},
                ],
              }),
            );
          case '/stall.js':
          case '/child-stall.js':
            request.response.write('module.exports={');
            await request.response.flush();
            held.add(request.response);
            stalled!.complete();
            return;
          case '/following.js':
            following!.complete();
            request.response.write(script);
          case '/prefetched.js':
            prefetched!.complete();
            request.response.write(script);
          case '/redirect':
            request.response.statusCode = HttpStatus.found;
            request.response.headers.set(
              HttpHeaders.locationHeader,
              '/complete.js',
            );
          case '/bad-redirect':
            request.response.statusCode = HttpStatus.found;
            request.response.headers.set(
              HttpHeaders.locationHeader,
              'file:///plugin.js',
            );
          case '/large-header':
            final bytes = List<int>.filled(pluginSourceByteLimit + 1, 0x20);
            request.response.contentLength = bytes.length;
            request.response.add(bytes);
          case '/large-body':
            request.response.add(
              List<int>.filled(pluginSourceByteLimit + 1, 0x20),
            );
          case '/invalid-utf8':
            request.response.add([0xff]);
          case '/empty':
            request.response.write('   ');
          case '/missing':
            request.response.statusCode = HttpStatus.notFound;
          default:
            request.response.write(script);
        }
        await request.response.close();
      } catch (_) {
        // The native bounded/cancelled request can close before the body ends.
      }
    });
    final root = 'http://127.0.0.1:${server.port}';
    String url(String path) => root + path;
    addTearDown(() async {
      if (policy.operational) {
        if (policy.snapshot!.activeMode != WorkspaceMode.online &&
            bridge.installedPlugins.isNotEmpty) {
          await policy.switchMode(WorkspaceMode.online);
        }
        for (final entry in bridge.installedPlugins.toList()) {
          await bridge.removePlugin(entry['id']!);
        }
        await policy.restoreLocalOnly();
      }
      binding.dispose();
      policy.dispose();
      await server.close(force: true);
      for (final response in held) {
        try {
          await response.close();
        } catch (_) {}
      }
    });
    final denied = await bridge.reloadPluginsFromUrls([url('/complete.js')]);
    expect(denied.restoredUrls, isEmpty);
    expect(denied.failures, hasLength(1));
    expect(paths, isEmpty);
    await policy.unlock(confirmed: true);
    expect(
      (await bridge.reloadPluginsFromUrls([url('/complete.js')])).failures,
      hasLength(1),
    );
    expect(paths, isEmpty);
    await policy.switchMode(WorkspaceMode.online);
    await expectLater(
      bridge.callEntry('', '__pluginSourceFetch', [
        {'version': 1, 'url': url('/complete.js')},
      ]),
      throwsA(
        isA<RustBridgeException>().having(
          (error) => error.message,
          'missing original permit',
          contains('workspace_permit_required'),
        ),
      ),
    );
    expect(paths, isEmpty);

    final imported = await bridge.reloadPluginsFromUrls([
      url('/subscription.json'),
    ]);
    expect(imported.failures, isEmpty);
    expect(imported.restoredUrls.single, url('/complete.js'));
    expect(paths, ['/subscription.json', '/complete.js']);
    expect(bridge.pluginCatalog.single.displayName, 'URL Native');
    await bridge.removePlugin(bridge.pluginCatalog.single.id);
    for (final path in ['/six.js', '/large-subscription.json']) {
      final large = await bridge.reloadPluginsFromUrls([url(path)]);
      expect(large.failures, isEmpty);
      expect(
        large.restoredUrls.single,
        url(path == '/six.js' ? '/six.js' : '/ten.js'),
      );
      expect(bridge.pluginCatalog.single.displayName, 'URL Native');
      expect(
        utf8.encode(bridge.installedPlugins.single['source']!),
        hasLength(path == '/six.js' ? 6 * 1024 * 1024 : pluginSourceByteLimit),
      );
      await bridge.removePlugin(bridge.pluginCatalog.single.id);
    }
    final permit = await bridge.capturePluginPermit();
    Future<Object?> fetch(String path, {Map<String, dynamic>? token}) =>
        bridge.callEntry('', '__pluginSourceFetch', [
          {'version': 1, 'url': url(path), 'permit': token ?? permit},
        ]);
    final redirected = await fetch('/redirect') as Map;
    expect(redirected['source'], script);
    expect(paths.where((path) => path == '/complete.js'), hasLength(2));
    for (final entry in {
      '/large-header': 'plugin_source_exceeds_byte_limit',
      '/large-body': 'plugin_source_exceeds_byte_limit',
      '/invalid-utf8': 'plugin_source_invalid_utf8',
      '/empty': 'plugin_source_empty_response',
      '/missing': 'plugin_source_http_404',
    }.entries) {
      await expectLater(
        fetch(entry.key),
        throwsA(
          isA<RustBridgeException>().having(
            (error) => error.message,
            'bounded source',
            contains(entry.value),
          ),
        ),
      );
    }
    await expectLater(
      fetch('/bad-redirect'),
      throwsA(isA<RustBridgeException>()),
    );
    expect(bridge.pluginCatalog, isEmpty);

    for (final subscription in [false, true]) {
      stalled = Completer<void>();
      following = Completer<void>();
      prefetched = Completer<void>();
      final waiting = bridge.reloadPluginsFromUrls(
        subscription
            ? [url('/children.json')]
            : [
                url('/stall.js'),
                url('/following.js'),
                url('/prefetched.js'),
                url('/after-batch.js'),
              ],
      );
      await stalled.future.timeout(const Duration(seconds: 5));
      if (!subscription) {
        // All admitted peers must reach the server before retiring the permit.
        await Future.wait([following.future, prefetched.future])
            .timeout(const Duration(seconds: 5));
      }
      await policy.switchMode(WorkspaceMode.local);
      await policy.switchMode(WorkspaceMode.online);
      final cancelled = await waiting.timeout(const Duration(seconds: 3));
      expect(cancelled.restoredUrls, isEmpty);
      expect(cancelled.failures, isNotEmpty);
      expect(
        paths,
        isNot(contains(subscription ? '/child-next.js' : '/after-batch.js')),
      );
      expect(bridge.pluginCatalog, isEmpty);
      expect(bridge.installedPlugins, isEmpty);
    }
    final calls = paths.length;
    await expectLater(
      fetch('/old-task'),
      throwsA(
        isA<RustBridgeException>().having(
          (error) => error.message,
          'old permit',
          contains('workspace_request_expired'),
        ),
      ),
    );
    expect(paths, hasLength(calls));
    final savedRegistry = (await SharedPreferences.getInstance()).get(
      'plugins.registry.v2',
    );
    await expectLater(
      bridge.importPlugin(
        'old-result.js',
        script,
        workspacePermit: permit,
        acquirePermit: false,
      ),
      throwsStateError,
    );
    await expectLater(
      bridge.importPlugin('legacy-result.js', script, acquirePermit: false),
      throwsA(
        isA<RustBridgeException>().having(
          (error) => error.message,
          'legacy registration',
          contains('workspace_permit_required'),
        ),
      ),
    );
    expect(bridge.installedPlugins, isEmpty);
    expect(
      (await SharedPreferences.getInstance()).get('plugins.registry.v2'),
      savedRegistry,
    );
    final fresh = await bridge.reloadPluginsFromUrls([url('/complete.js')]);
    expect(fresh.failures, isEmpty);
    expect(fresh.restoredUrls.single, url('/complete.js'));
    expect(bridge.pluginCatalog.single.displayName, 'URL Native');
  });
}
