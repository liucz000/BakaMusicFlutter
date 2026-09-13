import Flutter
import UIKit

final class SharePlugin: NSObject, FlutterPlugin, UIAdaptivePresentationControllerDelegate {
  private let registrar: FlutterPluginRegistrar
  private var pendingResult: FlutterResult?

  private init(registrar: FlutterPluginRegistrar) {
    self.registrar = registrar
    super.init()
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let instance = SharePlugin(registrar: registrar)
    let channel = FlutterMethodChannel(name: "cc.baka.music/share", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "shareText" else {
      result(FlutterMethodNotImplemented)
      return
    }
    guard pendingResult == nil else {
      result(FlutterError(code: "busy", message: "分享面板仍在显示", details: nil))
      return
    }
    guard let args = call.arguments as? [String: Any], let message = args["message"] as? String, !message.isEmpty,
      let presenter = registrar.viewController(), presenter.viewIfLoaded?.window != nil,
      presenter.presentedViewController == nil else {
      result(false)
      return
    }
    pendingResult = result
    let activity = UIActivityViewController(activityItems: [message], applicationActivities: nil)
    activity.title = args["title"] as? String
    if let popover = activity.popoverPresentationController {
      popover.sourceView = presenter.view
      popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
      popover.permittedArrowDirections = []
    }
    activity.completionWithItemsHandler = { [weak self] _, _, _, _ in
      self?.finish(true)
    }
    activity.presentationController?.delegate = self
    presenter.present(activity, animated: true)
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    finish(true)
  }

  private func finish(_ value: Any) {
    let result = pendingResult
    pendingResult = nil
    result?(value)
  }
}
