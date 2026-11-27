import 'support/v2_fixture.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'workspace_service_test.dart' show NativeWorkspaceFixture;

// A separate closure scope must not capture the live HttpServer/test context.
Future<Object?> _request(
  int address,
  String url,
  Map<String, dynamic>? permit,
) => Isolate.run(
  () => NativeWorkspaceFixture.invokeAt(
    address,
    'fixture.startup',
    'auth.status',
    {
      'args': [
        {'url': url},
      ],
      'workspacePermit': permit,
    },
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'core and remembered-online startup block real HTTP until durable ack',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensureCore();
      final source = v2Fixture(
        id: 'fixture.startup',
        name: 'Startup admission',
        capabilities: ['auth.status'],
        handlers: """auth: {status: async ({url}, sdk) =>
          (await sdk.http.request({url, responseType:'text', timeoutMs:2000})).body}""",
      );
      // Core bootstrap cannot initialize a plugin before an original permit exists.
      await expectLater(
        bridge.importPlugin('startup-admission.js', source),
        throwsA(
          isA<RustBridgeException>().having(
            (e) => e.message,
            'native admission',
            contains('workspace_permit_required'),
          ),
        ),
      );
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var received = 0;
      server.listen((request) {
        received++;
        request.response.write('ready');
        request.response.close();
      });
      // A retained source fixture starts pending, then enters the same native
      // snapshot boundary used by ensureCore. No JavaScript has run yet.
      final native = NativeWorkspaceFixture(
        sources: {'fixture.startup': source},
      );
      addTearDown(native.dispose);
      native.call({'op': 'snapshot'});
      final address = native.engine.address;
      final url = 'http://127.0.0.1:${server.port}/test';
      Future<Object?> request({Map<String, dynamic>? permit}) =>
          _request(address, url, permit);
      final denied = throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'missing original permit',
          contains('workspace_permit_required'),
        ),
      );
      await expectLater(request(), denied);
      expect(received, 0);
      var stored = jsonEncode({
        'version': 1,
        'onlineUnlocked': true,
        'startupMode': 'rememberLast',
        'lastMode': 'online',
      });
      var failWrite = true;
      final enteredWrite = Completer<void>(), releaseWrite = Completer<void>();
      final owner = WorkspaceService(
        invoke: (command) async => native.call(command),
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
      expect(owner.operational, false);
      await expectLater(request(), denied);
      expect(received, 0);
      releaseWrite.complete();
      await rejected;
      await expectLater(request(), denied);
      expect(received, 0);
      failWrite = false;
      await owner.restore();
      expect(owner.snapshot!.activeMode, WorkspaceMode.online);
      expect(owner.snapshot!.activationPending, false);
      final token = (await owner.acquire(WorkspaceNetworkCapability.plugin))
          .toNativeToken();
      expect(await request(permit: token), 'ready');
      expect(received, 1);
      await owner.fault();
    },
  );
}
