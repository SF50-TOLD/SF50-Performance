import Foundation
import Testing

@testable import AircraftPerformance

@Suite
struct `Aircraft catalog` {
  private static let header = """
    {"format": 3, "features": [], "aircraft": {"name": "glider", "title": "Fixture Glider"},
     "configurations": {"winch": {}, "aerotow": {}}}
    """

  private static func isUnsupportedFormat(_ error: any Error) -> Bool {
    guard case .unsupportedPackageFormat = error as? PerformanceDataError else { return false }
    return true
  }

  /// The catalog of the fixtures in the test bundle.
  private func fixtures() throws -> AircraftCatalog {
    try AircraftCatalog(bundles: [.module])
  }

  @Test
  func `lists the packages it holds without reading them`() throws {
    try Fixtures.withTemporaryDirectory { directory in
      try Fixtures.write("not a manifest", as: "zeppelin", in: directory)
      try Fixtures.write("not a manifest", as: "autogyro", in: directory)

      let catalog = try AircraftCatalog(directories: [directory])

      #expect(catalog.aircraftTypes == ["autogyro", "zeppelin"])
      #expect(catalog.contains("zeppelin"))
    }
  }

  @Test
  func `takes a package directory as a source`() throws {
    let catalog = try AircraftCatalog(directories: [Fixtures.directory("jet")])

    #expect(catalog.aircraftTypes == ["jet"])
  }

  @Test
  func `reads a package once`() throws {
    let catalog = try fixtures()

    let first = try catalog.package("jet")
    let second = try catalog.package("jet")

    #expect(first === second)
  }

  @Test
  func `refuses an id no source holds, naming those it has`() throws {
    let catalog = try AircraftCatalog(directories: [Fixtures.directory("jet")])

    #expect {
      try catalog.package("glider")
    } throws: { error in
      guard case let .notBundled(aircraft, available) = error as? PerformanceDataError
      else { return false }
      return aircraft == "glider" && available == ["jet"]
    }
  }

  @Test
  func `refuses a package of an earlier format`() throws {
    let catalog = try fixtures()

    #expect {
      try catalog.package("legacy")
    } throws: { error in
      Self.isUnsupportedFormat(error)
    }
    #expect {
      try catalog.summary(of: "legacy")
    } throws: { error in
      Self.isUnsupportedFormat(error)
    }
  }

  @Test
  func `refuses two places that hold one id`() throws {
    try Fixtures.withTemporaryDirectory { directory in
      try Fixtures.write(Self.header, as: "jet", in: directory)

      #expect {
        try AircraftCatalog(directories: [Fixtures.directory("jet"), directory])
      } throws: { error in
        guard case .duplicatePackage(let aircraft, _) = error as? PerformanceDataError
        else { return false }
        return aircraft == "jet"
      }
    }
  }

  @Test
  func `refuses a manifest that names another aircraft than its directory`() throws {
    try Fixtures.withTemporaryDirectory { directory in
      try Fixtures.write(Self.header, as: "balloon", in: directory)
      let catalog = try AircraftCatalog(directories: [directory])

      let refusal = #expect(throws: Refusal.self) { try catalog.summary(of: "balloon") }
      #expect(refusal?.kind == .invalidPackage)
    }
  }

  @Test
  func `summarizes a package from its header alone`() throws {
    try Fixtures.withTemporaryDirectory { directory in
      try Fixtures.write(Self.header, as: "glider", in: directory)
      let catalog = try AircraftCatalog(directories: [directory])

      let summary = try catalog.summary(of: "glider")

      #expect(summary.title == "Fixture Glider")
      #expect(summary.configurations == ["aerotow", "winch"])
    }
  }
}
