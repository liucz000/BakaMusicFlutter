import Foundation

/// Native-only bookmarks. Dart/Rust receive opaque references and verified paths.
/// Security scopes live with the library owner, including AVPlayer/PCM reads.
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
  private var active: [String: URL] = [:]
  private var loaded = false
  private let limit = 32

  init(store: URL = FileManager.default.urls(for: .applicationSupportDirectory,
      in: .userDomainMask)[0].appendingPathComponent("music-directory-grants.json"),
      startAccess: @escaping (URL) -> Bool = { $0.startAccessingSecurityScopedResource() },
      stopAccess: @escaping (URL) -> Void = { $0.stopAccessingSecurityScopedResource() }) {
    self.store = store
    self.startAccess = startAccess
    self.stopAccess = stopAccess
  }

  deinit { for url in active.values { stopAccess(url) } }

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
  /// Removing a bookmark prevents future access but must not revoke a scope
  /// already serving an installed AVPlayer source or a native Range request.
  func retainOnly(_ ids: Set<String>) throws {
    try load()
    let previous = grants
    grants = grants.filter { ids.contains($0.key) }
    guard grants.count != previous.count else { return }
    do { try save() } catch { grants = previous; throw error }
  }

  func forget(_ id: String) throws {
    try load()
    guard let previous = grants.removeValue(forKey: id) else { return }
    do { try save() } catch { grants[id] = previous; throw error }
  }

  func select(_ url: URL) throws -> [String: Any] {
    try load()
    guard url.isFileURL, startAccess(url) else { throw failure() }
    var retained = false
    defer { if !retained { stopAccess(url) } }
    let canonical = url.resolvingSymlinksInPath().standardizedFileURL
    guard readableDirectory(canonical) else { throw failure() }
    let existing = grants.values.first(where: { $0.path == canonical.path })
    guard existing != nil || (grants.count < limit && active.count < limit) else { throw failure() }
    let id = existing?.id ?? UUID().uuidString
    let entry = Grant(id: id, path: canonical.path,
      bookmark: try url.bookmarkData(options: .minimalBookmark,
        includingResourceValuesForKeys: nil, relativeTo: nil))
    grants[id] = entry
    do { try save() } catch {
      grants[id] = existing
      throw error
    }
    // Do not interrupt a scope currently used by a scanner/player.
    if active[id] == nil { active[id] = url; retained = true }
    return response(entry, availability: "available", directory: canonical.path)
  }

  func restore(_ id: String) throws -> [String: Any] {
    try load()
    guard let entry = grants[id] else {
      return ["id": id, "availability": "permissionRequired"]
    }
    if let url = active[id] {
      let canonical = url.resolvingSymlinksInPath().standardizedFileURL
      return response(entry, availability: canonical.path == entry.path && readableDirectory(canonical)
        ? "available" : "offline", directory: canonical.path)
    }
    // Forgotten grants may still own scopes for in-flight native consumers.
    // Do not grow beyond the same process-wide cap when an offline grant returns.
    guard active.count < limit else { return response(entry, availability: "offline") }
    var stale = false
    guard let url = try? URL(resolvingBookmarkData: entry.bookmark,
      options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale),
      url.isFileURL, startAccess(url) else {
      return response(entry, availability: "permissionRequired")
    }
    var retained = false
    defer { if !retained { stopAccess(url) } }
    let canonical = url.resolvingSymlinksInPath().standardizedFileURL
    // Existing native asset locators are absolute: a moved root cannot
    // silently retarget a persisted index. Explicit selection/rescan is needed.
    guard canonical.path == entry.path, readableDirectory(canonical) else {
      return response(entry, availability: "offline")
    }
    if stale {
      var refreshed = entry
      refreshed.bookmark = try url.bookmarkData(options: .minimalBookmark,
        includingResourceValuesForKeys: nil, relativeTo: nil)
      grants[id] = refreshed
      do { try save() } catch { grants[id] = entry; throw error }
    }
    active[id] = url
    retained = true
    return response(entry, availability: "available", directory: canonical.path)
  }

  private func response(_ entry: Grant, availability: String, directory: String? = nil) -> [String: Any] {
    var result: [String: Any] = ["id": entry.id, "availability": availability]
    if availability == "available", let directory {
      result["directory"] = directory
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
