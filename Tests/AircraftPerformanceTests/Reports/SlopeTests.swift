import Foundation
import MeasurementKit
import Testing

@testable import AircraftPerformance

/// How a commuter's lengths take the runway's slope.
private enum SlopeData {
  /// The lengths are the same on any slope, and nothing corrects them.
  case uncorrected
  /// The lengths are printed for a level runway only.
  case levelOnly
  /// Uphill lengths are corrected, and the correction ends at a level runway.
  case uphillOnly
  /// Uphill lengths are corrected, and downhill changes nothing.
  case uphillAlone
  /// Uphill lengths are corrected, and downhill ones refused as unsupported.
  case downhillUnsupported
  /// Uphill lengths are corrected, and downhill ones only where equations are read.
  case downhillByEquation
  /// Lengths are corrected up to 2% either way.
  case upToTwoPercent

  private static let lengths = [
    "afm/takeoff/ground-roll.csv", "afm/takeoff/distance-over-obstacle.csv",
    "afm/takeoff/accelerate-stop-distance.csv", "afm/landing/ground-roll.csv",
    "afm/landing/distance-over-obstacle.csv"
  ]

  fileprivate static var level: [[String: Any]] {
    [
      ["variable": "slope", "operator": ">=", "value": 0],
      ["variable": "slope", "operator": "<=", "value": 0]
    ]
  }

  private static func isForSlope(_ modifier: [String: Any]) -> Bool {
    (modifier["driver"] as? [String: Any])?["variable"] as? String == "slope"
  }

  private static func refuseDownhill(_ root: inout [String: Any]) {
    let refusals = root["refusals"] as? [[String: Any]] ?? []
    root["refusals"] =
      refusals + [
        [
          "kind": "unsupported", "conditions": [String: Any](),
          "where": [["variable": "slope", "operator": "<", "value": 0]],
          "identities": ["landing/ground-roll", "landing/distance-over-obstacle"],
          "reason": "Fixture: no landing data downhill", "sources": ["fixture"]
        ]
      ]
    var configurations = root["configurations"] as? [String: [String: Any]] ?? [:]
    configurations["afm"]?["refusals"] = Array(0...refusals.count)
    root["configurations"] = configurations
  }

  func apply(to package: URL) throws {
    let manifest = package.appending(path: "manifest.json")
    try Fixtures.edit(manifest) { root in
      let modifiers = root["modifiers"] as? [[String: Any]] ?? []
      root["modifiers"] =
        modifiers
        .filter { !Self.isForSlope($0) || corrects($0) }
        .map(corrected)
    }
    if case .downhillUnsupported = self { try Fixtures.edit(manifest, Self.refuseDownhill) }
    guard case .levelOnly = self else { return }
    let tables = Self.lengths.map { ($0, ["where": Self.level] as [String: Any]) }
    try Fixtures.edit(
      manifest,
      "tables",
      setting: Dictionary(uniqueKeysWithValues: tables)
    )
  }

  private func corrects(_ modifier: [String: Any]) -> Bool {
    switch self {
      case .uncorrected, .levelOnly: false
      case .uphillOnly, .uphillAlone, .downhillUnsupported: modifier["label"] as? String == "uphill"
      case .upToTwoPercent, .downhillByEquation: true
    }
  }

  private func corrected(_ modifier: [String: Any]) -> [String: Any] {
    guard Self.isForSlope(modifier), let driver = modifier["driver"] as? [String: Any] else {
      return modifier
    }
    if case .downhillByEquation = self, modifier["label"] as? String == "downhill" {
      return modifier.merging(["reader": "equation"]) { $1 }
    }
    let bounds: [String: Any] =
      switch self {
        case .uphillOnly: ["side": "both", "limits": [0, NSNull()] as [Any]]
        case .upToTwoPercent: ["limits": [-2, 2]]
        case .uncorrected, .levelOnly, .uphillAlone, .downhillUnsupported, .downhillByEquation: [:]
      }
    return modifier.merging(["driver": driver.merging(bounds) { $1 }]) { $1 }
  }
}

private func withSlopes(
  _ data: SlopeData,
  reader: TableReaderPreference = .lookup,
  _ body: (PerformanceCalculator) throws -> Void
) throws {
  try Commuter.withCalculator(reader: reader, editing: data.apply(to:), body)
}

private func feet(_ figure: ReportFigure<UnitLength>) -> Double? {
  figure.value.nominal?.converted(to: .feet).value
}

@Suite
struct `Lengths on a slope the data doesn't cover` {
  @Test(arguments: [SlopeData.uncorrected, .levelOnly])
  fileprivate func `shows the level length, warned of where the slope lengthens it`(
    _ data: SlopeData
  ) throws {
    try withSlopes(data) { calculator in
      let level = calculator.takeoff(Commuter.request()).results
      let uphill = calculator.takeoff(Commuter.request(slope: 0.01))
      let downhill = calculator.takeoff(Commuter.request(slope: -0.01))

      for report in [uphill, downhill] {
        #expect(feet(report.results.takeoffRun) != nil)
        #expect(feet(report.results.takeoffRun) == feet(level.takeoffRun))
        #expect(feet(report.results.takeoffDistance) == feet(level.takeoffDistance))
      }
      let warned = try note("level_runway_length", in: uphill.notes)
      #expect(warned.severity == .warning)
      #expect(warned.fields.isSuperset(of: [.takeoffRun, .takeoffDistance]))
      #expect(warned.message().contains("uphill"))
      #expect(warned.message().contains(0.01.formatted(.percent)))
      let informed = downhill.notes.first {
        $0.code == "level_runway_length" && $0.fields.contains(.takeoffRun)
      }
      #expect(informed?.severity == .info)
    }
  }

