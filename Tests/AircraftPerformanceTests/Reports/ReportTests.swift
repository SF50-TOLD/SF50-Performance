import Foundation
import MeasurementKit
import RealModule
import Testing

@testable import AircraftPerformance

/// The commuter fixture's runway: 5,000 ft at sea level, heading north.
enum Commuter {
  static func aircraft() throws -> Aircraft { try Fixtures.aircraft("commuter", "afm") }

  static func runway(
    slope: Float = 0,
    surface: SurfaceType = .paved,
    takeoffRun: Double? = nil
  ) -> RunwayInput {
    RunwayInput(
      id: "36",
      elevation: Measurement(value: 0, unit: .feet),
      trueHeading: Measurement(value: 0, unit: .degrees),
      gradient: slope,
      length: Measurement(value: 5000, unit: .feet),
      takeoffRun: takeoffRun.map { Measurement(value: $0, unit: .feet) },
      takeoffDistance: nil,
      landingDistance: nil,
      surfaceType: surface,
      notam: nil,
      airportVariation: Measurement(value: 0, unit: .degrees)
    )
  }

  static func request(
    weight: Double = 2500,
    temperature: Double = 20,
    headwind: Double = 0,
    windFrom: Double = 0,
    slope: Float = 0,
    contamination: Contamination? = nil,
    choices: Choices = [:]
  ) -> RunwayRequest {
    var request = RunwayRequest(
      conditions: Conditions(
        windDirection: Measurement(value: windFrom, unit: .degrees),
        windSpeed: Measurement(value: headwind, unit: .knots),
        temperature: Measurement(value: temperature, unit: .celsius)
      ),
      loadout: Loadout(weight: Measurement(value: weight, unit: .pounds), choices: choices),
      runway: runway(slope: slope)
    )
    request.contamination = contamination
    return request
  }

  static func turfRequest(_ contamination: Contamination?) -> RunwayRequest {
    var request = request(contamination: contamination)
    request.runway = runway(surface: .turf)
    return request
  }

  static func calculator(
    _ policies: PerformancePolicies = PerformancePolicies(),
    reader: TableReaderPreference = .lookup
  ) throws -> PerformanceCalculator {
    PerformanceCalculator(aircraft: try aircraft(), policies: policies, reader: reader)
  }

  /// Makes the height that a landing distance clears an input of its table.
  static func takeScreenAsInput(in package: URL) throws {
    let manifest = package.appending(path: "manifest.json")
    try Fixtures.edit(
      manifest,
      "tables",
      setting: [
        "afm/landing/distance-over-obstacle.csv": [
          "inputs": [["name": "weight", "unit": "lb"], ["name": "obstacle-height", "unit": "ft"]],
          "obstacle": ["input": "obstacle-height", "unit": "ft"],
          "checks": [Any]()
        ]
      ]
    )
    try Fixtures.edit(manifest) { root in
      var variables = root["variables"] as? [String: Any] ?? [:]
      variables["obstacle-height"] = ["role": "input", "units": ["ft"], "conservative": 1]
      root["variables"] = variables
    }
  }

  /// Calls `body` with a calculator for a copy of the fixture whose files `edit` changes.
  static func withCalculator(
    _ policies: PerformancePolicies = PerformancePolicies(),
    reader: TableReaderPreference = .lookup,
    editing edit: (URL) throws -> Void,
    _ body: (PerformanceCalculator) throws -> Void
  ) throws {
    try Fixtures.withCopy(of: "commuter") { copy in
      try edit(copy)
      let aircraft = try Aircraft(
        package: PerformancePackage(directory: copy),
        configuration: "afm"
      )
      try body(PerformanceCalculator(aircraft: aircraft, policies: policies, reader: reader))
    }
  }

  /// Calls `body` with a calculator for a copy of the fixture whose wet landing distance with good
  /// braking is its dry one by a factor for each depth in millimeters, or refused at every depth
  /// where it isn't extracted.
  static func withRequiredFactor(
    byDepth factors: KeyValuePairs<Int, Double>,
    isExtracted: Bool = true,
    _ body: (PerformanceCalculator) throws -> Void
  ) throws {
    let table = "landing/required-factor.csv"
    let rows = factors.map { "0,\($0.key),\($0.value)\n" }.joined()
    try withCalculator(
      editing: { package in
        try write("braking-action,depth,value\n\(rows)", to: table, in: package)
        let manifest = package.appending(path: "manifest.json")
        let braking = ["name": "braking-action", "unit": "index", "values": ["good", "medium"]]
        try Fixtures.edit(
          manifest,
          "tables",
          setting: ["afm/\(table)": ["inputs": [braking, ["name": "depth", "unit": "mm"]]]]
        )
        try Fixtures.edit(manifest) { root in
          var variables = root["variables"] as? [String: Any] ?? [:]
          variables["depth"] = ["role": "input", "units": ["mm"], "conservative": 1]
          root["variables"] = variables
        }
        if !isExtracted {
          try refuse(["required-landing-distance"], as: "unextracted", beyondDepth: 0, in: package)
        }
      },
      body
    )
  }

  /// Calls `body` with a calculator for a copy of the fixture whose required landing distance on a
  /// paved runway is its dry one by a factor for the runway condition code, 1.75 for code 3.
  static func withRequiredFactorByCode(
    _ policies: PerformancePolicies = PerformancePolicies(),
    _ body: (PerformanceCalculator) throws -> Void
  ) throws {
    let table = "landing/required-factor.csv"
    try withCalculator(
      policies,
      editing: { package in
        try write("rwycc,value\n1,2.25\n5,1.25\n6,1\n", to: table, in: package)
        let manifest = package.appending(path: "manifest.json")
        try Fixtures.edit(
          manifest,
          "tables",
          setting: ["afm/\(table)": ["inputs": [["name": "rwycc", "unit": "1"]]]]
        )
        try Fixtures.edit(manifest) { root in
          var variables = root["variables"] as? [String: Any] ?? [:]
          variables["rwycc"] = ["role": "input", "units": ["1"], "conservative": -1]
          root["variables"] = variables
          var combinations = root["combinations"] as? [[String: Any]] ?? []
          combinations[0]["when"] = ["runway-contamination": "dry", "runway-surface": "paved"]
          root["combinations"] = combinations
        }
      },
      body
    )
  }

