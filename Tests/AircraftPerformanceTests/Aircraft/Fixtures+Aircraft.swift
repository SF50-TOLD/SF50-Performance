import Foundation

@testable import AircraftPerformance

extension Fixtures {
  /// An airplane of a fixture package.
  static func aircraft(
    _ name: String,
    _ configuration: ConfigurationID,
    airframe: Airframe = .unstated,
    equipment: Choices = [:]
  ) throws -> Aircraft {
    try Aircraft(
      package: package(name),
      configuration: configuration,
      airframe: airframe,
      equipment: equipment
    )
  }

  /// Calls `body` with an airplane of a copy of a fixture package, whose manifest has each
  /// declaration replaced, removing the copy afterwards.
  static func withAircraft(
    _ name: String,
    _ configuration: ConfigurationID,
    replacing replacements: [(declared: String, replacement: String)],
    _ body: (Aircraft) throws -> Void
  ) throws {
    try withCopy(of: name) { copy in
      let url = copy.appending(path: "manifest.json")
      var manifest = try String(contentsOf: url, encoding: .utf8)
      for (declared, replacement) in replacements {
        guard manifest.contains(declared) else { throw CocoaError(.formatting) }
        manifest = manifest.replacing(declared, with: replacement)
      }
      try manifest.write(to: url, atomically: true, encoding: .utf8)
      try body(
        Aircraft(package: PerformancePackage(directory: copy), configuration: configuration)
      )
    }
  }
}
