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
    'core and remembered-online startup block real HTTP until durable ack',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensureCore();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var received = 0;
      server.listen((request) {
        received++;
        request.response.write('ready');
        request.response.close();
      });
      await bridge.importPlugin('startup-admission.js', '''
const axios = require('axios');
module.exports = {platform:'Startup admission', run:async (url) => {
  try { return (await axios.get(url)).data; }
  catch (error) { return String(error); }
}};
''', kind: 'native');
      Future<Object?> request() => bridge
          .callEntry('Startup admission', 'run', [
            'http://127.0.0.1:${server.port}/test',
          ])
          .timeout(const Duration(seconds: 5));
      // No preference owner exists yet: ensureCore already enabled enforcement.
      expect(await request(), contains('workspace_network_disabled'));
      expect(received, 0);

      var stored = jsonEncode({
        'version': 1,
        'onlineUnlocked': true,
        'startupMode': 'rememberLast',
        'lastMode': 'online',
      });
      var failWrite = true;
      final enteredWrite = Completer<void>();
      final releaseWrite = Completer<void>();
      final owner = WorkspaceService(
        invoke: (command) => bridge.callEntry('', '__workspace', [
          {'version': 1, 'command': command},
        ]),
        read: () async => stored,
        write: (value) async {
          if (failWrite) {
            enteredWrite.complete();
            await releaseWrite.future;
            throw StateError('disk_full');
          }
          stored = value;
        },
      );
      addTearDown(owner.dispose);
      final rejected = expectLater(owner.restore(), throwsStateError);
      await enteredWrite.future;
      expect(owner.operational, isFalse);
      expect(await request(), contains('workspace_network_disabled'));
      expect(received, 0);
      releaseWrite.complete();
      await rejected;
      expect(await request(), contains('workspace_network_disabled'));
      expect(received, 0);
      failWrite = false;
      await owner.restore();
      expect(owner.snapshot!.activeMode, WorkspaceMode.online);
      expect(owner.snapshot!.activationPending, isFalse);
      expect(owner.operational, isTrue);
      expect(await request(), 'ready');
      expect(received, 1);
    },
  );
}
