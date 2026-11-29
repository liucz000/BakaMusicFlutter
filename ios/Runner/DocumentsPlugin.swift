import Flutter
import Foundation
import UIKit
import UniformTypeIdentifiers

/// Sandbox file operations only; Rust owns library identity and old-batch repair.
/// A size bucket avoids comparing unrelated files. contentsEqual streams through
/// Foundation rather than loading whole audio files into memory.
final class MusicCopyFiles {
  private var files = [Int64: [URL]]()

  init(root: URL) throws {
    var failure: Error?
    guard let entries = FileManager.default.enumerator(at: root,
      includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
      options: [], errorHandler: { _, error in failure = error; return false }) else {
      throw NSError(domain: "MusicCopy", code: 2)
    }
    for case let url as URL in entries {
      let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
      if values.isSymbolicLink == true { entries.skipDescendants(); continue }
      if values.isRegularFile == true { try insert(url) }
    }
    if let failure { throw failure }
  }

  private func size(_ url: URL) throws -> Int64 {
    let values = try url.resourceValues(forKeys: [.fileSizeKey])
    guard let size = values.fileSize else { throw NSError(domain: "MusicCopy", code: 3) }
    return Int64(size)
  }

  func contains(_ url: URL) throws -> Bool {
    let candidates = files[try size(url)] ?? []
    return candidates.contains {
      FileManager.default.contentsEqual(atPath: $0.path, andPath: url.path)
    }
  }

  func insert(_ url: URL) throws {
    files[try size(url), default: []].append(url)
  }
}

/// Main-thread request ownership. UIKit dismissal is not cancellation once a
/// selection has been accepted and its asynchronous work owns the result.
final class DocumentPickerRequest {
  private var controller: AnyObject?
  private var result: ((Any?) -> Void)?
  private(set) var isProcessing = false
  var isPending: Bool { result != nil }

  @discardableResult
  func begin(_ controller: AnyObject, result: @escaping (Any?) -> Void) -> Bool {
    guard !isPending else { return false }
    self.controller = controller
    self.result = result
    isProcessing = false
    return true
  }

  func matches(_ controller: AnyObject) -> Bool {
    isPending && self.controller === controller
  }

  func select(_ controller: AnyObject) -> Bool {
    guard matches(controller), !isProcessing else { return false }
    isProcessing = true
    return true
  }

  @discardableResult
  func cancel(_ controller: AnyObject) -> Bool {
    guard matches(controller), !isProcessing else { return false }
    return complete(controller, value: nil)
  }

  @discardableResult
  func complete(_ controller: AnyObject, value: Any?) -> Bool {
    guard matches(controller) else { return false }
    let callback = result
    self.controller = nil
    result = nil
    isProcessing = false
    callback?(value)
    return true
  }
}

