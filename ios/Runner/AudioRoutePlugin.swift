import AVFAudio
import Flutter
import Foundation

/// Observes route snapshots without configuring or activating the audio session.
final class AudioRoutePlugin: NSObject, FlutterPlugin, FlutterStreamHandler {
  private var observer: NSObjectProtocol?
  private var sink: FlutterEventSink?
  private var listenerID: UUID?

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterEventChannel(
      name: "cc.baka.music/audio_route/events",
      binaryMessenger: registrar.messenger()
    )
    channel.setStreamHandler(AudioRoutePlugin())
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    stopObserving()
    sink = events
    let listenerID = UUID()
    self.listenerID = listenerID
    observer = NotificationCenter.default.addObserver(
      forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil
    ) { [weak self] notification in
      guard let rawReason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
        let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason),
        reason == .oldDeviceUnavailable || reason == .newDeviceAvailable,
        let previous = notification.userInfo?[AVAudioSessionRouteChangePreviousRouteKey]
          as? AVAudioSessionRouteDescription else { return }
      // Capture on the notification thread, before another route change occurs.
      // Using Apple's previousRoute also covers the very first disconnect.
      let current = AVAudioSession.sharedInstance().currentRoute
      let event = Self.event(
        previousOutputs: previous.outputs.map { $0.portType },
        currentOutputs: current.outputs.map { $0.portType }
      )
      DispatchQueue.main.async { [weak self] in
        guard let self = self, self.listenerID == listenerID else { return }
        self.sink?(event)
      }
    }
    return nil
  }

  static func event(previousOutputs: [AVAudioSession.Port], currentOutputs: [AVAudioSession.Port]) -> [String: Bool] {
    func external(_ port: AVAudioSession.Port) -> Bool {
      port != .builtInSpeaker && port != .builtInReceiver && port != .builtInMic
    }
    // No device names, UIDs or input-only ports cross the channel.
    return [
      "hadExternalOutput": previousOutputs.contains(where: external),
      "hasExternalOutput": currentOutputs.contains(where: external),
    ]
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    stopObserving()
    return nil
  }

  private func stopObserving() {
    if let observer = observer { NotificationCenter.default.removeObserver(observer) }
    observer = nil
    sink = nil
    listenerID = nil
  }

  deinit { stopObserving() }
}
