import Flutter
import Foundation
import UIKit
import UniformTypeIdentifiers

/// Bridges the user-facing Files picker. File parsing and validation stay in
/// Dart/Rust; this class owns only URL access and temporary export files.
final class DocumentsPlugin: NSObject, FlutterPlugin, UIDocumentPickerDelegate,
  UIAdaptivePresentationControllerDelegate {
  private enum Operation {
    case export
    case backup
    case plugins
  }

  private let registrar: FlutterPluginRegistrar
  private var pendingResult: FlutterResult?
  private var operation: Operation?
  private var exportURL: URL?

  private init(registrar: FlutterPluginRegistrar) {
    self.registrar = registrar
    super.init()
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let instance = DocumentsPlugin(registrar: registrar)
    let channel = FlutterMethodChannel(
      name: "cc.baka.music/documents",
      binaryMessenger: registrar.messenger()
    )
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard pendingResult == nil else {
      result(FlutterError(code: "busy", message: "另一个文件选择器仍在显示", details: nil))
      return
    }
    switch call.method {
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
    case "pickBackup":
      beginImport(types: [.json, .plainText], multiple: false, operation: .backup, result: result)
    case "pickPlugin":
      beginImport(types: [.javaScript, .plainText, .data], multiple: true, operation: .plugins, result: result)
    default:
      result(FlutterMethodNotImplemented)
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
      pendingResult = result
      operation = .export
      let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
      picker.delegate = self
      picker.modalPresentationStyle = .formSheet
      picker.presentationController?.delegate = self
      presenter.present(picker, animated: true)
    } catch {
      result(FlutterError(code: "document_io", message: error.localizedDescription, details: nil))
    }
  }

  private func beginImport(types: [UTType], multiple: Bool, operation: Operation, result: @escaping FlutterResult) {
    guard let presenter = presenter() else {
      result(FlutterError(code: "document_presenter", message: "Try again", details: nil))
      return
    }
    pendingResult = result
    self.operation = operation
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
    picker.allowsMultipleSelection = multiple
    picker.delegate = self
    picker.modalPresentationStyle = .formSheet
    picker.presentationController?.delegate = self
    presenter.present(picker, animated: true)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    switch operation {
    case .export:
      finish(urls.isEmpty ? "cancelled" : "saved")
    case .backup:
      guard let url = urls.first else {
        finish(nil)
        return
      }
      finish(readBackup(url))
    case .plugins:
      finish(readPlugins(urls))
    case .none:
      finish(nil)
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finish(nil)
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    finish(nil)
  }

  private func readBackup(_ url: URL) -> [String: String]? {
    guard let data = readScoped(url), let payload = String(data: data, encoding: .utf8) else { return nil }
    return ["name": url.lastPathComponent, "payload": payload]
  }

  private func readPlugins(_ urls: [URL]) -> [[String: String]] {
    urls.map { url in
      do {
        let data = try readScopedLimited(url, limit: 5 * 1024 * 1024)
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

  private func finish(_ value: Any?) {
    let result = pendingResult
    pendingResult = nil
    operation = nil
    if let url = exportURL { try? FileManager.default.removeItem(at: url) }
    exportURL = nil
    result?(value)
  }

  private func presenter() -> UIViewController? {
    guard let viewController = registrar.viewController(), viewController.viewIfLoaded?.window != nil,
      viewController.presentedViewController == nil else { return nil }
    return viewController
  }

  private func sanitizedName(_ name: String) -> String {
    let value = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? "BakaMusicBackup.json"
    return value.isEmpty ? "BakaMusicBackup.json" : value
  }
}