/// Bridges the user-facing Files picker. File parsing and validation stay in
/// Dart/Rust; this class owns only URL access and temporary export files.
final class DocumentsPlugin: NSObject, FlutterPlugin, UIDocumentPickerDelegate,
  UIAdaptivePresentationControllerDelegate, FlutterStreamHandler {
  private static weak var shared: DocumentsPlugin?
  private static var pendingExternalFiles = [[String: Any]]()
  private enum Operation {
    case export
    case backup
    case plugins
    case musicDirectory
    case musicCopy
  }

  private let musicGrants = MusicDirectoryGrants()
  private let musicQueue = DispatchQueue(label: "cc.baka.music.directory-grants", qos: .utility)
  private let registrar: FlutterPluginRegistrar
  private let pickerRequest = DocumentPickerRequest()
  private var musicRequest: Int?
  private var diagnostics: (([String: Any]) -> Void)?
  private var operation: Operation?
  private var exportURL: URL?
  private var eventSink: FlutterEventSink?

  private init(registrar: FlutterPluginRegistrar) {
    self.registrar = registrar
    super.init()
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let instance = DocumentsPlugin(registrar: registrar)
    shared = instance
    let channel = FlutterMethodChannel(
      name: "cc.baka.music/documents",
      binaryMessenger: registrar.messenger()
    )
    registrar.addMethodCallDelegate(instance, channel: channel)
    instance.diagnostics = { channel.invokeMethod("musicDirectoryEvent", arguments: $0) }
    let events = FlutterEventChannel(
      name: "cc.baka.music/documents/events",
      binaryMessenger: registrar.messenger()
    )
    events.setStreamHandler(instance)
    instance.flushPendingExternalFiles()
  }

  /// Called by SceneDelegate for both cold-launch and already-running scenes.
  /// Copying is done while the system security scope is valid.
  static func enqueueExternalURLs(_ urls: [URL]) {
    let files = urls.compactMap(copyExternalFile)
    guard !files.isEmpty else { return }
    if let instance = shared {
      instance.emitExternalFiles(files)
    } else {
      pendingExternalFiles.append(contentsOf: files)
    }
  }

  private static func copyExternalFile(_ url: URL) -> [String: Any]? {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    do {
      let data = try Data(contentsOf: url, options: [.mappedIfSafe])
      guard data.count <= 20 * 1024 * 1024 else { return nil }
      let inbox = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Inbox", isDirectory: true)
      try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
      let name = url.lastPathComponent.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? "document"
      let destination = inbox.appendingPathComponent(UUID().uuidString + "-" + (name.isEmpty ? "document" : name))
      try data.write(to: destination, options: .atomic)
      return ["name": name, "path": destination.path]
    } catch {
      return ["name": url.lastPathComponent, "error": error.localizedDescription]
    }
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard !pickerRequest.isPending else {
      result(FlutterError(code: "busy", message: "另一个文件选择器仍在显示", details: nil))
      return
    }
    switch call.method {
    case "retainMusicDirectories":
      guard let args = call.arguments as? [String: Any], let ids = args["ids"] as? [String],
        ids.count <= 256, ids.allSatisfy({ UUID(uuidString: $0) != nil }) else {
        result(FlutterError(code: "invalid_argument", message: "Invalid directory references", details: nil))
        return
      }
      musicWork(result: result) {
        try self.musicGrants.retainOnly(Set(ids))
        return [:]
      }
    case "forgetMusicDirectory":
      guard let args = call.arguments as? [String: Any], let id = args["id"] as? String,
        UUID(uuidString: id) != nil else {
        result(FlutterError(code: "invalid_argument", message: "Invalid directory reference", details: nil))
        return
      }
      musicWork(result: result) {
        try self.musicGrants.forget(id)
        return [:]
      }
    case "restoreMusicDirectory":
      guard let args = call.arguments as? [String: Any], let id = args["id"] as? String,
        UUID(uuidString: id) != nil else {
        result(FlutterError(code: "invalid_argument", message: "Invalid directory reference", details: nil))
        return
      }
      musicWork(result: result) { try self.musicGrants.restore(id) }
    case "pickMusicCopies":
      beginImport(types: [.audio], multiple: true, operation: .musicCopy, result: result)
    case "musicCopiesDirectory":
      musicWork(result: result) { try self.musicCopiesDirectory() }
    case "pickMusicDirectory":
      musicRequest = (call.arguments as? [String: Any])?["request"] as? Int
      beginImport(types: [.folder], multiple: false, operation: .musicDirectory, result: result)
    case "downloadStorageInfo":
      let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
      result(["music": documents.path, "sdk": 30])
    case "pickDownloadDirectory":
      let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
      result(documents.path)
    case "saveBackup", "saveBytes":
      guard let args = call.arguments as? [String: Any] else {
        result(FlutterError(code: "document_io", message: "Missing export arguments", details: nil))
        return
      }
      let name = sanitizedName(args["fileName"] as? String ?? "BakaMusicBackup.json")
      let data: Data
      if call.method == "saveBytes" {
        guard let typed = args["bytes"] as? FlutterStandardTypedData else {
          result(FlutterError(code: "document_io", message: "Missing binary data", details: nil))
          return
        }
        data = typed.data
      } else {
        data = (args["payload"] as? String ?? "").data(using: .utf8) ?? Data()
      }
      beginExport(data: data, fileName: name, result: result)
    case "saveFile":
      guard let args = call.arguments as? [String: Any],
        let source = args["path"] as? String,
        let sourceURL = containedReadableFile(at: source) else {
        result(FlutterError(code: "document_scope", message: "File is outside the app sandbox", details: nil))
        return
      }
      let name = sanitizedName(args["fileName"] as? String ?? sourceURL.lastPathComponent)
      beginExportFile(sourceURL: sourceURL, fileName: name, result: result)
    case "pickBackup":
      beginImport(types: [.json, .plainText], multiple: false, operation: .backup, result: result)
    case "pickPlugin":
      beginImport(types: [.javaScript, .plainText, .data], multiple: true, operation: .plugins, result: result)
    case "cleanupInbox":
      result(cleanupInbox())
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func musicWork(result: @escaping FlutterResult, operation: @escaping () throws -> [String: Any]) {
    musicQueue.async {
      let value: Any
      do { value = try operation() } catch {
        value = FlutterError(code: "music_directory_access", message: "Directory access unavailable", details: nil)
      }
      DispatchQueue.main.async { result(value) }
    }
  }

  private func beginExport(data: Data, fileName: String, result: @escaping FlutterResult) {
    guard let presenter = presenter() else {
      result(FlutterError(code: "document_presenter", message: "Try again", details: nil))
      return
    }
    do {
      let folder = FileManager.default.temporaryDirectory.appendingPathComponent("baka-document-export", isDirectory: true)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let url = folder.appendingPathComponent(fileName)
      try data.write(to: url, options: .atomic)
      exportURL = url
      let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
      present(picker, from: presenter, operation: .export, result: result)
    } catch {
      result(FlutterError(code: "document_io", message: error.localizedDescription, details: nil))
    }
  }

  private func beginImport(types: [UTType], multiple: Bool, operation: Operation, result: @escaping FlutterResult) {
    guard let presenter = presenter() else {
      musicRequest = nil
      result(FlutterError(code: "document_presenter", message: "Try again", details: nil))
      return
    }
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: operation != .musicDirectory)
    picker.allowsMultipleSelection = multiple
    present(picker, from: presenter, operation: operation, result: result)
  }

  private func beginExportFile(sourceURL: URL, fileName: String, result: @escaping FlutterResult) {
    guard let presenter = presenter() else {
      result(FlutterError(code: "document_presenter", message: "Try again", details: nil))
      return
    }
    do {
      let folder = FileManager.default.temporaryDirectory.appendingPathComponent("baka-document-export", isDirectory: true)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let url = folder.appendingPathComponent(fileName)
      try? FileManager.default.removeItem(at: url)
      try FileManager.default.copyItem(at: sourceURL, to: url)
      exportURL = url
      let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
      present(picker, from: presenter, operation: .export, result: result)
    } catch {
      result(FlutterError(code: "document_io", message: error.localizedDescription, details: nil))
    }
  }

  private func containedReadableFile(at path: String) -> URL? {
    let candidate = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
    let roots = [
      FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0],
      FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0],
    ].map { $0.resolvingSymlinksInPath().standardizedFileURL }
    guard roots.contains(where: { root in
      candidate.path == root.path || candidate.path.hasPrefix(root.path + "/")
    }) else { return nil }
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
      return nil
    }
    return candidate
  }

  private func present(_ picker: UIDocumentPickerViewController, from presenter: UIViewController,
      operation: Operation, result: @escaping FlutterResult) {
    self.operation = operation
    if operation != .musicDirectory { musicRequest = nil }
    pickerRequest.begin(picker) { [weak self] value in
      self?.operation = nil
      self?.musicRequest = nil
      if let url = self?.exportURL { try? FileManager.default.removeItem(at: url) }
      self?.exportURL = nil
      result(value)
    }
    picker.delegate = self
    picker.modalPresentationStyle = .formSheet
    picker.presentationController?.delegate = self
    presenter.present(picker, animated: true)
    // Presentation can create the presentation controller lazily.
    picker.presentationController?.delegate = self
    trace("presented")
  }

  private func trace(_ stage: String, request: Int? = nil, fields: [String: Any] = [:]) {
    guard let id = request ?? musicRequest else { return }
    var event = fields
    event["request"] = id
    event["stage"] = stage
    diagnostics?(event)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard pickerRequest.matches(controller) else { return }
    guard pickerRequest.select(controller) else { trace("duplicate_selection"); return }
    trace("selected", fields: ["count": urls.count])
    switch operation {
    case .export:
      pickerRequest.complete(controller, value: urls.isEmpty ? "cancelled" : "saved")
    case .backup:
      pickerRequest.complete(controller, value: urls.first.flatMap(readBackup))
    case .plugins:
      pickerRequest.complete(controller, value: readPlugins(urls))
    case .musicCopy:
      guard !urls.isEmpty else {
        pickerRequest.complete(controller, value: nil)
        return
      }
      musicQueue.async {
        let value: Any
        do {
          value = try self.copyMusicFiles(urls)
        } catch {
          value = FlutterError(code: "music_copy_failed",
            message: "Unable to copy music. Check available storage and try again.", details: nil)
        }
        DispatchQueue.main.async {
          self.pickerRequest.complete(controller, value: value)
        }
      }
    case .musicDirectory:
      guard urls.count == 1, let url = urls.first else {
        trace("invalid_selection")
        pickerRequest.complete(controller, value: FlutterError(code: "music_directory_selection",
          message: "No directory was returned. Please select a folder again.", details: nil))
        return
      }
      selectMusicDirectory(url, controller: controller)
    case .none:
      pickerRequest.complete(controller, value: nil)
    }
  }

  private func musicCopiesDirectory() throws -> [String: Any] {
    let support = FileManager.default.urls(for: .applicationSupportDirectory,
      in: .userDomainMask)[0]
    let root = support.appendingPathComponent("ImportedMusic", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let key = "musicCopies.previousDirectory.v1"
    let previous = UserDefaults.standard.string(forKey: key)
    // Bootstrap old indexes; Rust subsequently persists the authoritative root.
    var result: [String: Any] = ["directory": root.path]
    if let previous { result["previousDirectory"] = previous }
    if previous == nil { UserDefaults.standard.set(root.path, forKey: key) }
    return result
  }

  private func copyMusicFiles(_ urls: [URL]) throws -> [String: Any] {
    let info = try musicCopiesDirectory()
    let root = URL(fileURLWithPath: info["directory"] as! String, isDirectory: true)
    let batch = UUID().uuidString
    let copies = try MusicCopyFiles(root: root)
    var added = false
    // Stage outside the scanned root; publish the whole batch by rename only
    // after every coordinated copy succeeds. Never modify selected originals.
    let staging = root.deletingLastPathComponent()
      .appendingPathComponent("MusicImport-" + batch, isDirectory: true)
    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: staging) }
    for (index, url) in urls.enumerated() {
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      let destination = staging.appendingPathComponent(String(index), isDirectory: true)
      try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
      var coordinationError: NSError?
      var copyError: Error?
      NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readable in
        do {
          let values = try readable.resourceValues(forKeys: [.isRegularFileKey])
          guard values.isRegularFile == true else {
            throw NSError(domain: "MusicCopy", code: 1)
          }
          let target = destination.appendingPathComponent(readable.lastPathComponent)
          try FileManager.default.copyItem(at: readable, to: target)
          // Compare only sandbox copies. Same names do not imply same audio;
          // different names and old UUID batches may contain identical bytes.
          if try copies.contains(target) {
            try FileManager.default.removeItem(at: target)
            return
          }
          try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: target.path)
          try copies.insert(target)
          added = true
        } catch { copyError = error }
      }
      if let error = coordinationError { throw error }
      if let error = copyError { throw error }
    }
    if added {
      try FileManager.default.moveItem(at: staging,
        to: root.appendingPathComponent(batch, isDirectory: true))
    }
    return info
  }

  private func selectMusicDirectory(_ url: URL, controller: UIDocumentPickerViewController) {
    let request = musicRequest
    trace("grant_started")
    musicQueue.async {
      var stage = "load"
      let value: Any
      do {
        value = try self.musicGrants.select(url, onStage: { step in
          stage = step
          DispatchQueue.main.async {
            self.trace("grant_step", request: request, fields: ["step": step])
          }
        })
      } catch {
        let native = error as NSError
        // Never forward localizedDescription/userInfo: providers include paths.
        let domain = [NSCocoaErrorDomain, NSPOSIXErrorDomain, NSURLErrorDomain,
          "MusicDirectoryGrants"].contains(native.domain) ? native.domain : "other"
        value = FlutterError(code: "music_directory_access", message: "Directory access unavailable",
          details: ["stage": stage, "nativeDomain": domain, "nativeCode": native.code])
      }
      DispatchQueue.main.async {
        self.trace(value is FlutterError ? "grant_failed" : "grant_ready", request: request)
        self.pickerRequest.complete(controller, value: value)
      }
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    guard pickerRequest.matches(controller) else { return }
    trace(pickerRequest.isProcessing ? "cancel_ignored" : "cancelled")
    pickerRequest.cancel(controller)
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    let controller = presentationController.presentedViewController
    guard pickerRequest.matches(controller) else { return }
    trace(pickerRequest.isProcessing ? "dismiss_ignored" : "dismissed")
    pickerRequest.cancel(controller)
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    eventSink = events
    flushPendingExternalFiles()
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }

  private func flushPendingExternalFiles() {
    guard !DocumentsPlugin.pendingExternalFiles.isEmpty else { return }
    let files = DocumentsPlugin.pendingExternalFiles
    DocumentsPlugin.pendingExternalFiles.removeAll()
    emitExternalFiles(files)
  }

  private func emitExternalFiles(_ files: [[String: Any]]) {
    guard let eventSink else {
      DocumentsPlugin.pendingExternalFiles.append(contentsOf: files)
      return
    }
    for file in files { eventSink(file) }
  }

  private func cleanupInbox() -> Int {
    let inbox = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Inbox", isDirectory: true)
    let cutoff = Date().addingTimeInterval(-7 * 24 * 60 * 60)
    guard let entries = try? FileManager.default.contentsOfDirectory(
      at: inbox,
      includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
      options: [.skipsHiddenFiles]
    ) else { return 0 }
    var removed = 0
    for url in entries {
      guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
        values.isRegularFile == true,
        let modified = values.contentModificationDate,
        modified < cutoff else { continue }
      if (try? FileManager.default.removeItem(at: url)) != nil { removed += 1 }
    }
    return removed
  }

  private func readBackup(_ url: URL) -> [String: String]? {
    guard let data = readScoped(url), let payload = String(data: data, encoding: .utf8) else { return nil }
    return ["name": url.lastPathComponent, "payload": payload]
  }

  private func readPlugins(_ urls: [URL]) -> [[String: String]] {
    urls.map { url in
      do {
        let data = try readScopedLimited(url, limit: 10 * 1024 * 1024)
        guard let payload = String(data: data, encoding: .utf8) else {
          throw NSError(domain: "DocumentsPlugin", code: 1, userInfo: [NSLocalizedDescriptionKey: "文件不是有效 UTF-8 文本"])
        }
        return ["name": url.lastPathComponent, "payload": payload]
      } catch {
        return ["name": url.lastPathComponent, "error": error.localizedDescription]
      }
    }
  }

  private func readScoped(_ url: URL) -> Data? {
    try? readScopedLimited(url, limit: 20 * 1024 * 1024)
  }

  private func readScopedLimited(_ url: URL, limit: Int) throws -> Data {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var data = Data()
    while true {
      let chunk = try handle.read(upToCount: 64 * 1024) ?? Data()
      if chunk.isEmpty { break }
      data.append(chunk)
      if data.count > limit { throw NSError(domain: "DocumentsPlugin", code: 2, userInfo: [NSLocalizedDescriptionKey: "文件超过大小限制"]) }
    }
    return data
  }

  private func presenter() -> UIViewController? {
    guard let viewController = registrar.viewController, viewController.viewIfLoaded?.window != nil,
      viewController.presentedViewController == nil else { return nil }
    return viewController
  }

  private func sanitizedName(_ name: String) -> String {
    let value = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? "BakaMusicBackup.json"
    return value.isEmpty ? "BakaMusicBackup.json" : value
  }
}
