import Foundation
import MeasurementKit
import RealModule
import Testing

@testable import AircraftPerformance

func codes(_ notes: [PerformanceNote]) -> [String] { notes.map(\.code) }

func note(_ code: String, in notes: [PerformanceNote]) throws -> PerformanceNote {
  try #require(notes.first { $0.code == code }, "\(codes(notes))")
}

private func length<Unit: Dimension>(_ figure: ReportFigure<Unit>) -> Double? {
  figure.measurement?.value
}

private func knots(_ value: Double) -> Measurement<UnitSpeed> {
  Measurement(value: value, unit: .knots)
}

private func feet(_ value: Double) -> Measurement<UnitLength> {
  Measurement(value: value, unit: .feet)
}

private func pounds(_ value: Double) -> Measurement<UnitMass> {
  Measurement(value: value, unit: .pounds)
}

private func feetPerNauticalMile(_ value: Double) -> Measurement<UnitSlope> {
  Measurement(value: value, unit: .feetPerNauticalMile)
}

/// Adds `amount` to the weight the ground roll's table is read at, as a correction for a
/// configuration does.
private func correctGroundRollWeight(by amount: Double, in package: URL) throws {
  guard amount != 0 else { return }
  try Fixtures.add(
    [
      [
        "name": "takeoff-ground-roll-weight",
        "label": "weight",
        "target": "input:takeoff/ground-roll:weight",
        "operation": "add",
        "value": amount,
        "stage": 1,
        "when": [String: String](),
        "where": [String](),
        "documents": [String](),
        "withDocuments": [String](),
        "reference": "fixture",
        "status": "approved"
      ]
    ],
    to: "modifiers",
    of: package
  )
}

private func exceedance(
  of variable: String,
  _ value: Double,
  over limit: Double,
  unit: String,
  isStrict: Bool = false
) -> PerformanceNote.Kind {
  .limitExceeded(
    LimitExceedance(
      name: "limit",
      variable: variable,
      excess: .value(value, limit: limit, unit: unit, side: .maximum, isStrict: isStrict),
      requires: [],
      excludes: [],
      sources: []
    )
  )
}

@Suite
struct `Report notes` {
  private static func entry(
    _ subject: String,
    identities: [String],
    isUnapplied: Bool,
    when antiIce: String? = nil
  ) -> [String: Any] {
    [
      "subject": subject, "sources": ["fixture"], "identities": identities,
      "unapplied": isUnapplied, "conditions": antiIce.map { ["anti-ice": $0] } ?? [:]
    ]
  }

