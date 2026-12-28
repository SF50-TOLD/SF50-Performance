import Foundation
import MeasurementKit
import Testing

@testable import AircraftPerformance

@Suite
struct `Axis options` {
  private func options(
    _ axis: Axis,
    of airplane: Aircraft,
    for identities: Set<Identity>
  ) throws -> AxisOptions {
    try #require(try airplane.options(for: identities).first { $0.variation.axis == axis })
  }

  @Test
  func `gives each value in declared order with why it has no data`() throws {
    let airplane = try Fixtures.aircraft("trainer", "poh")

    let flaps = try options("flaps", of: airplane, for: [.takeoffGroundRoll])
    let surface = try options("runway-surface", of: airplane, for: [.takeoffGroundRoll])

    #expect(flaps.options.map(\.value) == ["up", "ten"])
    #expect(flaps.options.map(\.availability) == [.noData, .available])
    #expect(flaps.defaultChoice == .onlyValueWithData("ten"))
    #expect(
      surface.options.map(\.availability) == [
        .available, .available, .unsupported(reason: "Fixture: no soft-field data")
      ]
    )
    #expect(surface.defaultChoice == .baseline("paved"))
  }

  @Test(
    arguments: [(.lookup, false), (.preferEquation, true)]
      as [(TableReaderPreference, Bool)]
  )
  func `has data for a value that only the tables' reader refuses`(
    reader: TableReaderPreference,
    isGiven: Bool
  ) throws {
    let reason = #""reason": "Fixture: no takeoff data"#
    try Fixtures.withAircraft(
      "commuter",
      "afm",
      replacing: [(reason, #""reader": "table", "# + reason)]
    ) { airplane in
      let contamination = try options(
        "runway-contamination",
        of: airplane,
        for: [.takeoffGroundRoll]
      )
      let water = contamination.options.first { $0.value == "water" }
      var inputs = Inputs()
      inputs.set(.weight, Measurement(value: 2500, unit: UnitMass.pounds))
      inputs.set(.temperature, Measurement(value: 20, unit: UnitTemperature.celsius))
      for wind in [Variable.headwind, .tailwind] {
        inputs.set(wind, Measurement(value: 0, unit: UnitSpeed.knots))
      }
      inputs.set(.slope, Measurement(value: 0, unit: UnitSlope.percent))
      let run = Calculation(
        aircraft: airplane,
        choices: ["runway-contamination": "water"],
        inputs: inputs,
        reader: reader
      ).evaluate(.takeoffGroundRoll)

      #expect(water?.availability == .available)
      #expect((run.refusal == nil) == isGiven)
    }
  }

  @Test
  func `names the identities a value gives nothing for where others have data`() throws {
    let airplane = try Fixtures.aircraft("trainer", "poh")

    let surface = try options(
      "runway-surface",
      of: airplane,
      for: [.landingGroundRoll, "landing/speed-approach"]
    )

    let soft = try #require(surface.options.last)
    #expect(soft.availability == .available)
    #expect(Array(soft.unavailable.keys) == [.landingGroundRoll])
  }

  @Test
  func `marks a value the airframe can't have as ineffective, where its axis matters`() throws {
    let airplane = try Fixtures.aircraft("trainer", "poh")

    let flaps = try options("landing-flaps", of: airplane, for: [.landingGroundRoll])

    let takeoff = try airplane.options(for: [.takeoffGroundRoll])

    #expect(!takeoff.map(\.variation.axis).contains("landing-flaps"))
    guard case .ineffective = flaps.options.last?.availability else {
      Issue.record("\(flaps.options)")
      return
    }
  }

  @Test
  func `follows a configuration's own baseline, labels and absent values`() throws {
    let cargo = try Fixtures.aircraft("metric-twin", "cargo")

    let flaps = try options("flaps", of: cargo, for: [.takeoffGroundRoll])
    let surface = try options("runway-surface", of: cargo, for: [.takeoffGroundRoll])

    #expect(flaps.defaultChoice == .baseline("approach"))
    #expect(flaps.options.last?.label == "Cargo approach")
    #expect(surface.options.map(\.value) == ["dry", "wet", "short-grass"])
  }

  @Test
  func `gives no data for a correction whose own table the configuration lacks`() throws {
    let handbook = try Fixtures.aircraft("trainer", "poh")
    let supplemented = try Fixtures.aircraft("trainer", "poh+flap-stc")

    let without = try options("technique", of: handbook, for: ["takeoff/total-distance"])
    let with = try options("technique", of: supplemented, for: ["takeoff/total-distance"])

    #expect(without.options.map(\.availability) == [.noData, .noData])
    #expect(without.defaultChoice == .unset)
    #expect(with.options.map(\.availability) == [.available, .available])
    #expect(with.defaultChoice == .required)
  }

  @Test
  func `gives no data for a baseline that only other values have data beside`() throws {
    let airplane = try Fixtures.aircraft("jet", "afm")

    let failure = try options("failure", of: airplane, for: ["damper-speed"])

    #expect(failure.options.map(\.availability) == [.noData, .available, .noData])
    #expect(failure.defaultChoice == .baseline("none"))
  }

  @Test
  func `keeps a value a limit prohibits, naming the limit`() throws {
    let airplane = try Fixtures.aircraft("jet", "afm")

    let failure = try options("failure", of: airplane, for: ["climb/rate"])

    let spoiler = try #require(failure.options.last)
    #expect(spoiler.availability == .available)
    #expect(spoiler.prohibitions.map(\.name) == ["approved-climb-failures"])
  }

  @Test
  func `lists an axis that only decides which limit applies`() throws {
    let airplane = try Fixtures.aircraft("metric-twin", "standard")

    let tires = try options("tires", of: airplane, for: [.takeoffGroundRoll])

    #expect(tires.options.map(\.availability) == [.available, .available])
  }

  /// The fixture's climb rate has a table for each value of `anti-ice`, which nothing about a landing
  /// names.
  @Test
  func `lists an axis that a limit's own value depends on`() throws {
    try Fixtures.withCopy(of: "commuter") { copy in
      func isListed() throws -> Bool {
        let airplane = try Aircraft(
          package: PerformancePackage(directory: copy),
          configuration: "afm"
        )
        return try airplane.options(for: [.landingGroundRoll])
          .contains { $0.variation.axis == "anti-ice" }
      }
      #expect(try !isListed())

      let limit: [String: Any] = [
        "name": "climb-limit", "value": "climb/climb-rate", "unit": "lb", "sources": ["fixture"],
        "conditions": [String: Any](), "bounds": "weight", "side": "maximum",
        "identities": ["landing/ground-roll"], "where": [Any](), "requires": [Any](),
        "excludes": [Any]()
      ]
      try Fixtures.add([limit], to: "limits", of: copy)

      #expect(try isListed())
    }
  }

  @Test
  func `requires a choice where the default rule would ask`() throws {
    let airplane = try Fixtures.aircraft("jet", "afm")

    let icing = try options("icing", of: airplane, for: ["climb/rate"])

    #expect(icing.defaultChoice == .required)
  }
}
