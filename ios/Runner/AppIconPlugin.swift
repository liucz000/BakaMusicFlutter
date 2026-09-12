import Flutter
import ImageIO
import UIKit

/// Exports only the selected, normalized PNG to Files. The user adds it with
/// Shortcuts > Open App > Add to Home Screen; package icons stay unchanged.
final class AppIconPlugin: NSObject, FlutterPlugin, UIDocumentPickerDelegate,
  UIAdaptivePresentationControllerDelegate {
  private let registrar: FlutterPluginRegistrar
  private var pendingResult: FlutterResult?
  private var exportURL: URL?

  private init(registrar: FlutterPluginRegistrar) {
    self.registrar = registrar
    super.init()
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let instance = AppIconPlugin(registrar: registrar)
    let channel = FlutterMethodChannel(name: "cc.baka.music/app_icon", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "exportIcon" else {
      result(FlutterMethodNotImplemented)
      return
    }
    guard pendingResult == nil else {
      result(FlutterError(code: "app_icon_busy", message: "An icon export is active", details: nil))
      return
    }
    guard let arguments = call.arguments as? [String: Any],
      let png = arguments["png"] as? FlutterStandardTypedData,
      !png.data.isEmpty, png.data.count <= 2 * 1024 * 1024,
      png.data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
      let source = CGImageSourceCreateWithData(png.data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = properties[kCGImagePropertyPixelWidth] as? Int,
      let height = properties[kCGImagePropertyPixelHeight] as? Int,
      (1...2048).contains(width), (1...2048).contains(height),
      CGImageSourceCreateImageAtIndex(source, 0, nil) != nil
    else {
      result(FlutterError(code: "app_icon_image", message: "Invalid icon image", details: nil))
      return
    }
    // Resolve at call time: an implicit engine can register before its scene's
    // FlutterViewController has attached. No keyWindow/single-scene assumption.
    guard let presenter = registrar.viewController(),
      presenter.viewIfLoaded?.window != nil,
      presenter.presentedViewController == nil
    else {
      result(FlutterError(code: "app_icon_presenter", message: "Try exporting again", details: nil))
      return
    }
    do {
      let folder = FileManager.default.temporaryDirectory.appendingPathComponent("baka-icon-export", isDirectory: true)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let url = folder.appendingPathComponent("BakaMusic-Icon.png")
      try png.data.write(to: url, options: .atomic)
      exportURL = url
      pendingResult = result
      let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
      picker.delegate = self
      picker.modalPresentationStyle = .formSheet
      picker.presentationController?.delegate = self
      presenter.present(picker, animated: true)
    } catch {
      result(FlutterError(code: "app_icon_export", message: "Icon export failed", details: nil))
    }
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    finish(urls.isEmpty ? "cancelled" : "saved")
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finish("cancelled")
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    finish("cancelled")
  }

  private func finish(_ status: String) {
    let result = pendingResult
    pendingResult = nil
    if let url = exportURL {
      // Only our temporary source; never delete the user's exported file.
      try? FileManager.default.removeItem(at: url)
    }
    exportURL = nil
    result?(status)
  }
}