  @Test
  func `has the documented codes, listed in their order`() {
    #expect(
      PerformanceNote.Code.allCases.map(\.rawValue) == [
        "choice_required", "missing_input", "no_figure_in_wind", "no_length_for_condition",
        "still_air_length", "level_runway_length",
        "no_climb", "no_figure", "offscale_high", "offscale_low",
        "runway_condition_not_applied",
        "runway_condition_shorter_than_dry", "runway_condition_unchanged",
        "runway_condition_length_substituted", "runway_condition_not_shown", "assumed_depth",
        "assumed_runway_value", "input_held", "computed_value_held",
        "correction_beyond_data", "data_not_approved",
        "value_is_bound",
        "configuration_note", "limit_exceeded", "crosswind_exceeds_limit",
        "crosswind_exceeds_demonstrated", "tailwind_exceeds_limit", "weight_above_maximum",
        "zero_fuel_weight_above_maximum",
        "fuel_exceeds_capacity", "elevation_outside_limits", "temperature_outside_limits",
        "limit_not_checked", "takeoff_run_exceeds_available",
        "takeoff_distance_exceeds_available", "takeoff_field_length_exceeds_available",
        "accelerate_stop_exceeds_available", "landing_distance_exceeds_available",
        "landing_run_exceeds_available", "landing_field_length_exceeds_available",
        "weight_above_limit_weight", "runway_not_checked", "obstacle_within_takeoff_distance",
        "insufficient_climb_gradient", "does_not_meet_go_around_gradient",
        "vref_additive_not_applied", "vref_additive_approximate",
        "rwycc_safety_factor_not_applied", "gradient_from_rate",
        "pressure_altitude_from_field_elevation", "standard_temperature_assumed",
        "level_runway_assumed", "steady_wind_assumed", "undirected_wind",
        "screen_height_assumed", "still_air_assumed", "choice_not_used", "input_not_used",
        "choice_open"
      ]
    )
    let notes = PerformanceNote.merged([
      PerformanceNote(.gradientFromRate, [.takeoffClimbGradient]),
      PerformanceNote(.stillAirLength, [.takeoffRun]),
      PerformanceNote(.gradientFromRate, [.goAroundClimbGradient])
    ])
    #expect(codes(notes) == ["still_air_length", "gradient_from_rate"])
    #expect(notes.last?.fields == [.takeoffClimbGradient, .goAroundClimbGradient])
  }

  @Test
  func `notes every mark and exceedance through a safety factor and a derived gradient`() throws {
    try Commuter.withCalculator(
      editing: { package in
        try Fixtures.edit(package.appending(path: "manifest.json")) { root in
          var limits = root["limits"] as? [[String: Any]] ?? []
          limits[0]["value"] = 2400
          var limit = limits[0]
          limit["name"] = "maximum-climb-weight"
          limit["identities"] = ["takeoff/climb-rate"]
          limits.append(limit)
          root["limits"] = limits
          var configurations = root["configurations"] as? [String: [String: Any]] ?? [:]
          configurations["afm"]?["limits"] = Array(limits.indices)
          root["configurations"] = configurations
        }
      },
      { calculator in
        var calculator = calculator
        calculator.policies.safetyFactorContaminated = 1.5
        let report = calculator.takeoff(
          Commuter.request(weight: 2500, contamination: .wetRunway)
        )
        let coverage = NoteCoverage(notes: report.notes, package: calculator.aircraft.package)

        #expect(coverage.missing(from: report.results.everyFigure).isEmpty)
        let exceeded = report.notes.filter { $0.code == "weight_above_maximum" }
        #expect(exceeded.count == 2)
        #expect(exceeded.contains { $0.fields.contains(.takeoffClimbGradient) })
        #expect(exceeded.contains { $0.fields.contains(.takeoffRun) })
        let unapplied = report.notes.filter { $0.code == "runway_condition_not_applied" }
        #expect(unapplied.map(\.severity).contains(.info))
        let factored = unapplied.filter { $0.fields.contains(.accelerateStopDistance) }
        #expect(
          factored.map(\.kind) == [
            .runwayConditionNotApplied(.wetRunway, isOfSize: true, isFactored: true)
          ]
        )
        let derived = try note("gradient_from_rate", in: report.notes)
        #expect(derived.fields == [.takeoffClimbGradient])
      }
    )
  }

  @Test
  func `compares lengths after policies with the runway, and weights with limit weights`() throws {
    let calculator = try Commuter.calculator(PerformancePolicies(safetyFactorDry: 3))
    let report = calculator.takeoff(Commuter.request(weight: 3000, temperature: 30))
    let exceeding = try note("takeoff_distance_exceeds_available", in: report.notes)

    guard case let .lengthExceedsAvailable(field, required, available) = exceeding.kind else {
      Issue.record("\(exceeding.kind)")
      return
    }
    #expect(field == .takeoffDistance)
    #expect(required == report.results.takeoffDistance.measurement)
    #expect(available == Measurement(value: 5000, unit: UnitLength.feet))
    #expect(codes(report.notes).contains("weight_above_limit_weight"))
  }

  /// The takeoff takes 1,700 ft, of 5,000 ft with the clearway and 1,650 ft without.
  @Test
  func `compares a takeoff distance with the run available where there is no run to compare`()
    throws
  {
    var request = Commuter.request()
    request.runway = Commuter.runway(takeoffRun: 1650)
    let exceeding = "takeoff_distance_exceeds_available"
    #expect(!codes(try Commuter.calculator().takeoff(request).notes).contains(exceeding))

    try Commuter.withCalculator(
      editing: { package in
        try Fixtures.add(
          [
            [
              "kind": "unsupported", "conditions": ["runway-contamination": "dry"],
              "identities": ["takeoff/ground-roll"], "reason": "Fixture", "sources": ["fixture"]
            ]
          ],
          to: "refusals",
          of: package
        )
      },
      { calculator in
        let report = calculator.takeoff(request)
        #expect(report.results.takeoffRun.measurement == nil)
        let compared = try note(exceeding, in: report.notes)
        #expect(
          compared.kind
            == .lengthExceedsAvailable(
              .takeoffDistance,
              required: Measurement(value: 1700, unit: .feet),
              available: Measurement(value: 1650, unit: .feet)
            )
        )
      }
    )
  }

  @Test
  func `compares with limit weights the weight the figures are computed for`() throws {
    var request = Commuter.request(weight: 3000, temperature: 30)
    request.loadout.additionalInputs.set(.weight, Measurement(value: 2000, unit: UnitMass.pounds))
    let notes = try Commuter.calculator().takeoff(request).notes

    #expect(!codes(notes).contains("weight_above_limit_weight"))
  }

  @Test
  func `warns of an exceeded limit where every figure is refused`() throws {
    let report = try Commuter.calculator().landing(Commuter.request(weight: 3200))
    let exceeded = try note("weight_above_maximum", in: report.notes)

    #expect(report.results.landingRun.value == .offscaleHigh(clamped: nil))
    #expect(exceeded.fields.isSuperset(of: [.landingRun, .landingDistance]))
  }

  @Test(
    arguments: [
      (
        .lookup, 1000, 0, .info,
        "“weight” of 1,000 lb is below the 2,000 lb the manual prints, so there is no figure."
      ),
      (
        .lookup, 3200, 0, .warning,
        "“weight” of 3,200 lb is above the 3,000 lb the manual prints, so there is no figure."
      ),
      (
        .preferEquation, 3200, 0, .warning,
        "A figure is extrapolated: “weight” of 3,200 lb is above the 3,000 lb the manual prints."
      ),
      (
        .lookup, 2900, 300, .warning,
        "“weight” of 2,900 lb, which the manual’s corrections make 3,200 lb, is above the 3,000 lb the manual prints, so there is no figure."
      ),
      (
        .preferEquation, 2900, 300, .warning,
        "A figure is extrapolated: “weight” of 2,900 lb, which the manual’s corrections make 3,200 lb, is above the 3,000 lb the manual prints."
      )
    ] as [(TableReaderPreference, Double, Double, PerformanceNote.Severity, String)]
  )
  func `says which input is off the printed values, and by how much`(
    reader: TableReaderPreference,
    weight: Double,
    correction: Double,
    severity: PerformanceNote.Severity,
    message: String
  ) throws {
    try Commuter.withCalculator(
      reader: reader,
      editing: { try correctGroundRollWeight(by: correction, in: $0) },
      { calculator in
        let report = calculator.takeoff(Commuter.request(weight: weight))
        let offscale = try #require(
          report.notes.first { $0.fields.contains(.takeoffRun) && $0.code.hasPrefix("offscale") }
        )

        #expect(offscale.severity == severity)
        #expect(offscale.message() == message)
        #expect(
          NoteCoverage(notes: report.notes, package: calculator.aircraft.package).missing(
            from: report.results.everyFigure
          ).isEmpty
        )
      }
    )
  }

  @Test
  func `says a condition's length is shown only once it has a value`() throws {
    let calculator = try Commuter.calculator()
    let asking = calculator.landing(Commuter.request(contamination: .wetRunway))
    let answered = calculator.landing(
      Commuter.request(contamination: .wetRunway, choices: ["braking-action": "medium"])
    )

    #expect(!codes(asking.notes).contains("runway_condition_length_substituted"))
    #expect(codes(answered.notes).contains("runway_condition_length_substituted"))
  }

  @Test
  func `requires of the climb the obstacle's height above the screen the length clears`() throws {
    let calculator = try Commuter.calculator()
    func report(height: Double) throws -> (TakeoffReport, Measurement<UnitLength>) {
      var request = Commuter.request()
      request.obstacle = Obstacle(
        height: Measurement(value: height, unit: .feet),
        distanceFromDepartureEnd: Measurement(value: 100, unit: .feet)
      )
      let report = calculator.takeoff(request)
      return (report, try #require(report.results.takeoffDistance.measurement))
    }

    // Above the 35 ft screen, though below the 50 ft that ``Obstacle`` assumes.
    let (low, distance) = try report(height: 45)
    guard case .gradient(let required) = low.climbRequirement else {
      Issue.record("\(String(describing: low.climbRequirement))")
      return
    }
    let expected = 10 / (5100 - distance.converted(to: .feet).value)
    #expect(required.converted(to: .ratio).value.isApproximatelyEqual(to: expected))
    #expect(!codes(low.notes).contains("insufficient_climb_gradient"))

    let (high, _) = try report(height: 900)
    let insufficient = try note("insufficient_climb_gradient", in: high.notes)
    #expect(insufficient.fields == [.takeoffDistance, .takeoffClimbGradient])
  }

  @Test
  func `says an obstacle isn't checked where there is no takeoff length`() throws {
    try Commuter.withCalculator(
      editing: { package in
        try Commuter.write(
          "weight,temperature,value\n2800,0,1800\n2800,40,2200\n3000,0,1900\n3000,40,2300\n",
          to: "takeoff/distance-over-obstacle.csv",
          in: package
        )
      },
      { calculator in
        var request = Commuter.request()
        request.obstacle = Obstacle(
          height: Measurement(value: 45, unit: .feet),
          distanceFromDepartureEnd: Measurement(value: 100, unit: .feet)
        )
        let report = calculator.takeoff(request)
        let unchecked = try note("limit_not_checked", in: report.notes)

        #expect(length(report.results.takeoffRun) != nil)
        #expect(report.climbRequirement == nil)
        #expect(unchecked.kind == .obstacleNotChecked(.takeoffLength))
        #expect(unchecked.severity == .warning)
      }
    )
  }

  @Test(
    arguments: [("on", 2500, .info), ("off", 3100, .warning)]
      as [(AxisValue, Double, PerformanceNote.Severity)]
  )
  func `warns of a go-around not checked only where the package answers for the choices`(
    antiIce: AxisValue,
    weight: Double,
    severity: PerformanceNote.Severity
  ) throws {
    try Commuter.withCalculator(
      editing: { package in
        try Fixtures.edit(
          package.appending(path: "manifest.json"),
          "tables",
          setting: ["afm/go-around/climb-gradient-met.csv": ["conditions": ["anti-ice": "off"]]]
        )
      },
      { calculator in
        let request = Commuter.request(
          weight: weight,
          choices: [.antiIce: ChosenValues(antiIce)]
        )
        let unanswered = calculator.landing(request).notes
          .filter { $0.fields == [.meetsGoAroundClimbGradient] }

        let unchecked = try note("limit_not_checked", in: unanswered)
        #expect(unchecked.severity == severity)
        #expect(!unanswered.contains { $0.code != "limit_not_checked" && $0.severity == .warning })
      }
    )
  }

  @Test(
    arguments: [
      (1500.0, 0, "“weight” of 1,000 lb"),
      (2000, 0, "“weight” of 1,000 lb"),
      (1500, -200, "“weight” of 1,200 lb, which the manual’s corrections make 1,000 lb,")
    ] as [(Double, Double, String)]
  )
  func `tells where an equation was read for an input beyond its bound`(
    lightest: Double,
    correction: Double,
    weight: String
  ) throws {
    let isExtrapolated = lightest < 2000
    let given = correction == 0 ? nil : PerformanceNote.Quantity(value: 1200, unit: "lb")
    let said = "A figure is extrapolated: \(weight) is below the 2,000 lb the manual prints."
    try Commuter.withCalculator(
      reader: .preferEquation,
      editing: { package in
        try Fixtures.edit(
          package.appending(path: "manifest.json"),
          "tables",
          setting: [
            "afm/takeoff/ground-roll.csv": ["extrapolation": ["weight": [lightest, NSNull()]]]
          ]
        )
        try correctGroundRollWeight(by: correction, in: package)
      },
      { calculator in
        let request = Commuter.request(weight: given?.value ?? 1000)
        let notes = calculator.takeoff(request).notes.filter { $0.fields.contains(.takeoffRun) }

        let held = try note("input_held", in: notes)
        #expect(
          held.kind
            == .inputHeld(
              .weight,
              value: .init(value: 1000, unit: "lb"),
              heldAt: .init(value: lightest, unit: "lb"),
              given: given
            )
        )
        #expect(held.message() == "\(weight) is read at \(Int(lightest).formatted()) lb.")
        #expect(
          notes.filter { $0.code == "offscale_low" }.map { $0.message() }
            == (isExtrapolated ? [said] : [])
        )
        #expect(!notes.contains { $0.code == "correction_beyond_data" })
      }
    )
  }

  @Test
  func `tells without a warning that a value the package computes was held`() throws {
    try Commuter.withCalculator(
      editing: { package in
        try Fixtures.edit(package.appending(path: "manifest.json")) { root in
          var variables = root["variables"] as? [String: Any] ?? [:]
          variables["loading"] = [
            "role": "produced", "units": ["lb"], "conservative": NSNull()
          ]
          root["variables"] = variables
          let loading: [String: Any] = [
            "name": "loading", "label": "loading", "produces": "loading", "of": ["weight"],
            "rule": "sum", "status": "approved", "sources": ["fixture"]
          ]
          root["combinations"] = (root["combinations"] as? [[String: Any]] ?? []) + [loading]
        }
        try Fixtures.edit(
          package.appending(path: "manifest.json"),
          "tables",
          setting: [
            "afm/takeoff/climb-rate.csv": [
              "inputs": [["name": "loading", "unit": "lb"]], "hold": ["loading": "below"]
            ]
          ]
        )
        let table = package.appending(path: "afm/takeoff/climb-rate.csv")
        try String(contentsOf: table, encoding: .utf8)
          .replacing("weight,", with: "loading,")
          .write(to: table, atomically: true, encoding: .utf8)
      },
      { calculator in
        let report = calculator.takeoff(Commuter.request(weight: 1500))
        let rate = report.results.takeoffClimbRate
        let notes = report.notes.filter { $0.fields.contains(.takeoffClimbRate) }

        let held = try note("computed_value_held", in: notes)
        #expect(held.severity == .info)
        #expect(rate.held.map(\.variable) == ["loading"])
        #expect(!notes.contains { $0.message().contains("loading") })
        #expect(!notes.contains { $0.code == "correction_beyond_data" })
      }
    )
  }

  @Test
  func `notes a caller's choice and input that are unused, and no settled choice`() throws {
    let calculator = try Commuter.calculator()
    var request = Commuter.request(choices: ["anti-ice": "on"])
    request.loadout.additionalInputs.set(.cg, number: 30)
    let notes = calculator.takeoff(request).notes

    #expect(try note("choice_not_used", in: notes).kind == .choiceNotUsed("anti-ice", "on"))
    #expect(try note("input_not_used", in: notes).kind == .inputNotUsed(.cg))
    let settled = calculator.takeoff(Commuter.request()).notes
    #expect(!codes(settled).contains("choice_not_used"))
  }

  @Test
  func `says beside a figure what the manual states that it leaves out`() throws {
    try Fixtures.withCopy(of: "commuter") { directory in
      let manifest = directory.appending(path: "manifest.json")
      let distance = "takeoff/distance-over-obstacle"
      try Fixtures.edit(manifest) { root in
        root["notes"] = [
          Self.entry("Left out", identities: [distance], isUnapplied: true),
          Self.entry("Left out with ice", identities: [distance], isUnapplied: true, when: "on"),
          Self.entry("Left out of landings", identities: ["landing/*"], isUnapplied: true),
          Self.entry("How to read the table", identities: ["takeoff/*"], isUnapplied: false)
        ]
      }
      try Fixtures.edit(manifest, "configurations", setting: ["afm": ["notes": [0, 1, 2, 3]]])
      let calculator = try PerformanceCalculator(
        aircraft: Aircraft(package: PerformancePackage(directory: directory), configuration: "afm"),
        reader: .lookup
      )

      let beside = calculator.takeoff(Commuter.request()).notes
        .filter { $0.code == "configuration_note" }

      #expect(beside.count == 1)
      #expect(beside.first?.fields == [.takeoffDistance])
      #expect(beside.first?.message().contains("Left out") == true)
    }
  }

  @Test
  func `names the subject and place of a configuration note without text`() throws {
    let report = try Commuter.calculator().landing(
      Commuter.request(
        contamination: .waterOrSlush(depth: Measurement(value: 0.01, unit: .meters)),
        choices: ["braking-action": "good"]
      )
    )
    let guidance = try note("configuration_note", in: report.notes)

    #expect(guidance.message().contains("required distance"))
    #expect(guidance.message().contains("fixture"))
  }

  @Test
  func `writes knots as kt`() {
    let note = PerformanceNote(
      .crosswindAboveDemonstrated(crosswind: knots(12.4), demonstrated: knots(12))
    )

    #expect(note.message().contains("12.4 kt"))
  }

  @Test(
    arguments: [
      (.crosswindAboveDemonstrated(crosswind: knots(12.4), demonstrated: knots(12)), "12.4", "12"),
      (
        .lengthExceedsAvailable(.takeoffRun, required: feet(5000.02), available: feet(5000)),
        "5,000.02", "5,000"
      ),
      (
        .lengthExceedsAvailable(.takeoffRun, required: feet(5200.4), available: feet(5000)),
        "5,200", "5,000"
      ),
      (
        .weightAboveLimitWeight("limit", weight: pounds(3000.3), limit: pounds(3000)),
        "3,000.3", "3,000"
      ),
      (
        .insufficientClimbGradient(
          required: feetPerNauticalMile(200.4),
          available: feetPerNauticalMile(200)
        ),
        "200", "200.4"
      ),
      (exceedance(of: "weight", 3000.4, over: 3000, unit: "lb"), "3,000.4", "3,000"),
      (exceedance(of: "depth", 10.001, over: 10, unit: "mm"), "10.001", "10"),
      (exceedance(of: "depth", 10, over: 10, unit: "mm", isStrict: true), "10", nil)
    ] as [(PerformanceNote.Kind, String, String?)]
  )
  func `never states a value and the limit it is beyond as equal numbers`(
    kind: PerformanceNote.Kind,
    value: String,
    limit: String?
  ) {
    let message = PerformanceNote(kind).message()
    let numbers = message.matches(of: /\d[\d,]*(\.\d+)?/).map { String($0.output.0) }

    #expect(numbers == [value, limit].compactMap(\.self))
  }

  @Test
  func `states assumed inputs only where a figure reads them`() throws {
    var request = Commuter.request()
    request.conditions = Conditions(temperature: Measurement(value: 20, unit: .celsius))
    let notes = try Commuter.calculator().takeoff(request).notes

    #expect(try note("undirected_wind", in: notes).severity == .warning)
    #expect(try note("pressure_altitude_from_field_elevation", in: notes).severity == .info)
    #expect(!codes(notes).contains("standard_temperature_assumed"))
  }
}

