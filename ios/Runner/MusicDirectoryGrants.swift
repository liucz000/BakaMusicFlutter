import Foundation

/// Native-only bookmarks. Dart/Rust receive opaque references and verified paths.
/// Rust retains resolved NSURL capabilities and opens scopes for actual consumers.
final class MusicDirectoryGrants {
  private struct Grant: Codable {
    let id: String
    let path: String
    var bookmark: Data
  }
  private let startAccess: (URL) -> Bool
  private let stopAccess: (URL) -> Void
  private let store: URL
  private var grants: [String: Grant] = [:]
  private var published = Set<String>()
  private let publishScope: (String, String, URL) -> Bool
  private let forgetScope: (String) -> Void
  private var loaded = false
  private let limit = 256

  init(store: URL = FileManager.default.urls(for: .applicationSupportDirectory,
      in: .userDomainMask)[0].appendingPathComponent("music-directory-grants.json"),
      startAccess: @escaping (URL) -> Bool = { $0.startAccessingSecurityScopedResource() },
      stopAccess: @escaping (URL) -> Void = { $0.stopAccessingSecurityScopedResource() },
      publishScope: @escaping (String, String, URL) -> Bool = MusicDirectoryGrants.publish,
      forgetScope: @escaping (String) -> Void = MusicDirectoryGrants.forgetPublished) {
    self.store = store
    self.startAccess = startAccess
    self.stopAccess = stopAccess
    self.publishScope = publishScope
    self.forgetScope = forgetScope
  }

  deinit { for id in published { forgetScope(id) } }

  private static func publish(_ id: String, _ path: String, _ url: URL) -> Bool {
    let native = url as NSURL
    return withExtendedLifetime(native) {
      id.withCString { grant in path.withCString { directory in
        baka_directory_scope_register(grant, directory, Unmanaged.passUnretained(native).toOpaque()) == 1
      } }
    }
  }

  private static func forgetPublished(_ id: String) {
    id.withCString { baka_directory_scope_forget($0) }
  }

  private func publish(_ entry: Grant, _ url: URL, _ canonical: URL) throws {
    guard publishScope(entry.id, canonical.path, url) else { throw failure() }
    published.insert(entry.id)
  }

  private func load() throws {
    if loaded { return }
    if FileManager.default.fileExists(atPath: store.path) {
      let handle = try FileHandle(forReadingFrom: store)
      defer { try? handle.close() }
      let data = try handle.read(upToCount: 4 * 1024 * 1024 + 1) ?? Data()
      guard data.count <= 4 * 1024 * 1024 else { throw failure() }
      let entries = try JSONDecoder().decode([Grant].self, from: data)
      guard entries.count <= limit, Set(entries.map(\.id)).count == entries.count,
        entries.allSatisfy({ UUID(uuidString: $0.id) != nil }) else { throw failure() }
      for entry in entries { grants[entry.id] = entry }
    }
    loaded = true
  }

  private func save() throws {
    try FileManager.default.createDirectory(at: store.deletingLastPathComponent(),
      withIntermediateDirectories: true)
    let data = try JSONEncoder().encode(Array(grants.values))
    guard data.count <= 4 * 1024 * 1024 else { throw failure() }
    try data.write(to: store, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    var url = store
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try url.setResourceValues(values)
  }

  private func failure() -> NSError { NSError(domain: "MusicDirectoryGrants", code: 1) }

  /// Called only with a complete startup snapshot, before opening the picker.
  /// Removing a bookmark revokes future starts. Rust keeps scopes already held
  /// by scans, installed playback and in-flight Range responses until they end.
  func retainOnly(_ ids: Set<String>) throws {
    try load()
    let previous = grants
    grants = grants.filter { ids.contains($0.key) }
    guard grants.count != previous.count else { return }
    do { try save() } catch { grants = previous; throw error }
    for id in previous.keys where grants[id] == nil {
      forgetScope(id)
      published.remove(id)
    }
  }

  func forget(_ id: String) throws {
    try load()
    guard let previous = grants.removeValue(forKey: id) else { return }
    do { try save() } catch { grants[id] = previous; throw error }
    forgetScope(id)
    published.remove(id)
  }

  func select(_ url: URL, onStage: (String) -> Void = { _ in }) throws -> [String: Any] {
    onStage("load")
    try load()
    onStage("scope")
    guard url.isFileURL, startAccess(url) else { throw failure() }
    defer { stopAccess(url) }
    let canonical = url.resolvingSymlinksInPath().standardizedFileURL
    onStage("directory")
    guard readableDirectory(canonical) else { throw failure() }
    let existing = grants.values.first(where: { entry in
      // The original path is historical; another folder may now occupy it.
      // Only the OS-resolved bookmark can identify an existing selection.
      var stale = false
      return (try? URL(resolvingBookmarkData: entry.bookmark,
        options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale))?
        .resolvingSymlinksInPath().standardizedFileURL.path == canonical.path
    })
    guard existing != nil || grants.count < limit else { throw failure() }
    let id = existing?.id ?? UUID().uuidString
    onStage("bookmark")
    let entry = Grant(id: id, path: existing?.path ?? canonical.path,
      bookmark: try url.bookmarkData(options: .minimalBookmark,
        includingResourceValuesForKeys: nil, relativeTo: nil))
    grants[id] = entry
    onStage("persist")
    do { try save() } catch {
      grants[id] = existing
      throw error
    }
    onStage("publish")
    try publish(entry, url, canonical)
    return response(entry, availability: "available", directory: canonical.path)
  }

  func restore(_ id: String) throws -> [String: Any] {
    try load()
    guard let entry = grants[id] else {
      return ["id": id, "availability": "permissionRequired"]
    }
    var stale = false
    guard let url = try? URL(resolvingBookmarkData: entry.bookmark,
      options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale),
      url.isFileURL, startAccess(url) else {
      return response(entry, availability: "permissionRequired")
    }
    defer { stopAccess(url) }
    let canonical = url.resolvingSymlinksInPath().standardizedFileURL
    guard readableDirectory(canonical) else { return response(entry, availability: "offline") }
    if stale {
      var refreshed = entry
      refreshed.bookmark = try url.bookmarkData(options: .minimalBookmark,
        includingResourceValuesForKeys: nil, relativeTo: nil)
      grants[id] = refreshed
      do { try save() } catch { grants[id] = entry; throw error }
    }
    try publish(entry, url, canonical)
    return response(entry, availability: "available", directory: canonical.path)
  }

  private func response(_ entry: Grant, availability: String, directory: String? = nil) -> [String: Any] {
    var result: [String: Any] = ["id": entry.id, "availability": availability]
    if availability == "available", let directory {
      result["directory"] = directory
      result["previousDirectory"] = entry.path
      result["label"] = URL(fileURLWithPath: directory).lastPathComponent
    }
    return result
  }

  private func readableDirectory(_ url: URL) -> Bool {
    // Rust coordinates actual directory/media reads, including provider downloads.
    // Being ubiquitous is not itself an access failure. Residual placeholders or
    // provider I/O failures abort a rescan before missing-file reconciliation.
    guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey]),
      values.isDirectory == true else { return false }
    return FileManager.default.isReadableFile(atPath: url.path)
  }
}
