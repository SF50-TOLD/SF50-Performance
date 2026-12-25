import Foundation

@testable import AircraftPerformance

/// The data packages of invented aircraft in `Fixtures/`.
enum Fixtures {
  static let aircraft = ["commuter", "jet", "metric-twin", "trainer"]

  static func directory(_ name: String) throws -> URL {
    guard let resources = Bundle.module.resourceURL else {
      throw CocoaError(.fileNoSuchFile)
    }
    return resources.appending(path: name, directoryHint: .isDirectory)
  }

  static func package(_ name: String) throws -> PerformancePackage {
    try PerformancePackage(directory: directory(name))
  }

  /// A fixture's manifest, with every occurrence of a declaration replaced.
  static func manifest(_ name: String, replacing declared: String, with replacement: String) throws
    -> String
  {
    let url = try directory(name).appending(path: "manifest.json")
    let manifest = try String(contentsOf: url, encoding: .utf8)
    guard manifest.contains(declared) else { throw CocoaError(.formatting) }
    return manifest.replacing(declared, with: replacement)
  }

  /// Calls `body` with a copy of a fixture package's directory, removing it afterwards.
  static func withCopy(of name: String, _ body: (URL) throws -> Void) throws {
    try withTemporaryDirectory { temporary in
      let copy = temporary.appending(path: name, directoryHint: .isDirectory)
      try FileManager.default.copyItem(at: directory(name), to: copy)
      try body(copy)
    }
  }

  /// Changes the object a JSON file holds.
  static func edit(_ url: URL, _ change: (inout [String: Any]) throws -> Void) throws {
    let data = try Data(contentsOf: url)
    guard var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      throw CocoaError(.formatting)
    }
    try change(&object)
    try JSONSerialization.data(withJSONObject: object).write(to: url)
  }

  /// Sets fields of the named entries of one of a JSON file's objects, such as a manifest's tables.
  static func edit(_ url: URL, _ object: String, setting fields: [String: [String: Any]]) throws {
    try edit(url) { root in
      var entries = root[object] as? [String: Any] ?? [:]
      for (name, values) in fields {
        guard var entry = entries[name] as? [String: Any] else { throw CocoaError(.formatting) }
        entry.merge(values) { $1 }
        entries[name] = entry
      }
      root[object] = entries
    }
  }

  /// Adds entries to one of the lists of a package's manifest that configurations take theirs from,
  /// such as its limits, and to each of the configurations.
  static func add(_ added: [[String: Any]], to list: String, of package: URL) throws {
    try edit(package.appending(path: "manifest.json")) { root in
      let entries = (root[list] as? [[String: Any]] ?? []) + added
      root[list] = entries
      let configurations = root["configurations"] as? [String: [String: Any]] ?? [:]
      root["configurations"] = configurations.mapValues {
        $0.merging([list: Array(entries.indices)]) { $1 }
      }
    }
  }

  /// Calls `body` with an empty directory, removing it afterwards.
  static func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory
      .appending(path: "Fixtures-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    try body(directory)
  }

  /// Makes a package directory holding only a manifest, and gives its location.
  @discardableResult
  static func write(_ manifest: String, as name: String, in directory: URL) throws -> URL {
    let package = directory.appending(path: name, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
    try manifest.write(
      to: package.appending(path: "manifest.json"),
      atomically: true,
      encoding: .utf8
    )
    return package
  }
}