  /// Calls `body` with a calculator for a copy of the fixture that has no distance over the obstacle
  /// for a takeoff on a wet runway, and may prohibit the takeoff there.
  static func withoutWetTakeoffDistance(
    isProhibited: Bool,
    _ body: (PerformanceCalculator) throws -> Void
  ) throws {
    try withCalculator(
      editing: { package in
        let wet = ["runway-contamination": "wet"]
        try refuse(
          ["takeoff/distance-over-obstacle"],
          as: "unsupported",
          conditions: wet,
          in: package
        )
        if isProhibited { try prohibitContaminatedTakeoff(in: package) }
      },
      body
    )
  }

  /// Calls `body` with a calculator for a copy of the fixture that has no takeoff on a wet runway, by
  /// a refusal of a kind, and may prohibit the takeoff there.
  static func withoutWetTakeoff(
    refusedAs kind: String,
    isProhibited: Bool,
    _ body: (PerformanceCalculator) throws -> Void
  ) throws {
    try withCalculator(
      editing: { package in
        let wet = ["runway-contamination": "wet"]
        try refuse(["takeoff/*"], as: kind, conditions: wet, in: package)
        if isProhibited { try prohibitContaminatedTakeoff(in: package) }
      },
      body
    )
  }

  /// Calls `body` with a calculator for a copy of the fixture whose takeoff lengths for each surface
  /// hold when it is wet too: it describes a wet runway, and has no correction for it.
  static func withTakeoffCoveringWet(_ body: (PerformanceCalculator) throws -> Void) throws {
    try withCalculator(
      editing: { package in
        try Fixtures.edit(package.appending(path: "manifest.json")) { root in
          let modifiers = root["modifiers"] as? [[String: Any]] ?? []
          root["modifiers"] = modifiers.filter { modifier in
            let when = modifier["when"] as? [String: String]
            let isOfTakeoff = (modifier["target"] as? String)?.hasPrefix("takeoff/") == true
            return !isOfTakeoff || when?["runway-contamination"] != "wet"
          }
        }
      },
      body
    )
  }

  /// Adds a limit to a package that approves the takeoff on a dry runway alone.
  private static func prohibitContaminatedTakeoff(in package: URL) throws {
    try limit(
      [
        "name": "approved-contamination", "bounds": "runway-contamination", "side": "among",
        "value": ["dry"], "unit": "",
        "identities": [
          "takeoff/ground-roll", "takeoff/distance-over-obstacle",
          "takeoff/accelerate-stop-distance"
        ]
      ],
      in: package
    )
  }

  /// Adds a refusal of some identities to a package.
  static func refuse(
    _ identities: [String],
    as kind: String,
    conditions: [String: String] = [:],
    beyondDepth depth: Double? = nil,
    in package: URL
  ) throws {
    let beyond = depth.map { ["variable": "depth", "operator": ">", "value": $0] }
    let refusal: [String: Any] = [
      "kind": kind, "conditions": conditions, "identities": identities,
      "reason": "Fixture: no figure", "sources": ["fixture"],
      "where": [beyond].compactMap(\.self)
    ]
    try Fixtures.add([refusal], to: "refusals", of: package)
  }

  /// Calls `body` with a calculator for a copy of the fixture that limits the crosswind in knots on a
  /// dry runway, and may have no takeoff on a wet one.
  static func withDryCrosswindLimit(
    _ crosswind: Double,
    hasWetTakeoff: Bool,
    _ body: (PerformanceCalculator) throws -> Void
  ) throws {
    try withCalculator(
      editing: { package in
        try limit(
          [
            "name": "dry-crosswind", "conditions": ["runway-contamination": "dry"],
            "value": crosswind, "unit": "kt", "bounds": "crosswind"
          ],
          in: package
        )
        if !hasWetTakeoff {
          let wet = ["runway-contamination": "wet"]
          try refuse(["takeoff/*"], as: "unsupported", conditions: wet, in: package)
        }
      },
      body
    )
  }

  /// Adds a limit on the takeoff and landing lengths to a package.
  static func limit(_ limit: [String: Any], in package: URL) throws {
    let declared: [String: Any] = [
      "sources": ["fixture"], "conditions": [String: String](), "side": "maximum",
      "identities": [
        "takeoff/ground-roll", "takeoff/distance-over-obstacle", "landing/ground-roll",
        "landing/distance-over-obstacle"
      ],
      "where": [Any](), "requires": [Any](), "excludes": [Any](), "if_given": true
    ]
    try Fixtures.add([declared.merging(limit) { $1 }], to: "limits", of: package)
  }

  static func write(_ rows: String, to table: String, in package: URL) throws {
    try rows.write(
      to: package.appending(path: "afm").appending(path: table),
      atomically: true,
      encoding: .utf8
    )
  }
}

private func feet(_ value: Double) -> Measurement<UnitLength> {
  Measurement(value: value, unit: .feet)
}

/// A value's number in its unit, for a value that has one.
/// The aircraft's identities among those of some figures. A gradient found from a rate isn't one.
private func shown(_ figures: [any ReportedFigure], of aircraft: Aircraft) -> Set<Identity> {
  aircraft.identities.intersection(figures.map(\.identity))
}

private func number<Unit: Dimension>(_ value: Value<Measurement<Unit>>) -> Double? {
  switch value {
    case .value(let measurement), .valueWithUncertainty(let measurement, _): measurement.value
    default: nil
  }
}

