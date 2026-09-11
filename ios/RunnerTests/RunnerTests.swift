import Flutter
import UIKit
import XCTest

class RunnerTests: XCTestCase {

  func testAppDeclaresOnlyAudioBackgroundMode() {
    XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String], ["audio"])
  }

  func testAppUsesFlutterVersionMetadata() {
    let info = Bundle.main.infoDictionary!
    XCTAssertEqual(info["CFBundleDisplayName"] as? String, "BakaMusic")
    XCTAssertNotNil(info["CFBundleShortVersionString"] as? String)
    XCTAssertNotNil(info["CFBundleVersion"] as? String)
  }

}
