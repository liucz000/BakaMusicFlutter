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
  private let callbacks: OperationQueue = {
    let queue = OperationQueue()
    queue.maxConcurrentOperationCount = 1
    return queue
  }()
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
    return URLSession(configuration: configuration, delegate: self, delegateQueue: callbacks)
  }()
  private var eventSink: FlutterEventSink?
  private var commands = [() -> Void]()
  private var commandRunning = false
  private var terminalTasks = Set<Int>()
  private let inboxLock = NSLock()
  private var terminalInbox = [[String: Any]]()
  private var inboxReadable = true
  private var inboxURL: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("background-download-terminal-inbox-v2.json")
  }

  private func persistInbox() throws {
    guard inboxReadable else {
      throw NSError(domain: "cc.baka.music.background-download", code: 3,
                    userInfo: [NSLocalizedDescriptionKey: "Terminal inbox needs recovery"])
    }
    try FileManager.default.createDirectory(at: inboxURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    let data = try JSONSerialization.data(withJSONObject: terminalInbox)
    try data.write(to: inboxURL, options: .atomic)
  }

  private func acknowledge(_ arguments: Any?, result: @escaping FlutterResult) {
    guard let args = arguments as? [String: Any], let eventId = args["eventId"] as? String else {
      result(false); return
    }
    inboxLock.lock()
    let original = terminalInbox
    terminalInbox.removeAll { $0["eventId"] as? String == eventId }
    do {
      try persistInbox()
      inboxLock.unlock()
      result(true)
    } catch {
      terminalInbox = original
      inboxLock.unlock()
      result(FlutterError(code: "background_download_inbox", message: "Could not acknowledge event", details: nil))
    }
  }

  // This URLSession belongs exclusively to this plugin. Legacy/unparseable
  // metadata is deliberately included in the stop barrier, never current events.
  private func stopAll(result: @escaping FlutterResult) {
    let deadline = Date().addingTimeInterval(10)
    session.getAllTasks { tasks in
      tasks.forEach { $0.cancel() }
      self.awaitStopped(deadline: deadline, result: result)
    }
  }

  private func awaitStopped(deadline: Date, identifiers: Set<Int>? = nil, result: @escaping FlutterResult) {
    session.getAllTasks { tasks in
      let remaining = tasks.filter { identifiers == nil || identifiers!.contains($0.taskIdentifier) }
      if remaining.isEmpty {
        // Include staged-file delegate writes in the exit barrier before Dart
        // is permitted to discard artifacts for a stopped execution.
        self.callbacks.addBarrierBlock { result(true) }
        return
      }
      guard Date() < deadline else {
        result(FlutterError(code: "background_download_not_stopped", message: "Transfers have not exited", details: nil))
        return
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
        self.awaitStopped(deadline: deadline, identifiers: identifiers, result: result)
      }
    }
  }

  static func canonicalGeneration(_ value: Any?) -> String? {
    guard let text = value as? String, !text.isEmpty,
          text == "0" || !text.hasPrefix("0"),
          text.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
          UInt64(text) != nil else { return nil }
    return text
  }

  private func runNextCommand() {
    guard !commandRunning, !commands.isEmpty else { return }
    commandRunning = true
    commands.removeFirst()()
  }

  private init(registrar: FlutterPluginRegistrar) {
    self.registrar = registrar
    super.init()
    if FileManager.default.fileExists(atPath: inboxURL.path) {
      if let data = try? Data(contentsOf: inboxURL),
         let events = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
        terminalInbox = events
        terminalTasks = Set(events.compactMap { $0["taskIdentifier"] as? Int })
      } else {
        // Preserve corrupt evidence and prevent overwriting an unreadable inbox.
        inboxReadable = false
      }
    }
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
    commands.append { [self] in
      let finish: FlutterResult = { value in
        DispatchQueue.main.async {
          result(value)
          self.commandRunning = false
          self.runNextCommand()
        }
      }
      switch call.method {
      case "start": start(call.arguments, result: finish)
      case "cancel": cancel(call.arguments, result: finish)
      case "stopAll": stopAll(result: finish)
      case "acknowledge": acknowledge(call.arguments, result: finish)
      case "tasks":
        session.getAllTasks { tasks in
          finish(tasks.compactMap { self.metadata(for: $0) })
        }
      default: finish(FlutterMethodNotImplemented)
      }
    }
    runNextCommand()
  }

  private func start(_ arguments: Any?, result: @escaping FlutterResult) {
    guard inboxReadable else {
      result(FlutterError(code: "background_download_inbox", message: "Terminal inbox needs recovery", details: nil))
      return
    }
    guard let args = arguments as? [String: Any],
          let taskId = args["taskId"] as? String, !taskId.isEmpty,
          let urlString = args["url"] as? String,
          let url = URL(string: urlString), url.scheme == "http" || url.scheme == "https",
          let generation = Self.canonicalGeneration(args["generation"]),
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
      "version": 2,
      "generation": generation,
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
              let existingGeneration = Self.canonicalGeneration(metadata["generation"]) else { return false }
        return existingGeneration == generation && $0.state != .canceling && $0.state != .completed
      }), let metadata = self.metadata(for: existing) {
        var response = metadata
        response["reused"] = true
        result(response)
        return
      }
      // A new generation cannot acquire a writer while any older operation
      // is still registered. Rust reconciliation must await actual exit first.
      if matches.contains(where: { $0.state != .completed }) {
        result(FlutterError(code: "background_download_writer_active", message: "Previous transfer has not stopped", details: nil))
        return
      }
      let task = self.session.downloadTask(with: request)
      task.taskDescription = description
      task.resume()
      result(["taskId": taskId, "version": 2,
      "generation": generation, "taskIdentifier": task.taskIdentifier, "reused": false])
    }
  }

  private func cancel(_ arguments: Any?, result: @escaping FlutterResult) {
    guard let args = arguments as? [String: Any], let taskId = args["taskId"] as? String,
          let generation = Self.canonicalGeneration(args["generation"]) else {
      result(false)
      return
    }
    session.getAllTasks { tasks in
      let matches = tasks.filter {
        guard let metadata = self.metadata(for: $0) else { return false }
        return metadata["taskId"] as? String == taskId && metadata["generation"] as? String == generation
      }
      guard !matches.isEmpty else { result(true); return }
      let identifiers = Set(matches.map { $0.taskIdentifier })
      matches.forEach { $0.cancel() }
      self.awaitStopped(deadline: Date().addingTimeInterval(10), identifiers: identifiers, result: result)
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
      // Never overwrite an existing staging artifact on a duplicate callback.
      guard !FileManager.default.fileExists(atPath: destination.path) else {
        throw NSError(domain: "cc.baka.music.background-download", code: 2,
                      userInfo: [NSLocalizedDescriptionKey: "Staging artifact already exists"])
      }
      try FileManager.default.moveItem(at: location, to: destination)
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
    event["kind"] = (error as NSError?)?.code == NSURLErrorCancelled ? "cancelled" : "failed"
    event["path"] = event["destination"]
    event["error"] = error?.localizedDescription ?? "background download failed"
    if task.state != .canceling, let nsError {
      event["errorCode"] = nsError.code
      event["errorDomain"] = nsError.domain
    }
    emit(event)
  }

  func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
    inboxLock.lock()
    do {
      try persistInbox()
      inboxLock.unlock()
    } catch {
      inboxLock.unlock()
      // Do not acknowledge system completion before terminal records are safe.
      return
    }
    DispatchQueue.main.async {
      guard let completion = Self.pendingCompletions.removeValue(forKey: session.configuration.identifier ?? "") else { return }
      completion()
    }
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    eventSink = events
    flushPendingEvents()
    inboxLock.lock()
    let persisted = terminalInbox
    inboxLock.unlock()
    for event in persisted { events(event) }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }

  private func metadata(for task: URLSessionTask) -> [String: Any]? {
    guard let description = task.taskDescription,
          let data = description.data(using: .utf8),
          let metadata = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          metadata["version"] as? Int == 2,
          let generation = Self.canonicalGeneration(metadata["generation"]) else { return nil }
    var enriched = metadata
    enriched["generation"] = generation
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

  private func emit(_ original: [String: Any]) {
    var event = original
    let terminal = ["completed", "failed", "cancelled"].contains(event["kind"] as? String ?? "")
    if terminal {
      inboxLock.lock()
      if let identifier = event["taskIdentifier"] as? Int,
         terminalTasks.contains(identifier) {
        inboxLock.unlock(); return
      }
      event["eventId"] = "bge2_" + UUID().uuidString.lowercased()
      terminalInbox.append(event)
      do {
        // Persist before notifying Dart or releasing the system completion.
        try persistInbox()
        if let identifier = event["taskIdentifier"] as? Int { terminalTasks.insert(identifier) }
      } catch {
        // Retain the undelivered result in memory and retry persistence at the
        // system completion barrier. Never remove the staged artifact.
        inboxLock.unlock()
        // Preserve the staged file; a failed inbox write must not pretend the
        // coordinator has durably consumed this terminal result.
        return
      }
      inboxLock.unlock()
    }
    let delivered = event
    DispatchQueue.main.async {
      guard let eventSink = self.eventSink else {
        if !terminal { Self.pendingEvents.append(delivered) }
        return
      }
      eventSink(delivered)
    }
  }

  private func flushPendingEvents() {
    guard !Self.pendingEvents.isEmpty else { return }
    let events = Self.pendingEvents
    Self.pendingEvents.removeAll()
    guard let eventSink else { Self.pendingEvents = events; return }
    for event in events { eventSink(event) }
  }
}
