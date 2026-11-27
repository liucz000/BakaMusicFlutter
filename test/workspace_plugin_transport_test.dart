import 'support/v2_fixture.dart';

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

  test(
    'C ABI shares V2 text and byte HTTP policy, cancels body reads and retries',
    () async {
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
      final source = v2Fixture(
        id: 'fixture.workspacehttp',
        name: 'Workspace HTTP',
        capabilities: ['search', 'collections.get'],
        handlers: """search: async ({url}, sdk) => {
        const response = await sdk.http.request({url, responseType: 'text'});
        return {items: [{id: 'reply', title: response.body}], nextCursor: null};
      }, collections: {get: async ({url}, sdk) => {
        const response = await sdk.http.request({url, responseType: 'bytes'});
        return {id: 'reply', title: sdk.bytes.decode(response.body)};
      }}""",
      );
      await workspace.unlock(confirmed: true);
      await workspace.switchMode(WorkspaceMode.online);
      await bridge.importPlugin('workspace-http.js', source);
      final base = 'http://127.0.0.1:${server.port}';
      Future<Object?> request(String entry, String path) => bridge
          .callEntry('fixture.workspacehttp', entry, [
            {'url': '$base/$path'},
          ])
          .timeout(const Duration(seconds: 5));

      for (final entry in ['search', 'collections.get']) {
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
    },
  );
}
