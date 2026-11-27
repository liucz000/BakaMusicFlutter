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
    'reconciliation fault cancels native sockets and prevents new requests',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensureCore();
      var failCommit = false;
      var failSnapshot = false;
      String? stored;
      final workspace = WorkspaceService(
        read: () async => stored,
        write: (value) async {
          stored = value;
        },
        invoke: (command) async {
          if (command['op'] == 'commit' && failCommit) {
            failSnapshot = true;
            throw StateError('commit_response_lost');
          }
          if (command['op'] == 'snapshot' && failSnapshot) {
            throw StateError('reconciliation_failed');
          }
          return bridge.callEntry('', '__workspace', [
            {'version': 1, 'command': command},
          ]);
        },
      );
      addTearDown(workspace.dispose);
      await workspace.restore();
      final binding = WorkspacePluginBinding(policy: workspace, bridge: bridge);
      addTearDown(() async {
        if (workspace.operational) await workspace.restoreLocalOnly();
        binding.dispose();
      });
      await workspace.unlock(confirmed: true);
      await workspace.switchMode(WorkspaceMode.online);
      await bridge.importPlugin(
        'fault-http.js',
        v2Fixture(
          id: 'fixture.faulthttp',
          name: 'Fault HTTP',
          capabilities: ['search', 'collections.get'],
          handlers: """search: async ({url}, sdk) => {
        const response = await sdk.http.request({url, responseType: 'text'});
        return {items: [{id: 'reply', title: response.body}], nextCursor: null};
      }, collections: {get: async ({url}, sdk) => {
        const response = await sdk.http.request({url, responseType: 'bytes'});
        return {id: 'reply', title: sdk.bytes.decode(response.body)};
      }}""",
        ),
      );
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final started = Completer<void>();
      var received = 0;
      final responses = <HttpResponse>[];
      server.listen((request) async {
        received++;
        responses.add(request.response);
        request.response.contentLength = 1000;
        request.response.write('partial');
        await request.response.flush();
        if (received == 2 && !started.isCompleted) started.complete();
      });
      final url = 'http://127.0.0.1:${server.port}/pending';
      Future<Object?> request(String entry) => bridge
          .callEntry('fixture.faulthttp', entry, [
            {'url': url},
          ])
          .timeout(const Duration(seconds: 5));
      final requests = [request('search'), request('collections.get')];
      final cancelled = [
        for (final request in requests)
          expectLater(
            request,
            throwsA(
              isA<RustBridgeException>().having(
                (error) => error.message,
                'native request cancellation',
                anyOf(
                  'workspace_request_cancelled',
                  'workspace_request_expired',
                ),
              ),
            ),
          ),
      ];
      await started.future.timeout(const Duration(seconds: 5));
      failCommit = true;
      await expectLater(
        workspace.setStartupMode(WorkspaceStartupMode.rememberLast),
        throwsStateError,
      );
      expect(workspace.operational, isFalse);
      expect(workspace.nativeFaultConfirmed, isTrue);
      await Future.wait(cancelled);
      for (final entry in ['search', 'collections.get']) {
        await expectLater(
          request(entry),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'faulted owner admission',
              'workspace_service_not_ready',
            ),
          ),
        );
      }
      expect(received, 2);
      final state = await bridge.callEntry('', '__workspace', [
        {
          'version': 1,
          'command': {'op': 'snapshot'},
        },
      ]) as Map;
      expect(state['faulted'], true);
      expect(state['networkAllowed'], false);
      expect(jsonDecode(stored!)['onlineUnlocked'], true);
      for (final response in responses) {
        try {
          await response.close();
        } catch (_) {
          /* Socket cancelled by native. */
        }
      }
    },
  );
}
