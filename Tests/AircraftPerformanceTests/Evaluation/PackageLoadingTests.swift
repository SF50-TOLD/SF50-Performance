import Foundation
import Testing

@testable import AircraftPerformance

@Suite
struct `Package loading` {
  /// Calls `body` with a directory holding only the manifest, removing it afterwards.
  private func withManifest(_ manifest: String, _ body: (URL) throws -> Void) throws {
    try Fixtures.withTemporaryDirectory { directory in
      try body(Fixtures.write(manifest, as: "package", in: directory))
    }
  }

  @Test(
    arguments: [
      (#"{"format": 1}"#, "1"),
      (#"{"format": 4, "features": {"alpha": 1}}"#, "4"),
      (#"{"format": "4", "features": []}"#, "4"),
      (#"{"format": 3.5, "features": []}"#, "3.5")
    ]
  )
  func `refuses a format it doesn't read by name, whatever its manifest's shape`(
    manifest: String,
    format: String
  ) throws {
    try withManifest(manifest) { directory in
      #expect {
        try PerformancePackage(directory: directory)
      } throws: { error in
        guard case .unsupportedPackageFormat(_, let named) = error as? PerformanceDataError
        else { return false }
        return named == format
      }
    }
  }

  @Test
  func `refuses the features it doesn't implement by name`() throws {
    try withManifest(#"{"format": 3, "features": ["zeta", "alpha"]}"#) { directory in
      #expect {
        try PerformancePackage(directory: directory)
      } throws: { error in
        guard case .unsupportedPackageFeatures(_, let features) = error as? PerformanceDataError
        else { return false }
        return features == ["alpha", "zeta"]
      }
    }
  }

  @Test(
    arguments: [
      ("metric-twin", #""rule": "headwind""#, #""rule": "guess""#),
      ("metric-twin", #""side": "maximum""#, #""side": "guess""#),
      ("metric-twin", #""side": "above""#, #""side": "guess""#),
      ("metric-twin", #""kind": "equipment""#, #""kind": "guess""#),
      ("commuter", #""reason": "Fixture"#, #""reader": "guess", "reason": "Fixture"#),
      ("trainer", #""kind": "supplement""#, #""kind": "guess""#),
      ("trainer", #""status": "unapproved""#, #""status": "guess""#),
      ("trainer", #""serial_suffix": "significant""#, #""serial_suffix": "guess""#)
    ]
  )
  func `refuses a word it doesn't know by name`(
    aircraft: String,
    declared: String,
    unknown: String
  ) throws {
    try expectInvalidPackage(aircraft, replacing: declared, with: unknown, naming: "guess")
  }

  @Test
  func `refuses a limit that bounds something without declaring a side`() throws {
    try expectInvalidPackage(
      "metric-twin",
      replacing: #""side": "maximum""#,
      with: #""side": null"#,
      naming: "without declaring a side"
    )
  }

  @Test
  func `refuses an error that grows beyond a table by no stated power of distance`() throws {
    try expectInvalidPackage(
      "commuter",
      replacing: #""features": []"#,
      with: #""features": ["extrapolation-uncertainty"]"#,
      naming: "extrapolation_uncertainty"
    )
    try Fixtures.withCopy(of: "commuter") { directory in
      try Fixtures.edit(directory.appending(path: "residuals.json")) { residuals in
        var errors = residuals["afm/takeoff/ground-roll"] as? [String: Any]
        errors?["growth"] = ["weight": [1, 1]]
        residuals["afm/takeoff/ground-roll"] = errors
      }
      let refusal = #expect(throws: Refusal.self) {
        try PerformancePackage(directory: directory).read(
          "takeoff/ground-roll",
          inputs: ["weight": 2250, "temperature": 10, "headwind": 0, "tailwind": 0, "slope": 0],
          preference: .preferEquation
        )
      }
      #expect(refusal?.kind == .invalidPackage)
    }
  }

  @Test
  func `reads a table's rows in any order, however its numbers are written`() throws {
    let rows = ["3000,20,1300", " 2000 , 20 , +900", "3000,0,12e2", "2000,-0,800.0", ""]
    try withTable(rows.joined(separator: "\r\n")) { table in
      try #expect(table.rows().map(\.point) == [[2000, 0], [2000, 20], [3000, 0], [3000, 20]])
      try #expect(table.lookup([2500, 10], mode: .interpolate) == 1050)
      try #expect(table.lookup([2500, 10], mode: .grid) == 1300)
    }
  }

  @Test(
    arguments: [
      ("2000,0,800\n2500,0,900\n2000,0.0,850\n2500,0", "prints weight 2000, temperature 0 twice"),
      ("2000,0,800\n2500,0\n2000,0,850", "has an unreadable row: 2500,0"),
      ("2000,0,inf", "has an unreadable row: 2000,0,inf"),
      ("2000,0,\u{FEFF}800", "has an unreadable row: 2000,0,\u{FEFF}800")
    ]
  )
  func `refuses the first row of a table it can't use`(rows: String, saying message: String) throws
  {
    try withTable(rows) { table in
      let refusal = #expect(throws: Refusal.self) { try table.rows() }
      #expect(refusal?.kind == .invalidPackage)
      #expect(refusal?.message == "afm/takeoff/ground-roll.csv \(message)")
    }
  }

  /// Calls `body` with a fixture's table of weight and temperature whose CSV holds `rows`.
  private func withTable(_ rows: String, _ body: (PackageTable) throws -> Void) throws {
    try Fixtures.withCopy(of: "commuter") { directory in
      let key = "afm/takeoff/ground-roll.csv"
      try "weight,temperature,value\n\(rows)"
        .write(to: directory.appending(path: key), atomically: true, encoding: .utf8)
      let package = try PerformancePackage(directory: directory)
      try body(#require(package.tables.first { $0.key == key }))
    }
  }

  /// Expects a fixture with a declaration replaced to be refused at load, in a message with `naming`.
  private func expectInvalidPackage(
    _ aircraft: String,
    replacing declared: String,
    with replacement: String,
    naming: String
  ) throws {
    let manifest = try Fixtures.manifest(aircraft, replacing: declared, with: replacement)
    try withManifest(manifest) { directory in
      let refusal = #expect(throws: Refusal.self) {
        try PerformancePackage(directory: directory)
      }
      #expect(refusal?.kind == .invalidPackage)
      #expect(refusal?.message.contains(naming) == true)
    }
  }
}
