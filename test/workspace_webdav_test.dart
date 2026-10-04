import 'dart:async';
import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/rust/webdav.dart';
import 'package:baka_music/services/workspace_library_binding.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'workspace errors show a recovery action without native terminology',
    () {
      expect(
        NativeWebDav.failureMessage(
          RustBridgeException('workspace_request_cancelled'),
        ),
        '云备份操作已停止。切换到在线后重试。',
      );
      expect(
        NativeWebDav.failureMessage(
          StateError('workspace_cloudLibrary_permit_expired'),
        ),
        '云备份操作已停止。切换到在线后重试。',
      );
      final other = StateError('WebDAV authentication failed (401)');
      expect(NativeWebDav.failureMessage(other), same(other));
    },
  );
  test('WebDAV uses original cloud admission and cancels backup/restore on local switch', () async {
    SharedPreferences.setMockInitialValues({});
    final bridge = await RustBridge.ensureCore();
    final policy = WorkspaceService.native(bridge);
    await policy.restore();
    final binding = WorkspaceLibraryBinding(policy: policy, bridge: bridge);
    final provider = bridge.libraryPermitProvider!;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final url = 'http://127.0.0.1:${server.port}/dav';
    final requests = <String>[];
    final held = <HttpResponse>[];
    Completer<void>? entered;
    bool hold = false;
    server.listen((request) async {
      requests.add('${request.method} ${request.uri.path}');
      expect(
        request.headers.value(HttpHeaders.authorizationHeader),
        startsWith('Basic '),
      );
      await request.drain<void>();
      try {
        if (hold) {
          held.add(request.response);
          if (request.method == 'GET') {
            request.response.contentLength = 1000;
            request.response.bufferOutput = false;
            request.response.write('{');
            await request.response.flush();
          }
          entered!.complete();
          return;
        }
        if (request.method == 'MKCOL') {
          request.response.statusCode = 405;
        } else if (request.method == 'PUT') {
          request.response.statusCode = 201;
        } else if (request.uri.path.endsWith('/BakaMusicBackup.json')) {
          request.response.statusCode = 404;
        } else {
          request.response.write('{"legacy":true}');
        }
        await request.response.close();
      } catch (_) {
        // Native policy closes revoked requests.
      }
    });
    addTearDown(() async {
      bridge.libraryPermitProvider = provider;
      await policy.fault();
      binding.dispose();
      policy.dispose();
      await server.close(force: true);
      for (final response in held) {
        try {
          await response.close();
        } catch (_) {}
      }
    });
    Future<String?> transfer(
      Map<String, dynamic>? permit, {
      bool backup = false,
    }) => NativeWebDav.transfer(
      url: url,
      username: 'fixture-user',
      password: 'fixture-password',
      payload: backup ? '{"test":true}' : null,
      workspacePermit: permit,
    );
    final rejected = throwsA(
      anyOf(isA<StateError>(), isA<RustBridgeException>()),
    );
    await expectLater(bridge.captureCloudLibraryPermit(), rejected);
    await expectLater(transfer(null), rejected);
    expect(requests, isEmpty);
    await policy.unlock(confirmed: true);
    await policy.switchMode(WorkspaceMode.online);
    await expectLater(transfer(null), rejected);
    expect(requests, isEmpty);
    final wrong = (await policy.acquire(WorkspaceNetworkCapability.plugin))
        .toNativeToken();
    await expectLater(transfer(wrong), rejected);
    expect(requests, isEmpty);
    final permit = await bridge.captureCloudLibraryPermit();
    expect(await transfer(permit, backup: true), isNull);
    expect(requests, [
      'MKCOL /dav/BakaMusic',
      'PUT /dav/BakaMusic/BakaMusicBackup.json',
    ]);
    expect(await transfer(permit), '{"legacy":true}');
    expect(requests.sublist(2), [
      'GET /dav/BakaMusic/BakaMusicBackup.json',
      'GET /dav/MusicFree/MusicFreeBackup.json',
    ]);
    for (final backup in [true, false]) {
      entered = Completer<void>();
      hold = true;
      final original = await bridge.captureCloudLibraryPermit();
      final before = requests.length;
      final pending = transfer(original, backup: backup);
      final failed = expectLater(pending, rejected);
      await entered.future.timeout(const Duration(seconds: 5));
      await policy.switchMode(WorkspaceMode.local);
      await failed.timeout(const Duration(seconds: 5));
      expect(requests.length, before + 1);
      await policy.switchMode(WorkspaceMode.online);
      hold = false;
      await expectLater(transfer(original, backup: backup), rejected);
      expect(requests.length, before + 1);
      expect(
        await transfer(await bridge.captureCloudLibraryPermit()),
        '{"legacy":true}',
      );
    }
    // Capture before caller-owned waits; reentry cannot replace the token.
    final captured = Completer<void>(), release = Completer<void>();
    bridge.libraryPermitProvider = () async {
      final original = (await policy.acquire(
        WorkspaceNetworkCapability.cloudLibrary,
      )).toNativeToken();
      captured.complete();
      await release.future;
      return original;
    };
    final capture = bridge.captureCloudLibraryPermit();
    final denied = expectLater(capture, rejected);
    await captured.future;
    await policy.switchMode(WorkspaceMode.local);
    await policy.switchMode(WorkspaceMode.online);
    release.complete();
    await denied;
  });
}