private func isClose(_ value: Double?, to expected: Double) -> Bool {
  value?.isApproximatelyEqual(to: expected, absoluteTolerance: 1e-6) == true
}

@Suite
struct `Report figures` {
  @Test(arguments: [
    (Refusal.Kind.outsideEnvelope(.below), Value<Double>.offscaleLow(clamped: nil)),
    (.outsideEnvelope(.above), .offscaleHigh(clamped: nil)),
    (.outsideEnvelope(.within), .offscaleHigh(clamped: nil)),
    (.noData, .notAvailable),
    (.unsupportedSelection, .notAvailable),
    (.unextractedSelection, .notAvailable),
    (.ineffectiveSelection, .notAvailable),
    (.limit(name: "maximum-tailwind"), .invalid),
    (.choiceRequired(axis: "braking-action", values: ["good"]), .invalid),
    (.unselected(axes: ["braking-action"]), .invalid),
    (.invalid, .invalid),
    (.invalidPackage, .invalid)
  ])
  func `gives a refusal its value`(kind: Refusal.Kind, expected: Value<Double>) {
    let figure = Figure(
      .takeoffGroundRoll,
      refusal: Refusal(kind, "Refused"),
      choices: nil,
      unreadInputs: []
    )

    #expect(Value(figure: figure, uncertainty: 0) == expected)
  }

