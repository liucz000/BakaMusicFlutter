import Flutter
import Foundation

/// Owns Apple's background URLSession lifecycle. Download rules and ledger
/// updates remain in Dart/Rust; events carry taskId, generation and a sandbox
/// destination so the caller can submit them to the native state contract.
final class BackgroundDownloadPlugin: NSObject, FlutterPlugin, FlutterStreamHandler, URLSessionDownloadDelegate {
  private static weak var shared: BackgroundDownloadPlugin?
  private static var pendingEvents = [[String: Any]]()
  private static var pendingCompletions = [String: () -> Void]()

  private let registrar: FlutterPluginRegistrar
  private let sessionIdentifier = "cc.baka.music.download"
  private lazy var session: URLSession = {
    let configuration = URLSessionConfiguration.background(withIdentifier: sessionIdentifier)
    configuration.sessionSendsLaunchEvents = true
    configuration.isDiscretionary = false
    configuration.allowsCellularAccess = true
    // The Rust-reviewed request is the only source of authentication state.
    // Never attach ambient cookies or URL credentials to redirects in a
    // background session that outlives the app process.
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.urlCredentialStorage = nil
    let queue = OperationQueue()
    queue.maxConcurrentOperationCount = 1
    return URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
  }()
  private var eventSink: FlutterEventSink?

  private init(registrar: FlutterPluginRegistrar) {
    self.registrar = registrar
    super.init()
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let instance = BackgroundDownloadPlugin(registrar: registrar)
    shared = instance
    let channel = FlutterMethodChannel(
      name: "cc.baka.music/background_download",
      binaryMessenger: registrar.messenger()
    )
    registrar.addMethodCallDelegate(instance, channel: channel)
    let events = FlutterEventChannel(
      name: "cc.baka.music/background_download/events",
      binaryMessenger: registrar.messenger()
    )
    events.setStreamHandler(instance)
    instance.flushPendingEvents()
  }