/// The commuter with a demonstrated crosswind of 12 kt on a paved runway and 8 kt on grass, beside
/// its limit of 15 kt.
func withDemonstratedCrosswind(_ body: (PerformanceCalculator) throws -> Void) throws {
  try Commuter.withCalculator(
    editing: { package in
      let demonstrated = [("paved", 12), ("grass", 8)].map { surface, value in
        [
          "name": "demonstrated-crosswind", "sources": ["fixture"],
          "conditions": ["runway-surface": surface], "value": value, "unit": "kt",
          "bounds": NSNull(), "side": NSNull(), "identities": [String](), "where": [String](),
          "requires": [String](), "excludes": [String]()
        ] as [String: Any]
      }
      try Fixtures.add(demonstrated, to: "limits", of: package)
    },
    body
  )
}

@Suite
struct `A demonstrated crosswind` {
  @Test(
    arguments: [
      (12.0, .paved, []), (13, .paved, ["crosswind_exceeds_demonstrated"]),
      (10, .turf, ["crosswind_exceeds_demonstrated"]),
      (16, .paved, ["crosswind_exceeds_limit", "crosswind_exceeds_demonstrated"])
    ] as [(Double, SurfaceType, [String])]
  )
  func `is warned about apart from the limit, under the values chosen, with every figure standing`(
    speed: Double,
    surface: SurfaceType,
    expected: [String]
  ) throws {
    try withDemonstratedCrosswind { calculator in
      var request = Commuter.request(headwind: speed, windFrom: 90)
      request.runway = Commuter.runway(surface: surface)
      let (takeoff, landing) = (calculator.takeoff(request), calculator.landing(request))

      for notes in [takeoff.notes, landing.notes] {
        let crosswind = notes.filter { $0.code.hasPrefix("crosswind") }
        #expect(codes(crosswind) == expected)
        #expect(crosswind.allSatisfy { $0.severity == .warning })
      }
      #expect(length(takeoff.results.takeoffRun) != nil)
      #expect(length(landing.results.landingRun) != nil)
    }
  }

