import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_service.dart';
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
      await workspace.unlock(confirmed: true);
      await workspace.switchMode(WorkspaceMode.online);
      await bridge.importPlugin('fault-http.js', '''
const axios = require('axios');
module.exports = {
  platform: 'Fault HTTP',
  axios: async (url) => {
    try { return (await axios.get(url)).data; }
    catch (error) { return String(error); }
  },
  lx: async (url) => JSON.parse(await __baka.lx_http(1, JSON.stringify({
    url, method:'get', headers:{}, body:null, body_hex:null,
    form:null, form_data:null, timeout_ms:20000
  }))).error
};
''', kind: 'native');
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
          .callEntry('Fault HTTP', entry, [url])
          .timeout(const Duration(seconds: 5));
      final requests = [request('axios'), request('lx')];
      await started.future.timeout(const Duration(seconds: 5));
      failCommit = true;
      await expectLater(
        workspace.setStartupMode(WorkspaceStartupMode.rememberLast),
        throwsStateError,
      );
      expect(workspace.operational, isFalse);
      expect(workspace.nativeFaultConfirmed, isTrue);
      for (final result in await Future.wait(requests)) {
        expect(result, contains('workspace_request_cancelled'));
      }
      for (final entry in ['axios', 'lx']) {
        expect(await request(entry), contains('workspace_network_disabled'));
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
