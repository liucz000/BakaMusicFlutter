import 'dart:io';

import 'package:baka_music/download/download_http.dart';
import 'package:baka_music/download/ios_background_download.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('cc.baka.music/background_download');
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  for (final stopped in [false, true]) {
    test('native stop awaits the all-writer exit barrier: $stopped', () async {
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            expect(call.arguments, isNull);
            return stopped;
          });
      if (stopped) {
        await IosBackgroundDownload.stopActive();
      } else {
        await expectLater(IosBackgroundDownload.stopActive(), throwsStateError);
      }
      expect(calls, ['stopAll']);
    });
  }

  test('native exit barrier failures remain visible to the owner', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'stopAll');
          throw PlatformException(code: 'background_download_not_stopped');
        });
    await expectLater(
      IosBackgroundDownload.stopActive(),
      throwsA(isA<PlatformException>()),
    );
  });

  for (final denyRedirect in [false, true]) {
    test(
      'managed redirect strips credentials and checks permit: deny=$denyRedirect',
      () async {
        final previousOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = previousOverrides);
        final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final client = HttpClient();
        addTearDown(() async {
          client.close(force: true);
          await origin.close(force: true);
          await target.close(force: true);
        });
        var redirected = false;
        var targetRequests = 0;
        target.listen((request) async {
          targetRequests++;
          expect(
            request.headers.value(HttpHeaders.authorizationHeader),
            isNull,
          );
          expect(request.headers.value(HttpHeaders.cookieHeader), isNull);
          expect(request.headers.value('X-Source'), 'fixture');
          request.response.write('ok');
          await request.response.close();
        });
        origin.listen((request) async {
          expect(
            request.headers.value(HttpHeaders.authorizationHeader),
            'Bearer fixture',
          );
          redirected = true;
          request.response.statusCode = 302;
          request.response.headers.set(
            HttpHeaders.locationHeader,
            'http://127.0.0.1:${target.port}/audio',
          );
          await request.response.close();
        });
        final request = sendDownloadRequest(
          client: client,
          uri: Uri.parse('http://127.0.0.1:${origin.port}/audio'),
          headers: {
            'Authorization': 'Bearer fixture',
            'Cookie': 'fixture=1',
            'X-Source': 'fixture',
          },
          checkAdmission: () async {
            if (redirected && denyRedirect) throw StateError('expired');
          },
        );
        if (denyRedirect) {
          await expectLater(request, throwsStateError);
          expect(targetRequests, 0);
        } else {
          final response = await request;
          await response.drain<void>();
          expect(targetRequests, 1);
        }
      },
    );
  }
}