  @Test
  func `isn't compared where nothing tells the runway it was demonstrated on`() throws {
    try withDemonstratedCrosswind { calculator in
      let request = Commuter.request(headwind: 13, windFrom: 90, contamination: .drySnow)
      let notes = calculator.takeoff(request).notes
      let unchecked = notes.compactMap { note -> String? in
        guard case .limitNotChecked(let name, _) = note.kind else { return nil }
        return name
      }

      #expect(unchecked.contains("demonstrated-crosswind"))
      #expect(!codes(notes).contains("crosswind_exceeds_demonstrated"))
    }
  }

  @Test
  func `is told apart from the limit among the limitations`() throws {
    try withDemonstratedCrosswind { calculator in
      let limitations = calculator.aircraft.limitations

      #expect(limitations.demonstratedCrosswind(choices: [.runwaySurface: "paved"]) == knots(12))
      #expect(limitations.demonstratedCrosswind(choices: [.runwaySurface: "grass"]) == knots(8))
      #expect(limitations.maxCrosswind(.landing) == nil)
    }
  }
}

/// The commuter's landing ground roll, printed for still air only.
func withStillAirRun(
  editing edit: (URL) throws -> Void = { _ in },
  _ body: (PerformanceCalculator) throws -> Void
) throws {
  try Commuter.withCalculator(
    editing: { package in
      try Fixtures.edit(
        package.appending(path: "manifest.json"),
        "tables",
        setting: [
          "afm/landing/ground-roll.csv": [
            "where": [
              ["variable": "headwind", "operator": "<=", "value": 0],
              ["variable": "tailwind", "operator": "<=", "value": 0]
            ]
          ]
        ]
      )
      try edit(package)
    },
    body
  )
}

