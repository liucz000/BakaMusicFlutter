import Flutter
import Foundation
import Security

/// Stores small app credentials in the iOS Keychain. The service name is
/// stable across re-signing so exported settings can still be restored.
final class KeychainPlugin: NSObject, FlutterPlugin {
  private let service: String

  private init(service: String) {
    self.service = service
    super.init()
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let instance = KeychainPlugin(service: "cc.baka.music")
    let channel = FlutterMethodChannel(name: "cc.baka.music/keychain", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let args = call.arguments as? [String: Any],
      let key = args["key"] as? String,
      isValidKey(key) else {
      result(FlutterError(code: "keychain_key", message: "Invalid keychain key", details: nil))
      return
    }

    switch call.method {
    case "read":
      read(key: key, result: result)
    case "write":
      guard let value = args["value"] as? String else {
        result(FlutterError(code: "keychain_value", message: "Missing keychain value", details: nil))
        return
      }
      write(key: key, value: value, result: result)
    case "delete":
      delete(key: key, result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func baseQuery(_ key: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: key,
    ]
  }

  private func read(key: String, result: FlutterResult) {
    var query = baseQuery(key)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound {
      result(nil)
    } else if status != errSecSuccess {
      result(error(status))
    } else if let data = item as? Data, let value = String(data: data, encoding: .utf8) {
      result(value)
    } else {
      result(FlutterError(code: "keychain_data", message: "Invalid keychain data", details: nil))
    }
  }

  private func write(key: String, value: String, result: FlutterResult) {
    guard let data = value.data(using: .utf8), data.count <= 64 * 1024 else {
      result(FlutterError(code: "keychain_value", message: "Keychain value is too large", details: nil))
      return
    }
    let query = baseQuery(key)
    let attributes: [String: Any] = [
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    if status == errSecItemNotFound {
      var item = query
      item.merge(attributes) { _, new in new }
      status = SecItemAdd(item as CFDictionary, nil)
    }
    result(status == errSecSuccess ? true : error(status))
  }

  private func delete(key: String, result: FlutterResult) {
    let status = SecItemDelete(baseQuery(key) as CFDictionary)
    if status == errSecSuccess || status == errSecItemNotFound {
      result(true)
    } else {
      result(error(status))
    }
  }

  private func error(_ status: OSStatus) -> FlutterError {
    FlutterError(code: "keychain_\(status)", message: "Keychain operation failed", details: nil)
  }

  private func isValidKey(_ key: String) -> Bool {
    !key.isEmpty && key.utf8.count <= 256 && !key.contains("\0")
  }
}