  @Test(arguments: [SlopeData.uncorrected, .levelOnly])
  fileprivate func `warns of a landing downhill, and not of one uphill`(_ data: SlopeData) throws {
    try withSlopes(data) { calculator in
      let severity = { (slope: Float) in
        calculator.landing(Commuter.request(slope: slope)).notes
          .first { $0.code == "level_runway_length" }?.severity
      }

      #expect(severity(-0.01) == .warning)
      #expect(severity(0.01) == .info)
    }
  }

  @Test
  func `warns of an accelerate-stop distance on either slope`() throws {
    try withSlopes(.uncorrected) { calculator in
      for slope in [Float(0.01), -0.01] {
        let notes = calculator.takeoff(Commuter.request(slope: slope)).notes
        let warned = notes.first {
          $0.code == "level_runway_length" && $0.fields.contains(.accelerateStopDistance)
        }
        #expect(warned?.severity == .warning)
      }
    }
  }

  @Test(arguments: [SlopeData.uncorrected, .levelOnly])
  fileprivate func `takes a runway as level that is all but level`(_ data: SlopeData) throws {
    try withSlopes(data) { calculator in
      let level = calculator.takeoff(Commuter.request())
      let report = calculator.takeoff(Commuter.request(slope: 0.000_02))

      #expect(feet(report.results.takeoffRun) == feet(level.results.takeoffRun))
      #expect(!codes(report.notes).contains("level_runway_length"))
    }
  }

  @Test(arguments: [SlopeData.uphillOnly, .downhillUnsupported])
  fileprivate func `corrects one way and shows the level length the other`(
    _ data: SlopeData
  ) throws {
    try withSlopes(data) { calculator in
      let level = calculator.landing(Commuter.request()).results.landingRun
      let uphill = calculator.landing(Commuter.request(slope: 0.01))
      let downhill = calculator.landing(Commuter.request(slope: -0.01))

      #expect(feet(uphill.results.landingRun) != feet(level))
      #expect(!codes(uphill.notes).contains("level_runway_length"))
      #expect(feet(downhill.results.landingRun) == feet(level))
      let warned = try note("level_runway_length", in: downhill.notes)
      #expect(warned.severity == .warning)
    }
  }

  @Test
  func `says no credit is taken for a slope that a correction leaves out`() throws {
    try withSlopes(.uphillAlone) { calculator in
      let level = calculator.takeoff(Commuter.request()).results.takeoffRun
      let downhill = calculator.takeoff(Commuter.request(slope: -0.01))
      let about = downhill.notes.filter { $0.fields.contains(.takeoffRun) }

      #expect(feet(downhill.results.takeoffRun) == feet(level))
      let informed = try note("level_runway_length", in: about)
      #expect(informed.severity == .info)
    }
  }

  /// Of the fixture's lengths, only the takeoff run's table names an equation.
  @Test(
    arguments: [(.lookup, false), (.preferEquation, true)]
      as [(TableReaderPreference, Bool)]
  )
  func `takes the credit equations alone are given only where one is read`(
    reader: TableReaderPreference,
    isCredited: Bool
  ) throws {
    try withSlopes(.downhillByEquation, reader: reader) { calculator in
      let level = calculator.takeoff(Commuter.request()).results
      let downhill = calculator.takeoff(Commuter.request(slope: -0.01)).results
      let run = try #require(feet(downhill.takeoffRun))

      #expect(try (run < #require(feet(level.takeoffRun))) == isCredited)
      #expect(feet(downhill.takeoffDistance) == feet(level.takeoffDistance))
    }
  }

  @Test
  func `has no length for a slope beyond the ones it is corrected for`() throws {
    try withSlopes(.upToTwoPercent) { calculator in
      let report = calculator.takeoff(Commuter.request(slope: 0.03))

      #expect(feet(report.results.takeoffRun) == nil)
      let about = report.notes.filter { $0.fields.contains(.takeoffRun) }
      #expect(codes(about).contains("offscale_high"))
      #expect(!codes(about).contains("level_runway_length"))
    }
  }

  @Test
  func `finds a weight limit on a slope`() throws {
    try withSlopes(.levelOnly) { calculator in
      let level = calculator.maxTakeoffWeight(Commuter.request())
      let uphill = calculator.maxTakeoffWeight(Commuter.request(slope: 0.01))

      #expect(level.limit != nil)
      #expect(uphill.limit == level.limit)
      #expect(codes(uphill.notes).contains("level_runway_length"))
    }
  }

  @Test
  func `says both that a length is for a level runway and for calm air`() throws {
    try withStillAirRun(editing: SlopeData.levelOnly.applyBesideWind) { calculator in
      let level = calculator.landing(Commuter.request()).results.landingRun
      let report = calculator.landing(Commuter.request(headwind: 8, slope: -0.01))
      let about = report.notes.filter { $0.fields.contains(.landingRun) }

      #expect(feet(report.results.landingRun) == feet(level))
      #expect(Set(codes(about)).isSuperset(of: ["still_air_length", "level_runway_length"]))
    }
  }
}

extension SlopeData {
  /// Leaves the landing ground roll's own test of the wind in place.
  fileprivate func applyBesideWind(to package: URL) throws {
    let manifest = package.appending(path: "manifest.json")
    let ground = "afm/landing/ground-roll.csv"
    var wind = [Any]()
    try Fixtures.edit(manifest) { root in
      let tables = root["tables"] as? [String: [String: Any]]
      wind = tables?[ground]?["where"] as? [Any] ?? []
    }
    try apply(to: package)
    try Fixtures.edit(
      manifest,
      "tables",
      setting: [ground: ["where": wind + Self.level]]
    )
  }
}
