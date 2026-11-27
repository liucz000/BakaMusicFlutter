import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'support/v2_fixture.dart';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Connection {
  _Connection(this.socket);
  final Socket socket;
  final closed = Completer<void>();

  void observe(void Function() ready) {
    var sent = false;
    final header = <int>[];
    void finish() {
      if (!closed.isCompleted) closed.complete();
      socket.destroy();
    }

    socket.listen(
      (data) {
        header.addAll(data);
        if (!sent && utf8.decode(header).contains('\r\n\r\n')) {
          sent = true;
          socket.add(
            ascii.encode(
              'HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n',
            ),
          );
          unawaited(socket.flush().then((_) => ready()));
        }
      },
      onDone: finish,
      onError: (Object e, StackTrace s) => finish(),
    );
  }

  Future<void> complete() async {
    socket.add(ascii.encode('{}'));
    await socket.flush();
    // Content-Length and Connection: close let the client finish the exchange.
    // Keep observing its read side instead of racing a server-side close with
    // the native client's receipt of the final bytes on Windows.
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'playback lyrics close HTTP on selection and retry without poisoning cache',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({});
      await bridge.importPlugin(
        'lyric-lifetime.js',
        v2Fixture(
          id: 'test.lyric-lifetime',
          capabilities: ['lyrics.get', 'auth.status'],
          prelude: 'let calls=0;',
          handlers: r"""
        lyrics:{get:async({entity:t},sdk)=>{calls++;await sdk.http.request({url:t.api,timeoutMs:30000});return {rawLrc:'[00:01.00]line'}}},
        auth:{status:()=>calls}
      """,
        ),
      );
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final arrivals = StreamController<_Connection>();
      final connections = <_Connection>[];
      final subscription = server.listen((socket) {
        final connection = _Connection(socket);
        connections.add(connection);
        connection.observe(() => arrivals.add(connection));
      });
      final iterator = StreamIterator(arrivals.stream);
      Future<T> waitFor<T>(Future<T> operation, String stage) =>
          operation.timeout(
            const Duration(seconds: 5),
            onTimeout: () => throw TimeoutException('Lyric lifetime: $stage'),
          );
      Future<_Connection> next(String stage) async {
        expect(await waitFor(iterator.moveNext(), stage), isTrue);
        return iterator.current;
      }

      addTearDown(() async {
        for (final connection in connections) {
          connection.socket.destroy();
        }
        await iterator.cancel();
        await arrivals.close();
        await subscription.cancel();
        await server.close();
      });
      final track = Track(
        providerId: 'test.lyric-lifetime',
        id: 1,
        title: 'Line',
        raw: {'api': 'http://127.0.0.1:${server.port}/lyric'},
      );
      final token = bridge.beginPlaybackRequest();
      expect(bridge.currentPlaybackRequest(), token);
      expect(
        bridge.currentPlaybackRequest(),
        token,
      ); // Reading does not select.
      final pending = bridge
          .getLyric(track, playbackToken: token)
          .then<Object>((value) => value, onError: (Object error) => error);
      final first = await next('first HTTP request headers');
      final current = bridge.beginPlaybackRequest();
      final error = await waitFor(pending, 'superseded lyric result');
      expect(error, isA<RustBridgeException>());
      expect(error.toString(), contains('superseded'));
      await waitFor(first.closed.future, 'cancelled HTTP socket closure');
      expect(
        await bridge.callProviderCapability(
          'test.lyric-lifetime',
          'auth.status',
          {},
        ),
        1,
      );

      final retry = bridge.getLyric(track, playbackToken: current);
      final second = await next('retry HTTP request headers');
      await second.complete();
      expect((await retry).parsedLines, isNotEmpty);
      expect((await bridge.getLyric(track)).parsedLines, isNotEmpty);
      expect(
        (await bridge.getLyric(track, playbackToken: current)).parsedLines,
        isNotEmpty,
      );
      expect(
        await bridge.callProviderCapability(
          'test.lyric-lifetime',
          'auth.status',
          {},
        ),
        2,
      );
      await expectLater(
        bridge.getLyric(track, playbackToken: token),
        throwsA(isA<RustBridgeException>()),
      ); // Cached values still check tokens.
      expect(
        await bridge.callProviderCapability(
          'test.lyric-lifetime',
          'auth.status',
          {},
        ),
        2,
      );
    },
  );
}
