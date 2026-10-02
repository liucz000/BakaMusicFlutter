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

  for (final remainsActive in [false, true]) {
    test(
      'native stop confirms idle ledger: remainsActive=$remainsActive',
      () async {
        var reads = 0;
        final cancelled = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              if (call.method == 'tasks') {
                reads++;
                return [
                  if (reads == 1 || remainsActive)
                    {'taskId': 'running', 'urlSessionState': 0},
                  if (reads == 1) {'taskId': 'suspended', 'urlSessionState': 1},
                  {'taskId': 'complete', 'urlSessionState': 3},
                ];
              }
              cancelled.add((call.arguments as Map)['taskId'] as String);
              // False can mean the task finished concurrently. Confirm via ledger.
              return false;
            });
        if (remainsActive) {
          await expectLater(
            IosBackgroundDownload.stopActive(),
            throwsStateError,
          );
        } else {
          await IosBackgroundDownload.stopActive();
        }
        expect(cancelled, ['running', 'suspended']);
        expect(reads, 2);
      },
    );
  }

  test(
    'native stop attempts every task after an individual cancellation error',
    () async {
      var reads = 0;
      final cancelled = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'tasks') {
              reads++;
              return reads == 1
                  ? [
                      for (final id in ['a', 'b'])
                        {'taskId': id, 'urlSessionState': 0},
                    ]
                  : [];
            }
            final id = (call.arguments as Map)['taskId'] as String;
            cancelled.add(id);
            if (id == 'a') throw PlatformException(code: 'finished');
            return true;
          });
      await IosBackgroundDownload.stopActive();
      expect(cancelled, ['a', 'b']);
    },
  );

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
