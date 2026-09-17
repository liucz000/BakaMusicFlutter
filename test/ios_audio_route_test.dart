import 'dart:async';

import 'package:baka_music/services/ios_audio_route.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('strictly parses output snapshots, including the first disconnect', () {
    for (final before in [false, true]) {
      for (final after in [false, true]) {
        final event = IosAudioRouteChange.fromMessage({
          'hadExternalOutput': before,
          'hasExternalOutput': after,
        });
        expect(event.lostExternalOutput, before && !after);
      }
    }
    for (final invalid in [
      null,
      [],
      {},
      {'hadExternalOutput': true},
      {'hadExternalOutput': 'true', 'hasExternalOutput': false},
    ]) {
      expect(
        () => IosAudioRouteChange.fromMessage(invalid),
        throwsFormatException,
      );
    }
  });

  test(
    'event channel forwards snapshots/errors and cancels observation',
    () async {
      const channel = 'cc.baka.music/audio_route/events';
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final listened = Completer<void>();
      final calls = <String>[];
      messenger.setMockMethodCallHandler(const MethodChannel(channel), (
        call,
      ) async {
        calls.add(call.method);
        if (call.method == 'listen') listened.complete();
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          const MethodChannel(channel),
          null,
        ),
      );
      final event = Completer<IosAudioRouteChange>();
      final error = Completer<Object>();
      final subscription = IosAudioRoute.events.listen(
        event.complete,
        onError: error.complete,
      );
      await listened.future;
      await messenger.handlePlatformMessage(
        channel,
        const StandardMethodCodec().encodeSuccessEnvelope({
          'hadExternalOutput': true,
          'hasExternalOutput': false,
        }),
        (_) {},
      );
      expect((await event.future).lostExternalOutput, isTrue);
      await messenger.handlePlatformMessage(
        channel,
        const StandardMethodCodec().encodeErrorEnvelope(
          code: 'route_failure',
          message: 'fixture',
        ),
        (_) {},
      );
      expect(await error.future, isA<PlatformException>());
      await subscription.cancel();
      expect(calls, ['listen', 'cancel']);
    },
  );
}
