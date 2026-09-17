import 'ios_audio_route.dart';

/// Applies route loss immediately, even while a previous pause is persisting.
/// The pause callback must also cancel source loads/session activation intent;
/// platform `playing` alone can still be false while a play is in flight.
class AudioRoutePolicy {
  AudioRoutePolicy({required this.pause, required this.cancelAutomaticResume});

  final Future<void> Function() pause;
  final void Function() cancelAutomaticResume;

  Future<void> handle(IosAudioRouteChange event) {
    if (!event.lostExternalOutput) return Future<void>.value();
    // Do not queue behind an interruption end or asynchronous persistence:
    // a queued resume must observe cancellation in the same event turn.
    return Future<void>.sync(() {
      cancelAutomaticResume();
      return pause();
    });
  }
}
