import 'package:flutter/services.dart';

/// Output-only snapshots captured by AVAudioSession's route notification.
class IosAudioRouteChange {
  const IosAudioRouteChange({
    required this.hadExternalOutput,
    required this.hasExternalOutput,
  });

  factory IosAudioRouteChange.fromMessage(dynamic message) {
    if (message is! Map ||
        message['hadExternalOutput'] is! bool ||
        message['hasExternalOutput'] is! bool) {
      throw const FormatException('Invalid iOS audio route event');
    }
    return IosAudioRouteChange(
      hadExternalOutput: message['hadExternalOutput'] as bool,
      hasExternalOutput: message['hasExternalOutput'] as bool,
    );
  }

  final bool hadExternalOutput;
  final bool hasExternalOutput;
  bool get lostExternalOutput => hadExternalOutput && !hasExternalOutput;
}

class IosAudioRoute {
  static const _channel = EventChannel('cc.baka.music/audio_route/events');

  static Stream<IosAudioRouteChange> get events =>
      _channel.receiveBroadcastStream().map(IosAudioRouteChange.fromMessage);
}