  /// Called from AppDelegate when iOS relaunches the process for this session.
  static func handleEvents(forBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
    guard identifier == "cc.baka.music.download" else {
      // Do not leave an unrelated system session waiting on this process.
      completionHandler()
      return
    }
    pendingCompletions[identifier] = completionHandler
    if let instance = shared {
      instance.flushPendingEvents()
    }
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "start":
      start(call.arguments, result: result)
    case "cancel":
      cancel(call.arguments, result: result)
    case "tasks":
    session.getAllTasks { tasks in
      result(tasks.compactMap { self.metadata(for: $0) })
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func start(_ arguments: Any?, result: @escaping FlutterResult) {
    guard let args = arguments as? [String: Any],
          let taskId = args["taskId"] as? String, !taskId.isEmpty,
          let urlString = args["url"] as? String,
          let url = URL(string: urlString), url.scheme == "http" || url.scheme == "https",
          let generation = args["generation"] as? NSNumber,
          let destination = args["destination"] as? String,
          !destination.isEmpty,
          containedDestination(at: destination) else {
      result(FlutterError(code: "background_download_args", message: "Invalid download arguments", details: nil))
      return
    }
    var request = URLRequest(url: url)
    request.httpShouldHandleCookies = false
    request.setValue("*/*", forHTTPHeaderField: "Accept")
    request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
    if let headers = args["headers"] as? [String: String] {
      for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
    }
    let metadata: [String: Any] = [
      "taskId": taskId,
      "generation": generation.intValue,
      "destination": destination,
    ]
    guard let descriptionData = try? JSONSerialization.data(withJSONObject: metadata),
          let description = String(data: descriptionData, encoding: .utf8) else {
      result(FlutterError(code: "background_download_args", message: "Invalid task metadata", details: nil))
      return
    }
    session.getAllTasks { [weak self] tasks in
      guard let self else { return }
      let matches = tasks.filter { self.metadata(for: $0)?["taskId"] as? String == taskId }
      if let existing = matches.first(where: {
        guard let metadata = self.metadata(for: $0),
              let existingGeneration = metadata["generation"] as? NSNumber else { return false }
        return existingGeneration.intValue == generation.intValue && $0.state != .canceling
      }), let metadata = self.metadata(for: existing) {
        var response = metadata
        response["reused"] = true
        result(response)
        return
      }
      matches.forEach { task in
        if let metadata = self.metadata(for: task),
           let existingGeneration = metadata["generation"] as? NSNumber,
           existingGeneration.intValue < generation.intValue {
          task.cancel()
        }
      }
      let task = self.session.downloadTask(with: request)
      task.taskDescription = description
      task.resume()
      result(["taskId": taskId, "generation": generation.intValue, "taskIdentifier": task.taskIdentifier, "reused": false])
    }
  }

  private func cancel(_ arguments: Any?, result: @escaping FlutterResult) {
    guard let args = arguments as? [String: Any], let taskId = args["taskId"] as? String else {
      result(false)
      return
    }
    session.getAllTasks { tasks in
      let matches = tasks.filter { self.metadata(for: $0)?["taskId"] as? String == taskId }
      matches.forEach { $0.cancel() }
      for task in matches {
        var event = self.metadata(for: task) ?? ["taskId": taskId]
        event["kind"] = "cancelled"
        event["path"] = event["destination"]
        self.emit(event)
      }
      result(!matches.isEmpty)
    }
  }

  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                  didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                  totalBytesExpectedToWrite: Int64) {
    guard var event = metadata(for: downloadTask) else { return }
    event["kind"] = "progress"
    event["receivedBytes"] = totalBytesWritten
    event["totalBytes"] = totalBytesExpectedToWrite
    emit(event)
  }

  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                  didFinishDownloadingTo location: URL) {
    guard var event = metadata(for: downloadTask),
          let destinationPath = event["destination"] as? String else { return }
    event["receivedBytes"] = downloadTask.countOfBytesReceived
    event["totalBytes"] = downloadTask.countOfBytesExpectedToReceive
    if let response = downloadTask.response as? HTTPURLResponse {
      event["statusCode"] = response.statusCode
      if let contentType = response.value(forHTTPHeaderField: "Content-Type") {
        event["contentType"] = contentType
      }
    }
    do {
      guard containedDestination(at: destinationPath) else {
        throw NSError(
          domain: "cc.baka.music.background-download",
          code: 1,
          userInfo: [NSLocalizedDescriptionKey: "Destination left the application sandbox"]
        )
      }
      let destination = URL(fileURLWithPath: destinationPath)
      try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
      if FileManager.default.fileExists(atPath: destination.path) {
        _ = try FileManager.default.replaceItemAt(destination, withItemAt: location)
      } else {
        try FileManager.default.moveItem(at: location, to: destination)
      }
      event["kind"] = "completed"
      event["path"] = destination.path
      emit(event)
    } catch {
      event["kind"] = "failed"
      event["path"] = destinationPath
      event["error"] = error.localizedDescription
      emit(event)
    }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    guard error != nil, var event = metadata(for: task) else { return }
    let nsError = error as NSError?
    event["kind"] = task.state == .canceling ? "cancelled" : "failed"
    event["path"] = event["destination"]
    event["error"] = error?.localizedDescription ?? "background download failed"
    if task.state != .canceling, let nsError {
      event["errorCode"] = nsError.code
      event["errorDomain"] = nsError.domain
    }
    emit(event)
  }

  func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
    guard let completion = Self.pendingCompletions.removeValue(forKey: session.configuration.identifier ?? "") else { return }
    completion()
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    eventSink = events
    flushPendingEvents()
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }

  private func metadata(for task: URLSessionTask) -> [String: Any]? {
    guard let description = task.taskDescription,
          let data = description.data(using: .utf8),
          let metadata = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    var enriched = metadata
    enriched["taskIdentifier"] = task.taskIdentifier
    enriched["urlSessionState"] = task.state.rawValue
    return enriched
  }

  private func containedDestination(at path: String) -> Bool {
    let candidate = URL(fileURLWithPath: path).standardizedFileURL
    let roots = [
      FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0],
      FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0],
    ].map { $0.standardizedFileURL }
    return roots.contains { root in
      candidate.path == root.path || candidate.path.hasPrefix(root.path + "/")
    }
  }

  private func emit(_ event: [String: Any]) {
    guard let eventSink else {
      Self.pendingEvents.append(event)
      return
    }
    eventSink(event)
  }

  private func flushPendingEvents() {
    guard !Self.pendingEvents.isEmpty else { return }
    let events = Self.pendingEvents
    Self.pendingEvents.removeAll()
    for event in events { emit(event) }
  }
}
