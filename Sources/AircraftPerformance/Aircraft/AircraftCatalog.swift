public import Foundation
import Synchronization

/// What a package says it is, without what it computes.
public struct AircraftTypeSummary: Sendable, Hashable {
  /// The aircraft type's id.
  public let id: AircraftTypeID

  /// The aircraft type's name.
  public let title: String

  /// Its configurations, sorted.
  public let configurations: [ConfigurationID]
}

/// The aircraft packages a consumer supplies. The library holds no data.
///
/// A source is a package directory (it holds `manifest.json`) or a directory of them; a bundle
/// contributes its `resourceURL`. A package's id is its directory name. Each package is read once,
/// when first asked for.
public struct AircraftCatalog: Sendable {
  private let locations: [AircraftTypeID: URL]
  private let packages = Cache<PerformancePackage>()
  private let summaries = Cache<AircraftTypeSummary>()

  /// Every package id the sources hold, sorted. Reads no manifest.
  public var aircraftTypes: [AircraftTypeID] { locations.keys.sorted() }

  /// The packages in the resources of `bundles`.
  ///
  /// - Throws: As ``init(directories:)``.
  public init(bundles: [Bundle]) throws {
    try self.init(directories: bundles.compactMap(\.resourceURL))
  }

  /// The packages in `directories`.
  ///
  /// - Throws: ``PerformanceDataError/duplicatePackage(aircraft:locations:)`` where two places hold
  ///   one id, and ``PerformanceDataError/unreadableResource(path:underlying:)`` for a directory
  ///   that can't be listed.
  public init(directories: [URL]) throws {
    var locations = [AircraftTypeID: URL]()
    for source in directories {
      for location in try Self.packageDirectories(in: source) {
        let id = AircraftTypeID(rawValue: location.lastPathComponent)
        if let other = locations[id], other.standardizedFileURL != location.standardizedFileURL {
          throw PerformanceDataError.duplicatePackage(
            aircraft: id.rawValue,
            locations: [other.path, location.path]
          )
        }
        locations[id] = location
      }
    }
    self.locations = locations
  }

  private static func packageDirectories(in source: URL) throws(PerformanceDataError) -> [URL] {
    if holdsManifest(source) { return [source] }
    let names: [String]
    do {
      names = try FileManager.default.contentsOfDirectory(atPath: source.path)
    } catch {
      throw .unreadableResource(path: source.path, underlying: error)
    }
    return names.sorted()
      .map { source.appending(path: $0, directoryHint: .isDirectory) }
      .filter(holdsManifest)
  }

  private static func holdsManifest(_ directory: URL) -> Bool {
    FileManager.default.fileExists(atPath: PerformancePackage.manifestURL(in: directory).path)
  }

  private static func refuseMisnamed(_ name: String, as id: AircraftTypeID) throws(Refusal) {
    guard name == id.rawValue else {
      throw Refusal(
        .invalidPackage,
        "The package in the directory \(id) names its aircraft \(name.debugDescription)"
      )
    }
  }

  /// Whether a source holds a package of this id.
  public func contains(_ id: AircraftTypeID) -> Bool {
    locations[id] != nil
  }

  /// The package of an aircraft type.
  ///
  /// - Throws: ``PerformanceDataError/notBundled(aircraft:available:)`` for an id no source holds,
  ///   a ``Refusal`` where the manifest names another aircraft than its directory, and whatever
  ///   ``PerformancePackage/init(directory:)`` throws.
  public func package(_ id: AircraftTypeID) throws -> PerformancePackage {
    try packages.value(for: id) {
      let package = try PerformancePackage(directory: location(of: id))
      try Self.refuseMisnamed(package.id.rawValue, as: id)
      return package
    }
  }

  /// An aircraft type's id, title and configurations, from the manifest's header alone.
  ///
  /// - Throws: As ``package(_:)``, but only for what the header holds, so a package can have a
  ///   summary and still fail to load.
  public func summary(of id: AircraftTypeID) throws -> AircraftTypeSummary {
    try summaries.value(for: id) {
      let header = try PerformancePackage.readManifest(
        Manifest.Summary.self,
        in: location(of: id)
      )
      try Self.refuseMisnamed(header.aircraft.name, as: id)
      return AircraftTypeSummary(
        id: id,
        title: header.aircraft.title,
        configurations: header.configurations.keys.map(ConfigurationID.init(rawValue:)).sorted()
      )
    }
  }

  private func location(of id: AircraftTypeID) throws(PerformanceDataError) -> URL {
    guard let location = locations[id] else {
      throw .notBundled(aircraft: id.rawValue, available: aircraftTypes.map(\.rawValue))
    }
    return location
  }

  /// What has been read, by id.
  private final class Cache<Value: Sendable>: Sendable {
    private let values = Mutex<[AircraftTypeID: Value]>([:])

    /// The stored value, or the one `load` gives. It loads outside the lock, so that one large
    /// package doesn't block the others, and everyone gets the first value stored.
    func value(for id: AircraftTypeID, load: () throws -> Value) rethrows -> Value {
      if let stored = values.withLock({ $0[id] }) { return stored }
      let loaded = try load()
      return values.withLock { values in
        if let first = values[id] { return first }
        values[id] = loaded
        return loaded
      }
    }
  }
}