  @Test(
    arguments: [
      (false, false, nil, 1.1),
      (false, false, Contamination.wetRunway, 1.1),
      (false, false, .rwyCC(6), 1.1),
      (false, false, .rwyCC(3), 1.5),
      (false, false, .drySnow, 1.5),
      (false, true, .wetRunway, 1.5),
      (true, false, .rwyCC(3), nil)
    ] as [(Bool, Bool, Contamination?, Double?)]
  )
  func `chooses a length's safety factor`(
    readsCode: Bool,
    isMarked: Bool,
    contamination: Contamination?,
    factor: Double?
  ) {
    let policies = PerformancePolicies(safetyFactorDry: 1.1, safetyFactorContaminated: 1.5)

    #expect(
      policies.safetyFactor(
        readsConditionCode: readsCode,
        isMarked: isMarked,
        contamination: contamination
      ) == factor
    )
  }

  @Test
  func `adds the approach additive to a landing before the safety factor`() throws {
    let calculator = try Commuter.calculator(
      PerformancePolicies(
        safetyFactorDry: 1.5,
        VREFAdditive: Measurement(value: 7, unit: .knots)
      )
    )
    let results = calculator.landing(Commuter.request()).results
    let distance = results.landingDistance

    #expect(isClose(number(results.Vref.value), to: 77))
    #expect(isClose(number(distance.value), to: 1800 * 1.2 * 1.5))
    #expect(distance.policies.map(\.kind) == [.VREFAdditive, .safetyFactor])
    #expect(distance.supporting.map(\.identity) == [.landingSpeedVref])
    #expect(results.approachSpeed.policies.isEmpty)
  }

  @Test
  func `doesn't mark a wet landing's length for a reference speed that has no wet one`() throws {
    let calculator = try Commuter.calculator(
      PerformancePolicies(VREFAdditive: Measurement(value: 7, unit: .knots))
    )
    let results = calculator.landing(Commuter.request(contamination: .wetRunway)).results

    #expect(isClose(number(results.landingRun.value), to: 1000 * 1.15 * 1.2))
    #expect(results.landingRun.runwayCondition.isEmpty)
    #expect(results.Vref.runwayCondition == [.runwayConditionNotApplied(.wetRunway)])
  }

  @Test(arguments: [(6, [PolicyStep.Kind.safetyFactor]), (3, [])] as [(UInt8, [PolicyStep.Kind])])
  func `takes a length read by a condition code to carry its margin, but for a dry runway's`(
    code: UInt8,
    policies: [PolicyStep.Kind]
  ) throws {
    try Commuter.withCalculator(
      PerformancePolicies(safetyFactorDry: 1.5, safetyFactorContaminated: 2),
      editing: { package in
        try Commuter.write(
          "weight,rwycc,value\n2000,1,1800\n2000,6,900\n3000,1,2400\n3000,6,1200\n",
          to: "landing/ground-roll.csv",
          in: package
        )
        let manifest = package.appending(path: "manifest.json")
        let inputs = [["name": "weight", "unit": "lb"], ["name": "rwycc", "unit": "1"]]
        try Fixtures.edit(
          manifest,
          "tables",
          setting: ["afm/landing/ground-roll.csv": ["inputs": inputs]]
        )
        try Fixtures.edit(manifest) { root in
          var variables = root["variables"] as? [String: Any] ?? [:]
          variables["rwycc"] = ["role": "input", "units": ["1"], "conservative": -1]
          root["variables"] = variables
        }
      },
      { calculator in
        let run = calculator.landing(Commuter.request(contamination: .rwyCC(code)))
          .results.landingRun

        #expect(run.policies.map(\.kind) == policies)
        #expect(run.runwayCondition.isEmpty)
      }
    )
  }

  @Test
  func `leaves landing lengths alone where there is no reference speed to add to`() throws {
    let calculator = try Commuter.calculator(
      PerformancePolicies(VREFAdditive: Measurement(value: 7, unit: .knots))
    )
    let results = calculator.landing(Commuter.request(weight: 3200)).results

    #expect(number(results.Vref.value) == nil)
    #expect(results.landingRun.policies.isEmpty)
  }

  @Test
  func `derives a climb gradient as estimated, keeping its operands' warnings`() throws {
    let report = try Commuter.calculator().takeoff(
      Commuter.request(contamination: .wetRunway)
    )
    let gradient = report.results.takeoffClimbGradient
    // 900 ft/min over 85 KCAS at sea level and 20 °C.
    let perMinute = 900 * 60.0 / (6076.12 * 85 * (293.15 / 288.15).squareRoot())

    let value = try #require(number(gradient.value))
    #expect(value.isApproximatelyEqual(to: perMinute * 100, absoluteTolerance: 0.02))
    #expect(gradient.statuses.contains(.estimated))
    #expect(gradient.figure == nil)
    #expect(
      gradient.figures.map(\.identity) == [.takeoffClimbRate, "takeoff/speed-climb"]
    )
    #expect(
      gradient.runwayCondition == report.results.takeoffClimbRate.runwayCondition
    )
    #expect(!gradient.runwayCondition.isEmpty)
    #expect(gradient.breakdown?.adjustments.map(\.kind) == [.gradientFromRate])
  }

  @Test
  func `shows a climb gradient that the package gives only by a combination`() throws {
    try Commuter.withCalculator(
      editing: { package in
        try Fixtures.edit(package.appending(path: "manifest.json")) { root in
          let combinations = root["combinations"] as? [[String: Any]] ?? []
          root["combinations"] =
            combinations + [
              [
                "name": "takeoff-climb-gradient", "label": "takeoff-climb-gradient",
                "produces": "takeoff/climb-gradient",
                "of": ["takeoff/climb-rate", "takeoff/speed-climb"], "rule": "ratio",
                "coefficient": 0.85, "unit": "percent", "status": "approved"
              ]
            ]
        }
      },
      { calculator in
        var request = Commuter.request()
        request.obstacle = Obstacle(
          height: Measurement(value: 45, unit: .feet),
          distanceFromDepartureEnd: Measurement(value: 1000, unit: .feet)
        )
        let report = calculator.takeoff(request)
        let gradient = report.results.takeoffClimbGradient

        // 900 ft/min over 85 KIAS, by the coefficient.
        #expect(gradient.value == .value(Measurement(value: 9, unit: .percent)))
        #expect(gradient.figure?.value == 9)
        #expect(report.climbRequirement != nil)
        #expect(!report.notes.map(\.code).contains("insufficient_climb_gradient"))
      }
    )
  }

  @Test
  func `shows the longest length given for the condition, on the factor for it`() throws {
    let calculator = try Commuter.calculator(
      PerformancePolicies(safetyFactorContaminated: 1.5)
    )
    let request = Commuter.request(
      contamination: .waterOrSlush(depth: Measurement(value: 0.01, unit: .meters)),
      choices: ["braking-action": "good"]
    )
    let distance = calculator.landing(request).results.landingDistance

    #expect(distance.identity == "required-landing-distance")
    #expect(isClose(number(distance.value), to: 2880 * 1.5))
    #expect(distance.supporting.map(\.identity) == [.landingDistanceOverObstacle])
    #expect(distance.runwayCondition.isEmpty)
    #expect(distance.breakdown?.base == 1800)
  }

  @Test
  func `shows the length given for the condition where the principal one isn't in the package`()
    throws
  {
    try Commuter.withCalculator(
      editing: { package in
        try Commuter.refuse(
          ["landing/distance-over-obstacle"],
          as: "unextracted",
          conditions: ["runway-contamination": "water"],
          in: package
        )
      },
      { calculator in
        let request = Commuter.request(
          contamination: .waterOrSlush(depth: Measurement(value: 0.01, unit: .meters)),
          choices: ["braking-action": "good"]
        )
        let distance = calculator.landing(request).results.landingDistance

        #expect(distance.identity == "required-landing-distance")
        #expect(isClose(number(distance.value), to: 2880))
      }
    )
  }

  /// Equations may take the ground roll on grass from the distance, and the distance on a slope from
  /// the ground roll.
  @Test
  func `shows the condition's length where equations compute the principal ones from each other`()
    throws
  {
    try Commuter.withCalculator(
      editing: { package in
        try Fixtures.edit(package.appending(path: "manifest.json")) { root in
          let modifiers = root["modifiers"] as? [[String: Any]] ?? []
          let bases = [
            "landing-ground-roll-grass": "landing/distance-over-obstacle",
            "landing-distance-over-obstacle-uphill": "landing/ground-roll"
          ]
          root["modifiers"] = modifiers.map { modifier in
            guard let base = (modifier["name"] as? String).flatMap({ bases[$0] }) else {
              return modifier
            }
            let basis: [String: Any] = ["table": base, "after_stage": 0, "pinned": [String: Any]()]
            return modifier.merging(["reader": "equation", "basis": basis]) { $1 }
          }
        }
      },
      { calculator in
        let request = Commuter.request(
          contamination: .waterOrSlush(depth: Measurement(value: 0.01, unit: .meters)),
          choices: ["braking-action": "good"]
        )
        let distance = calculator.landing(request).results.landingDistance

        #expect(distance.identity == "required-landing-distance")
      }
    )
  }

  @Test
  func `lists no length that a package keeps for its own use from another runway`() throws {
    try Commuter.withCalculator(
      editing: { package in
        try Fixtures.edit(package.appending(path: "manifest.json")) { root in
          let combinations = root["combinations"] as? [[String: Any]] ?? []
          root["combinations"] =
            combinations
            + ["dry-landing-run", "abnormal-landing-run"].map { name in
              [
                "name": name, "label": name, "produces": name,
                "of": ["landing/ground-roll"], "rule": "sum", "status": "approved",
                "sources": ["fixture"], "under": ["runway-contamination": "dry"]
              ]
            }
          let modifiers = root["modifiers"] as? [[String: Any]] ?? []
          root["modifiers"] =
            modifiers + [
              modifiers[0].merging(
                ["name": "abnormal-landing-run-headwind", "target": "abnormal-landing-run"]
              ) { $1 }
            ]
        }
      },
      { calculator in
        let request = Commuter.request(
          contamination: .wetRunway,
          choices: ["braking-action": "good"]
        )
        let others = calculator.landing(request).results.otherLengths.map(\.identity)

        #expect(others.contains("landing/unfactored-distance"))
        #expect(others.contains("abnormal-landing-run"))
        #expect(!others.contains("dry-landing-run"))
      }
    )
  }

  @Test
  func `keeps the dry length, marked, where the condition's is no longer`() throws {
    try Commuter.withCalculator(
      editing: { package in
        try Commuter.write(
          "braking-action,value\n0,1.0\n1,1.0\n",
          to: "landing/required-factor.csv",
          in: package
        )
      },
      { calculator in
        let request = Commuter.request(
          contamination: .wetRunway,
          choices: ["braking-action": "good"]
        )
        let results = calculator.landing(request).results

        #expect(results.landingDistance.identity == .landingDistanceOverObstacle)
        #expect(
          results.landingDistance.runwayCondition == [.runwayConditionNotApplied(.wetRunway)]
        )
        #expect(
          results.otherLengths.map(\.identity)
            == ["landing/unfactored-distance", "required-landing-distance"]
        )
      }
    )
  }

  @Test
  func `asks for the choice the condition's length waits for, until it is made`() throws {
    let calculator = try Commuter.calculator()
    let report = calculator.landing(Commuter.request(contamination: .wetRunway))

    #expect(report.results.landingDistance.value == .invalid)
    #expect(report.questions.map(\.axis) == ["braking-action"])
    #expect(report.questions.first?.values == ["good", "medium"])
    #expect(report.questions.first?.fields == [.landingDistance])
    #expect(report.choices != nil)

    let answered = calculator.landing(
      Commuter.request(contamination: .wetRunway, choices: ["braking-action": "medium"])
    )
    #expect(answered.questions.isEmpty)
    #expect(isClose(number(answered.results.landingDistance.value), to: 3600))
  }

  @Test
  func `asks for the input the condition's length lacks rather than showing the dry one`() throws {
    try Commuter.withRequiredFactor(byDepth: [2: 1.6, 6: 2]) { calculator in
      let wet = Commuter.request(contamination: .wetRunway, choices: ["braking-action": "good"])
      let report = calculator.landing(wet)
      let distance = report.results.landingDistance
      let missing = report.notes.filter { $0.code == "missing_input" }

      #expect(missing.map(\.kind) == [.missingInput(.depth)])
      #expect(missing.map(\.fields) == [[.landingDistance]])
      #expect(distance.identity == "required-landing-distance")
      #expect(distance.value == .invalid)
      #expect(distance.figure?.refusal?.missingInput == "depth")
      #expect(distance.runwayCondition.isEmpty)

      var told = wet
      told.loadout.additionalInputs.set(.depth, Measurement(value: 4, unit: UnitLength.millimeters))
      let answered = calculator.landing(told).results.landingDistance
      #expect(isClose(number(answered.value), to: 1800 * 1.8))
    }
  }

  @Test
  func `keeps the limits on the principal length where the condition's lacks an input`() throws {
    try Commuter.withRequiredFactor(byDepth: [2: 1.6, 6: 2]) { calculator in
      let request = Commuter.request(
        weight: 2950,
        contamination: .wetRunway,
        choices: ["braking-action": "good"]
      )
      let distance = calculator.landing(request).results.landingDistance

      #expect(distance.figure?.refusal?.missingInput == "depth")
      #expect(distance.exceeded.map(\.name) == ["maximum-landing-weight"])
    }
  }

  @Test
  func `keeps the dry length where the condition's has no data at any depth`() throws {
    try Commuter.withRequiredFactor(byDepth: [2: 1.6, 6: 2], isExtracted: false) { calculator in
      let request = Commuter.request(
        contamination: .wetRunway,
        choices: ["braking-action": "good"]
      )
      let distance = calculator.landing(request).results.landingDistance

      #expect(distance.identity == .landingDistanceOverObstacle)
      #expect(isClose(number(distance.value), to: 1800))
      #expect(distance.runwayCondition == [.runwayConditionNotApplied(.wetRunway)])
    }
  }

  @Test
  func `has a dry length to compare with where dry implies another choice than the one made`()
    throws
  {
    try Commuter.withCalculator(
      editing: { package in
        try Fixtures.edit(
          package.appending(path: "manifest.json"),
          "variations",
          setting: [
            "runway-contamination": [
              "values": [
                "dry": [
                  "label": "Dry",
                  "implies": ["braking-action": "good"],
                  "effectivity": [Any]()
                ],
                "wet": ["label": "Wet", "implies": [String: String](), "effectivity": [Any]()],
                "water": [
                  "label": "Water",
                  "implies": ["runway-surface": "paved"],
                  "effectivity": [Any]()
                ]
              ]
            ]
          ]
        )
        try Fixtures.edit(package.appending(path: "manifest.json")) { root in
          var refusals = root["refusals"] as? [Any] ?? []
          refusals.append(
            [
              "kind": "unsupported",
              "conditions": ["runway-contamination": "wet"],
              "identities": ["landing/distance-over-obstacle"],
              "reason": "Fixture: no landing data for a wet runway",
              "sources": ["fixture"]
            ] as [String: Any]
          )
          root["refusals"] = refusals
          var configurations = root["configurations"] as? [String: [String: Any]] ?? [:]
          configurations["afm"]?["refusals"] = Array(refusals.indices)
          root["configurations"] = configurations
        }
      },
      { calculator in
        let request = Commuter.request(
          contamination: .wetRunway,
          choices: ["braking-action": "medium"]
        )
        let runway = try RunwayConditionResolver()
          .resolve(
            surface: .paved,
            contamination: request.contamination,
            phase: .landing,
            for: calculator.aircraft,
            given: request.loadout.choices
          )
          .get()
        let calculation = Calculation(
          aircraft: calculator.aircraft,
          loadout: request.loadout,
          environment: EnvironmentInputs(
            runway: request.runway,
            conditions: request.conditions,
            windGust: nil,
            obstacleHeight: nil
          ),
          limits: .warn,
          runway: runway
        )
        let wet = calculation.evaluate(.landingDistanceOverObstacle)

        #expect(calculation.dryComputation(beside: wet, runway, from: nil).figure.value == 1800)
      }
    )
  }

  @Test(
    arguments: [
      .value(feet(500)), .valueWithUncertainty(feet(500), uncertainty: feet(20)),
      .offscaleHigh(clamped: feet(500)), .offscaleLow(clamped: feet(500)),
      .offscaleHigh(clamped: nil), .invalid
    ] as [Value<Measurement<UnitLength>>]
  )
  func `shows a value given without a package's figure, and no breakdown`(
    value: Value<Measurement<UnitLength>>
  ) {
    let figure = ReportFigure(field: .landingRun, identity: .landingGroundRoll, value: value)

    #expect(figure.value == value)
    #expect(figure.breakdown == nil)
  }

  @Test
  func `lists every identity that a report shows`() throws {
    let calculator = try Commuter.calculator()
    let request = Commuter.request(
      contamination: .waterOrSlush(depth: Measurement(value: 0.01, unit: .meters)),
      choices: ["braking-action": "good"]
    )
    let takeoff = calculator.takeoff(request).results
    let landing = calculator.landing(request).results
    let answer = try #require(landing.meetsGoAroundClimbGradient.identity)

    let aircraft = calculator.aircraft
    #expect(calculator.takeoffIdentities.isSuperset(of: shown(takeoff.reported, of: aircraft)))
    #expect(calculator.takeoffIdentities.contains("takeoff/climb-limit-weight"))
    #expect(!calculator.takeoffIdentities.contains("takeoff/demonstrated-crosswind"))
    #expect(calculator.landingIdentities.isSuperset(of: shown(landing.reported, of: aircraft)))
    #expect(calculator.landingIdentities.contains(answer))
    #expect(calculator.landingIdentities.contains("required-landing-distance"))
    #expect(!calculator.landingIdentities.contains("landing/required-factor"))
  }

  @Test
  func `tells a limit weight without a limit from one that isn't known`() throws {
    let calculator = try Commuter.calculator()
    func limit(at temperature: Double) throws -> LimitWeight {
      let report = calculator.takeoff(Commuter.request(temperature: temperature))
      return try #require(report.results.limitWeights.first)
    }

    let none = try limit(at: 10)
    #expect(none.standing == .noLimit)
    #expect(none.figure.value == .notAvailable)
    #expect(none.figure.breakdown == nil)

    let unknown = try limit(at: 45)
    #expect(unknown.standing == .unavailable)
    #expect(unknown.figure.value == .offscaleHigh(clamped: nil))

    #expect(try limit(at: 30).standing == .limits)
  }

  @Test
  func `gives an equation's figure its uncertainty, scaled by the safety factor`() throws {
    let calculator = try Commuter.calculator(
      PerformancePolicies(safetyFactorDry: 1.5),
      reader: .preferEquation
    )
    let run = calculator.takeoff(Commuter.request()).results.takeoffRun
    guard case .valueWithUncertainty(let value, let uncertainty) = run.value else {
      Issue.record("\(run.value)")
      return
    }

    #expect(isClose(value.value, to: 1104 * 1.5))
    #expect(isClose(uncertainty.value, to: 4 * 1.5))
  }

  @Test
  func `breaks a length down by what adjusted it`() throws {
    let calculator = try Commuter.calculator(PerformancePolicies(safetyFactorContaminated: 1.5))
    let request = Commuter.request(headwind: 10, slope: 0.01, contamination: .wetRunway)
    let breakdown = try #require(calculator.takeoff(request).results.takeoffRun.breakdown)

    #expect(breakdown.base == 1100)
    #expect(breakdown.unit == "ft")
    #expect(breakdown.adjustments.map(\.kind) == [.headwind, .uphillSlope, .contamination])
    #expect(breakdown.components.isEmpty)
  }

  @Test
  func `reads a distance to the greatest screen a table takes as an input`() throws {
    try Commuter.withCalculator(
      editing: { package in
        try Commuter.takeScreenAsInput(in: package)
        try Commuter.write(
          "weight,obstacle-height,value\n2000,0,1000\n2000,50,1600\n3000,0,1400\n3000,50,2000\n",
          to: "landing/distance-over-obstacle.csv",
          in: package
        )
      },
      { calculator in
        var request = Commuter.request()
        request.obstacle = Obstacle(
          height: Measurement(value: 10, unit: .feet),
          distanceFromDepartureEnd: Measurement(value: 100, unit: .feet)
        )
        let distance = calculator.landing(request).results.landingDistance

        #expect(isClose(number(distance.value), to: 1800))
        #expect(distance.assumedScreen == Measurement(value: 50, unit: .feet))
      }
    )
  }

  @Test
  func `gives no distance from a missing table that takes the screen as an input`() throws {
    try Commuter.withCalculator(
      editing: { package in
        try Commuter.takeScreenAsInput(in: package)
        try FileManager.default.removeItem(
          at: package.appending(path: "afm/landing/distance-over-obstacle.csv")
        )
      },
      { calculator in
        let report = calculator.landing(Commuter.request())

        #expect(number(report.results.landingRun.value) != nil)
        #expect(report.results.landingDistance.figure?.refusal?.kind == .invalidPackage)
        #expect(report.notes.contains { $0.code == "no_figure" && $0.fields == [.landingDistance] })
      }
    )
  }

  @Test
  func `lists what the aircraft doesn't define and answers its go-around`() throws {
    let calculator = try Commuter.calculator()
    let landing = calculator.landing(Commuter.request())
    let heavy = calculator.landing(Commuter.request(weight: 2900))

    #expect(landing.unavailableFields == [.landingFieldLength])
    #expect(
      calculator.takeoff(Commuter.request()).unavailableFields
        == [.takeoffFieldLength, .accelerateGoDistance]
    )
    #expect(landing.results.meetsGoAroundClimbGradient.value == .value(true))
    #expect(heavy.results.meetsGoAroundClimbGradient.value == .value(false))
    #expect(RunwayPerformance(landing).distance == landing.results.landingDistance.value)
  }

  @Test
  func `answers the go-around read by an equation`() throws {
    try Commuter.withCalculator(
      reader: .preferEquation,
      editing: { package in
        try Fixtures.edit(
          package.appending(path: "manifest.json"),
          "tables",
          setting: ["afm/go-around/climb-gradient-met.csv": ["equation": "climb-gradient-met"]]
        )
        let equation: [String: Any] = [
          "version": "1.0", "name": "climb-gradient-met", "type": "constant",
          "variables": [String](), "uncertainty_key": "afm/go-around/climb-gradient-met",
          "equation": ["value": 1]
        ]
        try JSONSerialization.data(withJSONObject: equation)
          .write(to: package.appending(path: "afm/regressions/climb-gradient-met.json"))
      },
      { calculator in
        let answer = calculator.landing(Commuter.request()).results.meetsGoAroundClimbGradient

        #expect(answer.value == .value(true))
        #expect(answer.figure?.reader == .equation)
      }
    )
  }

  @Test
  func `warns of the limits a request is beyond where the aircraft has nothing for the runway`()
    throws
  {
    let request = Commuter.request(weight: 3200, contamination: .drySnow)
    let run = try Commuter.calculator().takeoff(request).results.takeoffRun

    #expect(run.value == .notAvailable)
    #expect(run.exceeded.map(\.name) == ["maximum-takeoff-weight"])
  }

  @Test(arguments: [
    (Contamination.drySnow, 5, [true]), (.drySnow, 20, [true]), (.rwyCC(3), 5, [true]),
    (.rwyCC(3), 20, [true]), (.wetRunway, 20, []), (nil, 5, []), (nil, 20, [false])
  ])
  func `doesn't judge a limit for a dry runway where nothing tells the runway's condition`(
    contamination: Contamination?,
    crosswind: Double,
    isUndetermined: [Bool]
  ) throws {
    try Commuter.withDryCrosswindLimit(10, hasWetTakeoff: true) { calculator in
      let request = Commuter.request(
        headwind: crosswind,
        windFrom: 90,
        contamination: contamination
      )
      let run = calculator.takeoff(request).results.takeoffRun
      let judged = run.exceeded.filter { $0.name == "dry-crosswind" }

      #expect(judged.map(\.isUndetermined) == isUndetermined)
    }
  }

  @Test
  func `doesn't judge a limit for a dry runway on a condition code the aircraft can't take`()
    throws
  {
    try Commuter.withDryCrosswindLimit(10, hasWetTakeoff: false) { calculator in
      let request = Commuter.request(headwind: 20, windFrom: 90, contamination: .rwyCC(3))
      let run = calculator.takeoff(request).results.takeoffRun
      let judged = run.exceeded.filter { $0.name == "dry-crosswind" }

      #expect(run.runwayCondition == [.runwayConditionNotApplied(.rwyCC(3))])
      #expect(judged.map(\.isUndetermined) == [true])
    }
  }

  @Test
  func `gives a landing on a condition code only the lengths read by it, and says why`() throws {
    try Commuter.withRequiredFactorByCode(
      PerformancePolicies(safetyFactorContaminated: 1.5)
    ) { calculator in
      let request = Commuter.request(contamination: .rwyCC(3))
      let report = calculator.landing(request)
      let run = report.results.landingRun
      let refused = report.notes.filter { $0.code == "no_length_for_condition" }

      #expect(isClose(number(report.results.landingDistance.value), to: 1800 * 1.75))
      #expect(run.value == .notAvailable)
      #expect(run.figure?.value == nil)
      #expect(run.runwayCondition.isEmpty)
      #expect(refused.map(\.kind) == [.noLengthForCondition(.rwyCC(3), .notByConditionCode)])
      #expect(refused.map(\.fields) == [[.landingRun]])
      #expect(number(report.results.approachSpeed.value) != nil)
      #expect(
        NoteCoverage(notes: report.notes, package: calculator.aircraft.package).missing(
          from: report.results.everyFigure
        ).isEmpty
      )

      let takeoff = calculator.takeoff(request).results.takeoffRun
      #expect(isClose(number(takeoff.value), to: 1100 * 1.5))
      #expect(takeoff.runwayCondition == [.runwayConditionNotApplied(.rwyCC(3))])
    }
  }

  @Test(
    arguments: [
      (.turf, 3, 2500, 0), (.turf, 3, 4000, 0), (.turf, 3, 2500, 20), (.paved, 0, 2500, 0)
    ] as [(SurfaceType, UInt8, Double, Double)]
  )
  func `gives no landing length on a condition code where none is read by it, whatever else fails`(
    surface: SurfaceType,
    code: UInt8,
    weight: Double,
    windFrom: Double
  ) throws {
    try Commuter.withRequiredFactorByCode { calculator in
      var request = Commuter.request(
        weight: weight,
        windFrom: windFrom,
        contamination: .rwyCC(code)
      )
      request.runway = Commuter.runway(surface: surface)
      let report = calculator.landing(request)
      let refused = report.notes.filter { $0.code == "no_length_for_condition" }

      #expect(report.results.landingDistance.value == .notAvailable)
      #expect(report.results.landingRun.value == .notAvailable)
      #expect(refused.map(\.fields) == [[.landingRun, .landingDistance]])
      #expect(report.notes.contains { $0.code == "runway_not_checked" })
    }
  }

  @Test
  func `notes the value it took for a wet code on turf`() throws {
    let calculator = PerformanceCalculator(
      aircraft: try Fixtures.aircraft("metric-twin", "standard")
    )
    var request = Commuter.request(
      weight: 3900,
      contamination: .rwyCC(5),
      choices: ["runway-surface": "short-grass", "tires": "large", "propeller": "three-blade"]
    )
    request.runway = Commuter.runway(surface: .turf)

    let report = calculator.takeoff(request)
    let note = try #require(report.notes.first { $0.code == "assumed_runway_value" })

    #expect(note.severity == .info)
    #expect(note.fields.contains(.takeoffRun))
    #expect(note.message() == "The runway condition code was taken as “Wet grass”.")
    let coverage = NoteCoverage(notes: report.notes, package: calculator.aircraft.package)
    #expect(coverage.missing(from: report.results.everyFigure).isEmpty)
    #expect(coverage.unfounded(by: report.results.everyFigure).isEmpty)
  }

  @Test(arguments: [("unsupported", true), ("unextracted", false), ("unsupported", false)])
  func `gives a wet code on turf the lengths of a wet runway, and why it has none`(
    refusal: String,
    isProhibited: Bool
  ) throws {
    try Commuter.withoutWetTakeoff(refusedAs: refusal, isProhibited: isProhibited) { calculator in
      let code = calculator.takeoff(Commuter.turfRequest(.rwyCC(5)))
      let wet = calculator.takeoff(Commuter.turfRequest(.wetRunway))
      let isRefused = isProhibited || refusal == "unextracted"

      #expect((number(code.results.takeoffRun.value) == nil) == isRefused)
      #expect(code.results.takeoffRun.value == wet.results.takeoffRun.value)
      #expect(code.results.takeoffDistance.value == wet.results.takeoffDistance.value)
      #expect(code.notes.map(\.code) == wet.notes.map(\.code))
    }
  }

  @Test
  func `takes a grass length that covers wet grass as the one for it, unmarked as unapplied`()
    throws
  {
    try Commuter.withTakeoffCoveringWet { calculator in
      let dry = calculator.takeoff(Commuter.turfRequest(nil)).results.takeoffRun
      let code = calculator.takeoff(Commuter.turfRequest(.rwyCC(5))).results.takeoffRun
      let wet = calculator.takeoff(Commuter.turfRequest(.wetRunway)).results.takeoffRun

      #expect(number(dry.value) != nil)
      #expect(code.value == dry.value)
      #expect(wet.value == dry.value)
      #expect(code.runwayCondition == [.runwayConditionUnchanged])
      #expect(wet.runwayCondition == [.runwayConditionUnchanged])
      #expect(code.figure?.assumedRunwayValue?.label == "Wet")
    }
  }

  @Test(arguments: [("unsupported", true), ("unextracted", false), ("unsupported", false)])
  func `gives a code below wet's on turf a length only where nothing in the manual bears on it`(
    refusal: String,
    isProhibited: Bool
  ) throws {
    try Commuter.withoutWetTakeoff(refusedAs: refusal, isProhibited: isProhibited) { calculator in
      let report = calculator.takeoff(Commuter.turfRequest(.rwyCC(3)))
      let run = report.results.takeoffRun
      let isDry = !isProhibited && refusal == "unsupported"

      #expect((number(run.value) != nil) == isDry)
      #expect(run.runwayCondition == (isDry ? [.runwayConditionNotApplied(.rwyCC(3))] : []))
      #expect(
        report.notes.contains {
          $0.kind
            == .noLengthForCondition(.rwyCC(3), .prohibited(limit: "approved-contamination"))
        } == isProhibited
      )
    }
  }

  @Test(arguments: [Contamination.rwyCC(6), .wetRunway])
  func `keeps the landing run where the condition is no code below a dry runway's`(
    contamination: Contamination
  ) throws {
    try Commuter.withRequiredFactorByCode { calculator in
      let results = calculator.landing(Commuter.request(contamination: contamination)).results

      #expect(number(results.landingRun.value) != nil)
      #expect(number(results.landingDistance.value) != nil)
    }
  }

  @Test
  func `gives no dry length for a condition a limit prohibits, but keeps the condition's own`()
    throws
  {
    try Commuter.withoutWetTakeoffDistance(isProhibited: true) { calculator in
      let report = calculator.takeoff(Commuter.request(contamination: .wetRunway))
      let results = report.results
      let refused = report.notes.filter { $0.code == "no_length_for_condition" }

      #expect(isClose(number(results.takeoffRun.value), to: 1100 * 1.1))
      #expect(results.takeoffRun.exceeded.map(\.name) == ["approved-contamination"])
      #expect(results.takeoffDistance.value == .notAvailable)
      #expect(results.accelerateStopDistance.value == .notAvailable)
      #expect(results.accelerateStopDistance.figure?.value == nil)
      #expect(
        refused.map(\.kind) == [
          .noLengthForCondition(.wetRunway, .prohibited(limit: "approved-contamination"))
        ]
      )
      #expect(refused.map(\.fields) == [[.takeoffDistance, .accelerateStopDistance]])
      #expect(!report.notes.contains { $0.code == "no_figure" })
      #expect(report.notes.contains { $0.code == "limit_exceeded" })
    }
  }

  @Test
  func `gives the dry length, marked, for a condition no limit prohibits`() throws {
    try Commuter.withoutWetTakeoffDistance(isProhibited: false) { calculator in
      let results = calculator.takeoff(Commuter.request(contamination: .wetRunway)).results

      for length in [results.takeoffDistance, results.accelerateStopDistance] {
        #expect(number(length.value) != nil)
        #expect(length.runwayCondition == [.runwayConditionNotApplied(.wetRunway)])
      }
    }
  }

  @Test
  func `takes no part of a distance for the condition's length`() throws {
    let lengths = ConditionLengths(try Fixtures.aircraft("trainer", "poh"))

    #expect(lengths.candidates.values.allSatisfy { !$0.contains("takeoff/air-distance") })
  }
}