@Suite
struct `Still-air lengths` {
  @Test
  func `shows the still-air length in a headwind, factored, and says it is for calm air`() throws {
    try withStillAirRun { calculator in
      var calculator = calculator
      calculator.policies.safetyFactorDry = 1.5
      let calm = calculator.landing(Commuter.request()).results.landingRun
      let report = calculator.landing(Commuter.request(headwind: 8))
      let windy = report.results.landingRun

      #expect(length(windy) == length(calm))
      #expect(windy.isStillAir)
      let still = try note("still_air_length", in: report.notes)
      #expect(still.fields == [.landingRun])
      #expect(still.severity == .warning)
      #expect(!codes(report.notes).contains("no_figure_in_wind"))
    }
  }

  @Test
  func `has no figure in a tailwind, and none to add to a crosswind's`() throws {
    try withStillAirRun { calculator in
      let tail = calculator.landing(Commuter.request(headwind: 8, windFrom: 180))
      let across = Commuter.request(headwind: 8, windFrom: 90)
      let crossed = calculator.landing(across)

      #expect(length(tail.results.landingRun) == nil)
      let refused = try note("no_figure_in_wind", in: tail.notes)
      #expect(refused.kind == .noFigureInWind(.tailwind))
      #expect(length(crossed.results.landingRun) != nil)
      #expect(!crossed.results.landingRun.isStillAir)
    }
  }

