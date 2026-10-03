import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/workspace_plugin_binding.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('C ABI shares policy with axios and LX HTTP, cancels body reads and retries', () async {
    SharedPreferences.setMockInitialValues({});
    final workspace = await WorkspaceService.open();
    final bridge = RustBridge.instance;
    final binding = WorkspacePluginBinding(policy: workspace, bridge: bridge);
    addTearDown(() async {
      if (workspace.operational) await workspace.restoreLocalOnly();
      binding.dispose();
    });
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var received = 0;
    Completer<void>? started;
    final responses = <HttpResponse>[];
    server.listen((request) async {
      received++;
      if (request.uri.path == '/pending') {
        responses.add(request.response);
        request.response.contentLength = 1000;
        request.response.write('partial');
        await request.response.flush();
        started!.complete();
        // Intentionally leave the body pending: policy must cancel it without
        // waiting for the HTTP timeout or a server reply.
      } else if (request.uri.path == '/redirect') {
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set('location', '/ok');
        await request.response.close();
      } else {
        request.response.write('complete');
        await request.response.close();
      }
    });
    const source = '''
const axios = require('axios');
module.exports = {
  platform: 'Workspace HTTP',
  axios: async (url) => {
    try { return (await axios.get(url)).data; }
    catch (error) { return String(error); }
  },
  lx: async (url) => {
    const result = JSON.parse(await __baka.lx_http(1, JSON.stringify({
      url, method:'get', headers:{}, body:null, body_hex:null,
      form:null, form_data:null, timeout_ms:20000
    })));
    return result.error || Buffer.from(result.raw, 'hex').toString('utf8');
  }
};
''';
    await workspace.unlock(confirmed: true);
    await workspace.switchMode(WorkspaceMode.online);
    await bridge.importPlugin('workspace-http.js', source, kind: 'native');
    final base = 'http://127.0.0.1:${server.port}';
    Future<Object?> request(String entry, String path) => bridge
        .callEntry('Workspace HTTP', entry, ['$base/$path'])
        .timeout(const Duration(seconds: 5));

    for (final entry in ['axios', 'lx']) {
      await workspace.switchMode(WorkspaceMode.online);
      await binding.restore(
        await workspace.acquire(WorkspaceNetworkCapability.plugin),
      );
      final before = received;
      final success = await request(entry, 'redirect');
      expect(jsonEncode(success), contains('complete'));
      expect(received, before + 2);

      await workspace.switchMode(WorkspaceMode.local);
      for (var retry = 0; retry < 2; retry++) {
        await expectLater(
          request(entry, 'ok'),
          throwsA(
            isA<RustBridgeException>().having(
              (error) => error.message,
              'local admission',
              contains('workspace_network_disabled'),
            ),
          ),
        );
      }
      expect(received, before + 2);

      await workspace.switchMode(WorkspaceMode.online);
      await binding.restore(
        await workspace.acquire(WorkspaceNetworkCapability.plugin),
      );
      started = Completer<void>();
      final pending = request(entry, 'pending');
      // Revocation can win at cancellation or at guarded publication. Both
      // reject the original task; a successful old result is never accepted.
      final cancelled = expectLater(
        pending,
        throwsA(
          isA<RustBridgeException>().having(
            (error) => error.message,
            'original call cancellation',
            anyOf('workspace_request_cancelled', 'workspace_request_expired'),
          ),
        ),
      );
      await started.future.timeout(const Duration(seconds: 5));
      await workspace.switchMode(WorkspaceMode.local);
      await workspace.switchMode(WorkspaceMode.online);
      await binding.restore(
        await workspace.acquire(WorkspaceNetworkCapability.plugin),
      );
      await cancelled;
      expect(received, before + 3);
      expect(jsonEncode(await request(entry, 'ok')), contains('complete'));
    }
    await workspace.restoreLocalOnly();
    for (final response in responses) {
      try {
        await response.close();
      } catch (_) {
        /* Already cancelled by Rust. */
      }
    }
  });
}
