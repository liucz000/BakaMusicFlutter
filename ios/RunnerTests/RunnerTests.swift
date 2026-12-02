import Flutter
import UIKit
import XCTest
import Darwin
import AVFAudio
import CoreMedia
import just_audio
@testable import Runner

class RunnerTests: XCTestCase {

  func testBackgroundGenerationRequiresCanonicalU64Text() {
    XCTAssertEqual(BackgroundDownloadPlugin.canonicalGeneration("18446744073709551615"), "18446744073709551615")
    XCTAssertEqual(BackgroundDownloadPlugin.canonicalGeneration("0"), "0")
    for value in [NSNumber(value: 7), "", "01", "-1", "1.0", "18446744073709551616"] as [Any] {
      XCTAssertNil(BackgroundDownloadPlugin.canonicalGeneration(value))
    }
  }

  func testMusicCopiesReuseBytesAcrossBatchesAndNamesWithoutMergingDifferentAudio() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let staging = root.appendingPathExtension("staging")
    defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: staging) }
    let old = root.appendingPathComponent("old-batch/0", isDirectory: true)
    try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
    let original = old.appendingPathComponent("song.flac")
    let renamed = staging.appendingPathComponent("renamed.flac")
    let different = staging.appendingPathComponent("song.flac")
    try Data([1, 2, 3]).write(to: original)
    try Data([1, 2, 3]).write(to: renamed)
    try Data([3, 2, 1]).write(to: different)
    let copies = try MusicCopyFiles(root: root)
    XCTAssertTrue(try copies.contains(renamed))
    XCTAssertFalse(try copies.contains(different))
    try copies.insert(different)
    let sameBatch = staging.appendingPathComponent("again.flac")
    try Data([3, 2, 1]).write(to: sameBatch)
    XCTAssertTrue(try copies.contains(sameBatch))
    // A new picker rebuilds its index from retained files after source removal.
    XCTAssertTrue(try MusicCopyFiles(root: root).contains(renamed))
    XCTAssertEqual(try Data(contentsOf: original), Data([1, 2, 3]))
  }

  func testSelectedDirectorySurvivesDismissalAndCancellationUntilGrantCompletes() {
    let request = DocumentPickerRequest()
    let picker = NSObject()
    var results = [Any?]()
    XCTAssertTrue(request.begin(picker) { results.append($0) })
    XCTAssertTrue(request.select(picker))
    // Both delegate paths must preserve accepted asynchronous grant work.
    XCTAssertFalse(request.cancel(picker))
    XCTAssertFalse(request.cancel(picker))
    XCTAssertFalse(request.select(picker))
    XCTAssertTrue(request.isPending)
    XCTAssertTrue(request.isProcessing)
    XCTAssertTrue(results.isEmpty)
    XCTAssertFalse(request.begin(NSObject()) { _ in XCTFail("Busy request replaced") })
    XCTAssertTrue(request.complete(picker, value: ["id": "grant"]))
    XCTAssertEqual(results.count, 1)
    XCTAssertEqual((results[0] as? [String: String])?["id"], "grant")
    XCTAssertFalse(request.isPending)
    XCTAssertFalse(request.complete(picker, value: nil))
    XCTAssertEqual(results.count, 1)
  }

  func testCancelledPickerAndLateCallbacksCannotCancelOrCompleteItsReplacement() {
    let request = DocumentPickerRequest()
    let old = NSObject(), replacement = NSObject()
    var cancelled = 0, completed = 0
    XCTAssertTrue(request.begin(old) { value in
      XCTAssertNil(value)
      cancelled += 1
    })
    XCTAssertTrue(request.cancel(old))
    XCTAssertEqual(cancelled, 1)
    XCTAssertTrue(request.begin(replacement) { value in
      XCTAssertEqual(value as? String, "new-directory")
      completed += 1
    })
    XCTAssertFalse(request.select(old))
    XCTAssertFalse(request.cancel(old))
    XCTAssertFalse(request.complete(old, value: "old-directory"))
    XCTAssertTrue(request.matches(replacement))
    XCTAssertTrue(request.select(replacement))
    XCTAssertTrue(request.complete(replacement, value: "new-directory"))
    XCTAssertEqual(completed, 1)
  }

  func testDirectoryGrantFailureIsDeliveredOnceAfterDismissal() {
    let request = DocumentPickerRequest()
    let picker = NSObject()
    let failure = FlutterError(code: "music_directory_access", message: "Unavailable", details: nil)
    var delivered: FlutterError?
    var count = 0
    request.begin(picker) { value in delivered = value as? FlutterError; count += 1 }
    XCTAssertTrue(request.select(picker))
    XCTAssertFalse(request.cancel(picker))
    XCTAssertTrue(request.complete(picker, value: failure))
    XCTAssertTrue(delivered === failure)
    XCTAssertFalse(request.cancel(picker))
    XCTAssertFalse(request.complete(picker, value: failure))
    XCTAssertEqual(count, 1)
  }

  func testPickerCompletionCanBeginAnotherRequestWithoutOldCleanupClearingIt() {
    let request = DocumentPickerRequest()
    let old = NSObject(), next = NSObject()
    request.begin(old) { _ in
      XCTAssertTrue(request.begin(next) { _ in })
    }
    XCTAssertTrue(request.select(old))
    XCTAssertTrue(request.complete(old, value: "selected"))
    XCTAssertTrue(request.matches(next))
    XCTAssertFalse(request.cancel(old))
    XCTAssertTrue(request.cancel(next))
  }

  func testMusicDirectoryGrantDiagnosticsIdentifyStageWithoutProviderMessages() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    var stages = [String]()
    let owner = MusicDirectoryGrants(store: root.appendingPathComponent("grants.json"),
      startAccess: { _ in false }, stopAccess: { _ in XCTFail("No scope acquired") })
    XCTAssertThrowsError(try owner.select(root, onStage: { stages.append($0) }))
    XCTAssertEqual(stages, ["load", "scope"])
  }


  func testForgottenMusicBookmarkRevokesPublicationAfterTemporaryScopeCloses() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folder = root.appendingPathComponent("Music", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = root.appendingPathComponent("grants.json")
    var stops = 0
    var owner: MusicDirectoryGrants? = MusicDirectoryGrants(store: store,
      startAccess: { _ in true }, stopAccess: { _ in stops += 1 })
    let id = try XCTUnwrap(try XCTUnwrap(owner).select(folder)["id"] as? String)
    try XCTUnwrap(owner).forget(id)
    try XCTUnwrap(owner).forget(id) // Cleanup retries are idempotent.
    XCTAssertEqual(stops, 1) // Selection's temporary native scope is already closed.
    XCTAssertEqual(try XCTUnwrap(owner).restore(id)["availability"] as? String, "permissionRequired")
    let reopened = MusicDirectoryGrants(store: store,
      startAccess: { _ in XCTFail("Removed grant reopened"); return false }, stopAccess: { _ in })
    XCTAssertEqual(try reopened.restore(id)["availability"] as? String, "permissionRequired")
    owner = nil
    XCTAssertEqual(stops, 1)
    XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
  }

  func testStartupMusicReconciliationPreservesOnlyDatabaseReferences() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let owner = MusicDirectoryGrants(store: root.appendingPathComponent("grants.json"),
      startAccess: { _ in true }, stopAccess: { _ in })
    var ids = [String]()
    for name in ["Keep", "Orphan"] {
      let folder = root.appendingPathComponent(name, isDirectory: true)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      ids.append(try XCTUnwrap(try owner.select(folder)["id"] as? String))
    }
    try owner.retainOnly([ids[0]])
    XCTAssertEqual(try owner.restore(ids[0])["availability"] as? String, "available")
    XCTAssertEqual(try owner.restore(ids[1])["availability"] as? String, "permissionRequired")
    try owner.retainOnly([])
    XCTAssertEqual(try owner.restore(ids[0])["availability"] as? String, "permissionRequired")
    XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Orphan").path))
  }

  func testMusicCleanupFailurePreservesInMemoryAuthorization() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folder = root.appendingPathComponent("Music", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = root.appendingPathComponent("grants.json")
    let owner = MusicDirectoryGrants(store: store,
      startAccess: { _ in true }, stopAccess: { _ in })
    let id = try XCTUnwrap(try owner.select(folder)["id"] as? String)
    try FileManager.default.removeItem(at: store)
    try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
    XCTAssertThrowsError(try owner.forget(id))
    XCTAssertEqual(try owner.restore(id)["availability"] as? String, "available")
    XCTAssertThrowsError(try owner.retainOnly([]))
    XCTAssertEqual(try owner.restore(id)["availability"] as? String, "available")
  }

  func testMusicDirectorySelectionAndRestoreBalanceTemporaryScopes() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folder = root.appendingPathComponent("Original", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let media = folder.appendingPathComponent("sample.flac")
    try Data([1, 2, 3]).write(to: media)
    var starts = 0, stops = 0
    let store = root.appendingPathComponent("grants.json")
    var owner: MusicDirectoryGrants? = MusicDirectoryGrants(store: store,
      startAccess: { _ in starts += 1; return true }, stopAccess: { _ in stops += 1 })
    let first = try XCTUnwrap(owner).select(folder)
    let id = try XCTUnwrap(first["id"] as? String)
    XCTAssertEqual(first["availability"] as? String, "available")
    XCTAssertNil(first["bookmark"])
    XCTAssertEqual(try XCTUnwrap(owner).restore(id)["availability"] as? String, "available")
    XCTAssertEqual(try XCTUnwrap(owner).select(folder)["id"] as? String, id)
    XCTAssertEqual(starts, 3)
    XCTAssertEqual(stops, 3) // Only Rust consumers keep long-lived scopes.
    XCTAssertEqual(try Data(contentsOf: media), Data([1, 2, 3]))
    owner = nil
    XCTAssertEqual(stops, 3)
    let restored = MusicDirectoryGrants(store: store,
      startAccess: { _ in true }, stopAccess: { _ in })
    XCTAssertEqual(try restored.restore(id)["availability"] as? String, "available")
  }

  func testMovedMusicBookmarkReturnsOriginalIdentityAndNewPhysicalRoot() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let original = root.appendingPathComponent("Original", isDirectory: true)
    let moved = root.appendingPathComponent("Moved", isDirectory: true)
    try FileManager.default.createDirectory(at: original, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    var publications = [String]()
    let owner = MusicDirectoryGrants(store: root.appendingPathComponent("grants.json"),
      startAccess: { _ in true }, stopAccess: { _ in },
      publishScope: { _, path, _ in publications.append(path); return true }, forgetScope: { _ in })
    let initial = try owner.select(original)
    let id = try XCTUnwrap(initial["id"] as? String)
    try FileManager.default.moveItem(at: original, to: moved)
    let restored = try owner.restore(id)
    XCTAssertEqual(restored["availability"] as? String, "available")
    XCTAssertEqual(restored["directory"] as? String, moved.resolvingSymlinksInPath().path)
    XCTAssertEqual(restored["previousDirectory"] as? String, original.resolvingSymlinksInPath().path)
    XCTAssertEqual(try owner.select(moved)["id"] as? String, id)
    XCTAssertEqual(publications.last, moved.resolvingSymlinksInPath().path)
  }

  func testSavedMusicGrantsDoNotConsumeActiveReaderSlotsAndCleanupFollowsPersistence() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = root.appendingPathComponent("grants.json")
    var starts = 0, stops = 0
    var forgotten = Set<String>()
    let owner = MusicDirectoryGrants(store: store, startAccess: { _ in starts += 1; return true },
      stopAccess: { _ in stops += 1 }, publishScope: { _, _, _ in true },
      forgetScope: { forgotten.insert($0) })
    var ids = [String]()
    for index in 0..<40 {
      let folder = root.appendingPathComponent("Music\(index)", isDirectory: true)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      ids.append(try XCTUnwrap(try owner.select(folder)["id"] as? String))
    }
    XCTAssertEqual(starts, 40)
    XCTAssertEqual(stops, 40)
    try owner.forget(ids[0])
    XCTAssertEqual(forgotten, [ids[0]])
    try FileManager.default.removeItem(at: store)
    try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
    XCTAssertThrowsError(try owner.forget(ids[1]))
    XCTAssertEqual(forgotten, [ids[0]]) // Failed persistence never revokes Rust access.
    XCTAssertEqual(try owner.restore(ids[1])["availability"] as? String, "available")
    XCTAssertEqual(starts, stops)
  }

  func testUnknownMusicGrantDoesNotExposeOrAcquireAPath() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let owner = MusicDirectoryGrants(store: root.appendingPathComponent("grants.json"),
      startAccess: { _ in XCTFail("Unexpected scope acquisition"); return false }, stopAccess: { _ in })
    let result = try owner.restore(UUID().uuidString)
    XCTAssertEqual(result["availability"] as? String, "permissionRequired")
    XCTAssertNil(result["directory"])
    XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
  }

  func testCorruptMusicBookmarksAreNotSilentlyReplaced() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = root.appendingPathComponent("grants.json")
    let corrupt = Data("invalid-private-bookmark".utf8)
    try corrupt.write(to: store)
    let owner = MusicDirectoryGrants(store: store)
    XCTAssertThrowsError(try owner.restore(UUID().uuidString))
    XCTAssertEqual(try Data(contentsOf: store), corrupt)
  }

  func testNativeAudioFormatObservationsKeepLossyBitDepthUnknown() throws {
    func facts(format: AudioFormatID, bits: UInt32) throws -> [AnyHashable: Any] {
      var asbd = AudioStreamBasicDescription(
        mSampleRate: 48000, mFormatID: format,
        mFormatFlags: format == kAudioFormatLinearPCM
          ? kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked : 0,
        mBytesPerPacket: format == kAudioFormatLinearPCM ? 8 : 0,
        mFramesPerPacket: format == kAudioFormatLinearPCM ? 1 : 1024,
        mBytesPerFrame: format == kAudioFormatLinearPCM ? 8 : 0,
        mChannelsPerFrame: 2, mBitsPerChannel: bits, mReserved: 0)
      var description: CMAudioFormatDescription?
      XCTAssertEqual(CMAudioFormatDescriptionCreate(
        allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil,
        magicCookieSize: 0, magicCookie: nil, extensions: nil,
        formatDescriptionOut: &description), noErr)
      return BakaAudioDiagnostics.formatFacts([try XCTUnwrap(description)])
    }
    let pcm = try facts(format: kAudioFormatLinearPCM, bits: 32)
    XCTAssertEqual(pcm["inputMime"] as? String, "audio/raw")
    XCTAssertEqual((pcm["inputBits"] as? NSNumber)?.intValue, 32)
    XCTAssertEqual(pcm["inputPcmEncoding"] as? String, "float")
    let aac = try facts(format: kAudioFormatMPEG4AAC, bits: 0)
    XCTAssertEqual(aac["inputMime"] as? String, "audio/mp4a-latm")
    XCTAssertNil(aac["inputBits"])
    XCTAssertNil(aac["inputPcmEncoding"])
    XCTAssertTrue(BakaAudioDiagnostics.formatFacts([]).isEmpty)
  }

  func testNativeAudioFailureObservationsExcludeCredentialsAndReset() throws {
    let observer = BakaAudioDiagnostics()
    let error = NSError(domain: NSURLErrorDomain, code: -1004,
      userInfo: [NSLocalizedDescriptionKey: "private-token https://secret.invalid/song",
        NSURLErrorFailingURLStringErrorKey: "https://secret.invalid/song?token=private-token",
        NSUnderlyingErrorKey: NSError(domain: "fixture", code: 7)])
    observer.recordError(error)
    let snapshot = observer.snapshot(nil)
    let text = String(data: try JSONSerialization.data(withJSONObject: snapshot), encoding: .utf8)!
    XCTAssertTrue(text.contains("-1004"))
    XCTAssertFalse(text.contains("private-token"))
    XCTAssertFalse(text.contains("secret.invalid"))
    XCTAssertNil(snapshot["decoder"])
    XCTAssertNil(snapshot["sinkEncoding"])
    XCTAssertEqual((snapshot["outputVerified"] as? NSNumber)?.boolValue, false)
    observer.reset()
    XCTAssertNil(observer.snapshot(nil)["failure"])
  }

  func testAudioRouteOutputSnapshots() {
    let externalOutputs: [AVAudioSession.Port] = [.headphones, .bluetoothA2DP, .bluetoothHFP, .airPlay, .usbAudio, .HDMI]
    for output in externalOutputs {
      XCTAssertEqual(AudioRoutePlugin.event(previousOutputs: [output], currentOutputs: [.builtInSpeaker]),
        ["hadExternalOutput": true, "hasExternalOutput": false])
    }
    XCTAssertEqual(AudioRoutePlugin.event(previousOutputs: [.bluetoothA2DP], currentOutputs: [.airPlay]),
      ["hadExternalOutput": true, "hasExternalOutput": true])
    // Removing one output while an external output remains must not stop music.
    XCTAssertEqual(AudioRoutePlugin.event(previousOutputs: [.headphones, .usbAudio], currentOutputs: [.usbAudio]),
      ["hadExternalOutput": true, "hasExternalOutput": true])
    XCTAssertEqual(AudioRoutePlugin.event(previousOutputs: [.builtInReceiver], currentOutputs: [.builtInSpeaker]),
      ["hadExternalOutput": false, "hasExternalOutput": false])
    XCTAssertEqual(AudioRoutePlugin.event(previousOutputs: [.headphones], currentOutputs: []),
      ["hadExternalOutput": true, "hasExternalOutput": false])
  }

  // BEGIN GENERATED BAKA FFI SYMBOLS
  private let rustSymbols = [
    "baka_backup_codec",
    "baka_call",
    "baka_collection_order",
    "baka_desktop_lyric_clock",
    "baka_diagnostics",
    "baka_directory_scope_forget",
    "baka_directory_scope_register",
    "baka_download_coordinator",
    "baka_download_quality_order",
    "baka_download_state_transition",
    "baka_engine_free",
    "baka_engine_new",
    "baka_entity_storage_codec",
    "baka_ios_background_download_policy",
    "baka_ios_download_paths",
    "baka_last_error",
    "baka_lyric_background_motion",
    "baka_lyric_edge_blur",
    "baka_lyric_follow_current_line",
    "baka_lyric_follow_frame",
    "baka_lyric_follow_free",
    "baka_lyric_follow_new",
    "baka_lyric_follow_spring",
    "baka_lyric_glyph_plan",
    "baka_lyric_group_blur",
    "baka_lyric_group_opacity",
    "baka_lyric_interlude_frame",
    "baka_lyric_interlude_motion",
    "baka_lyric_line_alpha",
    "baka_lyric_line_scale",
    "baka_lyric_mask_alpha",
    "baka_lyric_masks",
    "baka_lyric_motion",
    "baka_lyric_non_dynamic",
    "baka_lyric_offset_position",
    "baka_lyric_secondary_alpha",
    "baka_lyric_spring",
    "baka_lyric_subline_motion",
    "baka_lyric_timeline",
    "baka_lyric_word_frames",
    "baka_plugin_catalog",
    "baka_prepare_download_directory",
    "baka_pv_audio_acquire",
    "baka_pv_audio_release",
    "baka_pv_frame",
    "baka_pv_free",
    "baka_pv_geometry",
    "baka_pv_new",
    "baka_pv_plan",
    "baka_pv_primary",
    "baka_reorder_plugins",
    "baka_restore_plugins",
    "baka_search_text",
    "baka_sleep_timer",
    "baka_string_free",
    "baka_visualization_free",
    "baka_visualization_new",
    "baka_visualization_reset",
    "baka_visualization_update",
    "baka_wallpaper",
    "baka_write_download_tags",
  ]
  // END GENERATED BAKA FFI SYMBOLS

  // Resolve dynamically, just like Dart. Direct C imports would themselves
  // root the symbols and could hide a missing Runner linker configuration.
  func testProductionRustSymbolsAreVisibleToProcessLookup() throws {
    let process = try XCTUnwrap(dlopen(nil, RTLD_NOW))
    defer { dlclose(process) }
    for symbol in rustSymbols {
      XCTAssertNotNil(dlsym(process, symbol), "Missing process symbol: \(symbol)")
    }
    for symbol in ["baka_lyric_scene_create", "baka_lyric_viewport_update", "baka_lyric_document_set"] {
      XCTAssertNil(dlsym(process, symbol), "Archived renderer linked: \(symbol)")
    }
  }

  func testRustQuickJSCallAndStringOwnership() throws {
    typealias EngineNew = @convention(c) (UnsafePointer<CChar>?) -> UnsafeMutableRawPointer?
    typealias EngineFree = @convention(c) (UnsafeMutableRawPointer?) -> Void
    typealias Call = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?
    typealias StringFree = @convention(c) (UnsafeMutablePointer<CChar>?) -> Void
    typealias LastError = @convention(c) () -> UnsafeMutablePointer<CChar>?
    let process = try XCTUnwrap(dlopen(nil, RTLD_NOW))
    defer { dlclose(process) }
    let create = unsafeBitCast(try XCTUnwrap(dlsym(process, "baka_engine_new")), to: EngineNew.self)
    let destroy = unsafeBitCast(try XCTUnwrap(dlsym(process, "baka_engine_free")), to: EngineFree.self)
    let call = unsafeBitCast(try XCTUnwrap(dlsym(process, "baka_call")), to: Call.self)
    let free = unsafeBitCast(try XCTUnwrap(dlsym(process, "baka_string_free")), to: StringFree.self)
    let lastError = unsafeBitCast(try XCTUnwrap(dlsym(process, "baka_last_error")), to: LastError.self)
    // No providers or network: exercise QuickJS objects, async jobs and UTF-8.
    let sources = #"{"probe":"module.exports={platform:'probe',echo:async value=>({text:value,n:42})}"}"#
    let engine = try XCTUnwrap(sources.withCString { create($0) })
    defer { destroy(engine) }
    let output = "probe".withCString { platform in
      "echo".withCString { entry in
        #"["歌词 / iOS"]"#.withCString { args in call(engine, platform, entry, args) }
      }
    }
    let string = try XCTUnwrap(output)
    defer { free(string) }
    let value = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(String(cString: string).utf8)) as? [String: Any])
    XCTAssertEqual(value["text"] as? String, "歌词 / iOS")
    XCTAssertEqual(value["n"] as? Int, 42)

    XCTAssertNil(create(nil))
    let error = try XCTUnwrap(lastError())
    XCTAssertFalse(String(cString: error).isEmpty)
    free(error)
    // A consumed thread-local error is empty and still owned by the caller.
    let consumed = try XCTUnwrap(lastError())
    XCTAssertEqual(String(cString: consumed), "")
    free(consumed)
  }

  func testRustDownloadStateTransitionJsonContract() throws {
    typealias Transition = @convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?
    typealias StringFree = @convention(c) (UnsafeMutablePointer<CChar>?) -> Void
    let process = try XCTUnwrap(dlopen(nil, RTLD_NOW))
    defer { dlclose(process) }
    let transition = unsafeBitCast(
      try XCTUnwrap(dlsym(process, "baka_download_state_transition")),
      to: Transition.self
    )
    let free = unsafeBitCast(try XCTUnwrap(dlsym(process, "baka_string_free")), to: StringFree.self)
    let input = #"{"phase":"queued","generation":"2","event":"start_resolve"}"#
    let output = input.withCString { transition($0) }
    let result = try XCTUnwrap(output)
    defer { free(result) }
    let value = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(String(cString: result).utf8)) as? [String: Any]
    )
    XCTAssertEqual(value["phase"] as? String, "resolving")
    XCTAssertEqual(value["generation"] as? String, "2")
    XCTAssertEqual(value["accepted"] as? Bool, true)
  }

  func testRustBackgroundDownloadSubmissionPolicy() throws {
    typealias Evaluate = @convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?
    typealias StringFree = @convention(c) (UnsafeMutablePointer<CChar>?) -> Void
    let process = try XCTUnwrap(dlopen(nil, RTLD_NOW))
    defer { dlclose(process) }
    let evaluate = unsafeBitCast(
      try XCTUnwrap(dlsym(process, "baka_ios_background_download_policy")), to: Evaluate.self
    )
    let free = unsafeBitCast(try XCTUnwrap(dlsym(process, "baka_string_free")), to: StringFree.self)
    for (input, eligible, reason) in [
      (#"{"url":"https://cdn.example.test/audio"}"#, true, "direct_https"),
      (#"{"url":"http://127.0.0.1:1234/audio"}"#, false, "local_endpoint"),
      (#"{"url":"https://cdn.example.test/audio","headers":{"Cookie":"fixture"}}"#, false, "request_headers")
    ] {
      let output = try XCTUnwrap(input.withCString { evaluate($0) })
      defer { free(output) }
      let value = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(String(cString: output).utf8)) as? [String: Any])
      XCTAssertEqual(value["eligible"] as? Bool, eligible)
      XCTAssertEqual(value["reason"] as? String, reason)
    }
  }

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