  @Test
  func `judges limits on the wind there is`() throws {
    try withStillAirRun { calculator in
      let request = Commuter.request(headwind: 40, windFrom: 60)
      let report = calculator.landing(request)

      #expect(report.results.landingRun.isStillAir)
      #expect(
        report.results.landingRun.exceeded.map(\.variable)
          == report.results.landingDistance.exceeded.map(\.variable)
      )
      #expect(report.results.landingRun.exceeded.map(\.variable) == ["crosswind"])
    }
  }

  @Test
  func `leaves a refusal that isn't for the wind as it is`() throws {
    try withStillAirRun { calculator in
      let report = calculator.landing(Commuter.request(weight: 9000, headwind: 8))

      #expect(length(report.results.landingRun) == nil)
      #expect(!report.results.landingRun.isStillAir)
      #expect(codes(report.notes).contains("offscale_high"))
    }
  }

  @Test
  func `has no figure where the package doesn't say a headwind is the safe side`() throws {
    try withStillAirRun(
      editing: { package in
        try Fixtures.edit(
          package.appending(path: "manifest.json"),
          "variables",
          setting: ["headwind": ["conservative": NSNull()]]
        )
      },
      { calculator in
        let report = calculator.landing(Commuter.request(headwind: 8))

        #expect(length(report.results.landingRun) == nil)
        let refused = try note("no_figure_in_wind", in: report.notes)
        #expect(refused.kind == .noFigureInWind(.headwind))
      }
    )
  }
}
