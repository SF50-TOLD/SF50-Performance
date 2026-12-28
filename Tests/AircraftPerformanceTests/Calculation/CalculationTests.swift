import Foundation
import MeasurementKit
import RealModule
import Testing

@testable import AircraftPerformance

@Suite
struct `Figures` {
  private func calculation(
    _ name: String,
    _ configuration: ConfigurationID,
    choices: Choices = [:],
    limits: LimitPolicy = .warn,
    _ inputs: [Variable: Double]
  ) throws -> Calculation {
    Calculation(
      aircraft: try Fixtures.aircraft(name, configuration),
      choices: choices,
      inputs: self.inputs(inputs),
      limits: limits
    )
  }

  /// Numbers for variables that have no unit, and measurements in the fixtures' units for the rest.
  private func inputs(_ values: [Variable: Double]) -> Inputs {
    let units: [Variable: Dimension] = [
      .weight: UnitMass.pounds, .altitude: UnitLength.feet, .headwind: UnitSpeed.knots,
      .temperature: UnitTemperature.celsius, .isaDeviation: UnitTemperature.fahrenheit,
      .gustFactor: UnitSpeed.knots, .tailwind: UnitSpeed.knots, .slope: UnitSlope.percent,
      .depth: UnitLength.inches, "cover-depth": UnitLength.inches, "runway-length": UnitLength.feet
    ]
    var inputs = Inputs()
    for (variable, value) in values {
      if let unit = units[variable] {
        inputs.set(variable, Measurement(value: value, unit: unit))
      } else {
        inputs.set(variable, number: value)
      }
    }
    return inputs
  }

  @Test
  func `lists the corrections a value passed through, in order`() throws {
    let figure = try calculation(
      "trainer",
      "poh",
      choices: ["flaps": "ten"],
      [.weight: 2000, .temperature: 10, .headwind: 10, .tailwind: 0]
    )
    .evaluate(.takeoffGroundRoll)

    #expect(
      figure.contributions.map(\.source) == [
        .modifier(name: "headwind", stage: 1, operation: .fraction, driver: .headwind),
        .modifier(name: "light-weight", stage: 2, operation: .scale, driver: nil)
      ]
    )
    #expect(figure.contributions.first?.after == figure.contributions.last?.before)
    #expect(figure.contributions.last?.after == figure.value)
    #expect(figure.tables == ["poh/takeoff/ground-roll.csv"])
    #expect(figure.unit == "ft")
  }

  @Test
  func `carries each equation's typical error through a product and a sum`() throws {
    try Fixtures.withCopy(of: "trainer") { directory in
      try giveAnEquation(
        "poh/takeoff/total-distance",
        intercept: -100,
        slopes: ["weight": 0.8],
        in: directory
      )
      try Fixtures.edit(directory.appending(path: "residuals.json")) { residuals in
        for (table, rmse) in [("ground-roll", 30), ("total-distance", 40)] {
          var residual = residuals["poh/takeoff/\(table)"] as? [String: Any]
          residual?["overall_rmse"] = rmse
          residuals["poh/takeoff/\(table)"] = residual
        }
      }
      let calculation = Calculation(
        aircraft: try Aircraft(
          package: PerformancePackage(directory: directory),
          configuration: "poh"
        ),
        choices: ["flaps": "ten"],
        inputs: inputs([.weight: 2250, .temperature: 10, .headwind: 10, .tailwind: 0]),
        reader: .preferEquation
      )

      // The headwind takes a tenth off the ground roll, and so off its error.
      let groundRoll = calculation.evaluate(.takeoffGroundRoll)
      #expect(calculation.uncertainty(of: groundRoll)?.isApproximatelyEqual(to: 27) == true)

      let airDistance = calculation.evaluate("takeoff/air-distance")
      #expect(
        calculation.uncertainty(of: airDistance)?
          .isApproximatelyEqual(to: (27.0 * 27 + 40 * 40).squareRoot()) == true
      )
    }
  }

  /// Replaces fields of a table's entry in `residuals.json`.
  private func edit(errorsOf table: String, setting fields: [String: Any], in directory: URL) throws
  {
    try Fixtures.edit(directory.appending(path: "residuals.json")) { residuals in
      let errors = residuals[table] as? [String: Any] ?? [:]
      residuals[table] = errors.merging(fields) { $1 }
    }
  }

  @Test(
    arguments: [
      (weight: 2250.0, temperature: 10.0, uncertainty: 3.0),
      (weight: 2250, temperature: 25, uncertainty: 5),
      (weight: 3000, temperature: 20, uncertainty: 13),
      (weight: 1000, temperature: 10, uncertainty: 5)
    ]
  )
  func `an equation is less certain the further it is read beyond its row`(
    weight: Double,
    temperature: Double,
    uncertainty: Double
  ) throws {
    try Fixtures.withCopy(of: "trainer") { directory in
      // The heavier row ends at half the temperature the lighter one does.
      try "weight,temperature,value\n2000,0,800\n2000,20,900\n2500,0,1100\n2500,10,1175\n".write(
        to: directory.appending(path: "poh/takeoff/ground-roll.csv"),
        atomically: true,
        encoding: .utf8
      )
      let manifest = directory.appending(path: "manifest.json")
      try Fixtures.edit(manifest) { root in
        root["features"] = (root["features"] as? [String] ?? []) + ["extrapolation-uncertainty"]
        root["extrapolation_uncertainty"] = ["exponent": 2]
      }
      try Fixtures.edit(
        manifest,
        "tables",
        setting: ["poh/takeoff/ground-roll.csv": ["extrapolation": ["weight": [1750, NSNull()]]]]
      )
      try edit(
        errorsOf: "poh/takeoff/ground-roll",
        setting: ["overall_rmse": 3, "growth": ["weight": [16, 12], "temperature": [0, 16]]],
        in: directory
      )
      let calculation = Calculation(
        aircraft: try Aircraft(
          package: PerformancePackage(directory: directory),
          configuration: "poh"
        ),
        choices: ["flaps": "ten"],
        inputs: inputs([.weight: weight, .temperature: temperature, .headwind: 0, .tailwind: 0]),
        reader: .equationOnly
      )

      let figure = calculation.evaluate(.takeoffGroundRoll)

      let reading = try #require(figure.equations["poh/takeoff/ground-roll.csv"])
      #expect(reading.uncertainty.isApproximatelyEqual(to: uncertainty))
      #expect(calculation.uncertainty(of: figure)?.isApproximatelyEqual(to: uncertainty) == true)
    }
  }

  /// The corrected speed rises by 1 for each kt of the speed read below 105 kt and by 2 above it, and
  /// has no value where the speed read is below 100 kt or above 125 kt.
  @Test(
    arguments: [
      (error: 2.0, uncertainty: 3.0),
      (error: 10, uncertainty: 20),
      (error: 32, uncertainty: 64),
      (error: 1000, uncertainty: nil)
    ]
  )
  func `an equation's error moves a figure both ways, or as far as there is one`(
    error: Double,
    uncertainty: Double?
  ) throws {
    try Fixtures.withCopy(of: "jet") { directory in
      try "kias,value\n100,100\n105,105\n125,145\n".write(
        to: directory.appending(path: "afm/landing/calibrated-airspeed.csv"),
        atomically: true,
        encoding: .utf8
      )
      try giveAnEquation(
        "afm/landing/speed-ref",
        intercept: 60,
        slopes: ["weight": 0.005],
        in: directory
      )
      try edit(
        errorsOf: "afm/landing/speed-ref",
        setting: ["overall_rmse": error],
        in: directory
      )
      let calculation = Calculation(
        aircraft: try Aircraft(
          package: PerformancePackage(directory: directory),
          configuration: "afm"
        ),
        inputs: inputs([.weight: 9000]),
        reader: .preferEquation
      )

      let figure = calculation.evaluate("v-ref")

      #expect(figure.value == 105)
      let found = calculation.uncertainty(of: figure)
      #expect((found == nil) == (uncertainty == nil))
      if let found, let uncertainty {
        #expect(found.isApproximatelyEqual(to: uncertainty))
      }
    }
  }

  /// Gives a table a linear equation of its inputs, with a slope along each.
  private func giveAnEquation(
    _ table: String,
    intercept: Double,
    slopes: KeyValuePairs<String, Double>,
    in directory: URL
  ) throws {
    let parts = table.split(separator: "/")
    let name = parts.dropFirst().joined(separator: "-")
    try Fixtures.edit(
      directory.appending(path: "manifest.json"),
      "tables",
      setting: ["\(table).csv": ["equation": name]]
    )
    let terms = slopes.enumerated().map { index, slope -> [String: Any] in
      ["coefficient": slope.value, "powers": slopes.indices.map { $0 == index ? 1 : 0 }]
    }
    let equation: [String: Any] = [
      "version": "1.0", "name": name, "type": "polynomial", "variables": slopes.map(\.key),
      "uncertainty_key": table, "equation": ["intercept": intercept, "terms": terms]
    ]
    let regressions = directory.appending(path: "\(parts[0])/regressions")
    try FileManager.default.createDirectory(at: regressions, withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: equation)
      .write(to: regressions.appending(path: "\(name).json"))
  }

  @Test
  func `carries the typical error of each end of a segment`() throws {
    try Fixtures.withCopy(of: "jet") { directory in
      try giveAnEquation(
        "afm/climb/distance",
        intercept: 0,
        slopes: ["altitude": 0.004],
        in: directory
      )
      try Fixtures.edit(directory.appending(path: "residuals.json")) { residuals in
        var residual = residuals["afm/climb/distance"] as? [String: Any]
        residual?["bins"] = [
          "altitude": [["range": [0, 5000], "rmse": 3], ["range": [5000, 10000], "rmse": 4]]
        ]
        residuals["afm/climb/distance"] = residual
      }
      let climb = Calculation(
        aircraft: try Aircraft(
          package: PerformancePackage(directory: directory),
          configuration: "afm"
        ),
        inputs: inputs([.altitude: 8000, .headwind: 0]),
        reader: .preferEquation
      )
      let start = inputs([.altitude: 2000])

      let figure = climb.segment("climb/distance", from: start)

      #expect(try #require(figure.value).isApproximatelyEqual(to: 24))
      #expect(climb.uncertainty(of: figure, from: start)?.isApproximatelyEqual(to: 5) == true)
      #expect(figure.equations["afm/climb/distance.csv"]?.uncertainty == 4)
    }
  }

  /// The distance climbed to 8,000 ft, by an equation that gives none beyond 1,000 ft below sea level
  /// or 7,000 lb.
  private func climb(at weight: Double, from start: Inputs) throws -> Figure {
    let table = "afm/climb/distance"
    var figure: Figure?
    try Fixtures.withCopy(of: "jet") { directory in
      try "altitude,weight,value\n0,8000,8\n0,10000,10\n10000,8000,48\n10000,10000,50\n"
        .write(
          to: directory.appending(path: "\(table).csv"),
          atomically: true,
          encoding: .utf8
        )
      try Fixtures.edit(
        directory.appending(path: "manifest.json"),
        "tables",
        setting: [
          "\(table).csv": [
            "inputs": [["name": "altitude", "unit": "ft"], ["name": "weight", "unit": "lb"]],
            "extrapolation": ["altitude": [-1000, NSNull()], "weight": [7000, NSNull()]]
          ]
        ]
      )
      try giveAnEquation(
        table,
        intercept: 0,
        slopes: ["altitude": 0.004, "weight": 0.001],
        in: directory
      )
      let climb = Calculation(
        aircraft: try Aircraft(
          package: PerformancePackage(directory: directory),
          configuration: "afm"
        ),
        inputs: inputs([.altitude: 8000, .weight: weight, .headwind: 0]),
        reader: .preferEquation
      )
      figure = climb.segment("climb/distance", from: start)
    }
    return try #require(figure)
  }

  @Test(arguments: [(nil, 34), (9000, 32)] as [(Double?, Double)])
  func `reads a segment at the bound of an input held at its end`(
    startWeight: Double?,
    distance: Double
  ) throws {
    var start: [Variable: Double] = [.altitude: -500]
    start[.weight] = startWeight

    let figure = try climb(at: 6000, from: inputs(start))

    // 39 NM up to 8,000 ft at 7,000 lb, less the 5 NM up to 500 ft below sea level, or 7 at 9,000 lb.
    #expect(try #require(figure.value).isApproximatelyEqual(to: distance))
    #expect(
      figure.equations["afm/climb/distance.csv"]?.clamped == [
        held(.weight, 6000, at: 7000, in: "afm/climb/distance")
      ]
    )
  }

  @Test(
    arguments: [
      ([.altitude: -2000], .altitude, -2000, 0),
      ([.altitude: 2000, .weight: 6000], .weight, 6000, 8000)
    ] as [([Variable: Double], Variable, Double, Double)]
  )
  func `gives no segment from a start beyond a bound of an input that changes along it`(
    start: [Variable: Double],
    variable: Variable,
    value: Double,
    nearestPrinted: Double
  ) throws {
    let refusal = try #require(try climb(at: 9000, from: inputs(start)).refusal)

    #expect(refusal.kind == .outsideEnvelope(.below))
    #expect(
      refusal.outsideInput
        == .init(variable: variable.rawValue, value: value, nearest: nearestPrinted, side: .below)
    )
  }

  private func held(
    _ variable: Variable,
    _ value: Double,
    at heldAt: Double,
    in table: String
  ) -> HeldInput {
    HeldInput(
      table: "\(table).csv",
      identity: "climb/distance",
      variable: variable,
      value: value,
      heldAt: heldAt,
      side: .below
    )
  }

  @Test
  func `reports an input a table holds at its edge`() throws {
    let figure = try calculation(
      "trainer",
      "poh",
      choices: ["flaps": "ten"],
      [.weight: 2500, .temperature: -10, .headwind: 0, .tailwind: 0]
    )
    .evaluate(.takeoffGroundRoll)

    #expect(
      figure.held == [
        HeldInput(
          table: "poh/takeoff/ground-roll.csv",
          identity: .takeoffGroundRoll,
          variable: .temperature,
          value: -10,
          heldAt: 0,
          side: .below
        )
      ]
    )
  }

  @Test
  func `reports a chosen condition and a given input that nothing depends on`() throws {
    let grass = try calculation(
      "trainer",
      "poh",
      choices: ["flaps": "ten", "runway-surface": "dry-grass"],
      [.weight: 2000, .temperature: 10, .headwind: 0, .tailwind: 0, .cg: 40]
    )
    let roll = grass.evaluate(.takeoffGroundRoll)
    let distance = grass.evaluate("takeoff/total-distance")

    #expect(roll.unreadChoices == ["runway-surface": "dry-grass"])
    #expect(distance.unreadChoices.valuesByAxis.isEmpty)
    #expect(roll.unreadInputs == [.cg])
    #expect(distance.unreadInputs == [.cg, .temperature, .headwind])
  }

  @Test(
    arguments: [
      ("climb/rate", ["icing": "off"]),
      ("takeoff/ground-run", ["runway-texture": "grooved"])
    ] as [(Identity, Choices)]
  )
  func `reports no choice that spares a figure a question or a correction`(
    identity: Identity,
    choices: Choices
  ) throws {
    let figure = try calculation(
      "jet",
      "afm",
      choices: choices,
      [.weight: 8000, .altitude: 5000, .slope: 0]
    )
    .evaluate(identity)

    #expect(figure.value != nil)
    #expect(figure.unreadChoices.valuesByAxis.isEmpty)
  }

  @Test(
    arguments: [
      ("dry-snow", nil, 2, nil),
      ("dry-snow", 2, nil, nil),
      ("dry-snow", 1, nil, .outsideEnvelope(.below)),
      ("wet", nil, 0.1, nil),
      ("slush-wet-snow", nil, nil, .invalid)
    ] as [(AxisValue, Double?, Double?, Refusal.Kind?)]
  )
  func `assumes the one depth a condition's corrections are published for`(
    contaminant: AxisValue,
    given: Double?,
    assumed: Double?,
    refusal: Refusal.Kind?
  ) throws {
    var inputs: [Variable: Double] = [.weight: 8000]
    inputs[.depth] = given
    let figure = try calculation(
      "jet",
      "afm",
      choices: ["runway-contamination": ChosenValues(contaminant)],
      inputs
    )
    .evaluate("landing/distance")

    #expect(figure.refusal?.kind == refusal)
    #expect(figure.assumedDepth?.value == assumed)
  }

  @Test(arguments: [[.weight: 2500], [.weight: 8000, "cover-depth": 2]] as [[Variable: Double]])
  func `says nothing of a depth that isn't read, or that another input gives`(
    inputs: [Variable: Double]
  ) throws {
    let figure = try calculation(
      "jet",
      "afm",
      choices: ["runway-contamination": "dry-snow"],
      inputs
    )
    .evaluate("landing/distance")

    #expect(figure.value != nil)
    #expect(figure.assumedDepth == nil)
  }

  @Test(arguments: [LimitPolicy.warn, .refuse])
  func `says which depth it assumed to check a limit`(limits: LimitPolicy) throws {
    let figure = try calculation(
      "jet",
      "afm+s1",
      choices: ["runway-contamination": "dry-snow"],
      limits: limits,
      [.weight: 10_000, .gustFactor: 0]
    )
    .evaluate("landing/speed-ref")

    #expect((figure.value == nil) == (limits == .refuse))
    #expect(figure.assumedDepth?.value == 2)
  }

  /// Each limit on the reference speed is given by another identity, which reads the depth itself or
  /// only to check a limit of its own.
  @Test(arguments: ["landing/distance", "landing/speed-range-low"])
  func `says which depth it assumed to find a limit's value`(bound: String) throws {
    let onSpeed = """
      "value": 2800,
            "unit": "ft",
            "bounds": "landing/distance",
            "side": "maximum",
            "identities": ["landing/speed-ref"],
      """
    let givenByIdentity = """
      "value": "\(bound)",
            "unit": "ft",
            "bounds": "runway-length",
            "side": "minimum",
            "identities": ["landing/speed-ref"],
      """
    let anchor = """
      "name": "maximum-takeoff-weight-when-wet",
      """
    let onBound = """
      "name": "distance-beside-the-range",
            "sources": ["fixture"],
            "conditions": {},
            "value": 9999,
            "unit": "ft",
            "bounds": "landing/distance",
            "side": "maximum",
            "identities": ["landing/speed-range-low"],
            "where": [],
            "requires": [],
            "excludes": [],
            "if_given": false
          },
          {
            "name": "maximum-takeoff-weight-when-wet",
      """

    let listed = (declared: "8, 9],", replacement: "8, 9, 10],")

    try Fixtures.withAircraft(
      "jet",
      "afm+s1",
      replacing: [(onSpeed, givenByIdentity), (anchor, onBound), listed]
    ) { aircraft in
      let figure = Calculation(
        aircraft: aircraft,
        choices: ["runway-contamination": "dry-snow"],
        inputs: inputs([.weight: 10_000, .gustFactor: 0, "runway-length": 5000])
      )
      .evaluate("landing/speed-ref")

      #expect(figure.value != nil)
      #expect(figure.assumedDepth?.value == 2)
    }
  }

  @Test
  func `assumes a depth on wet grass as on a wet paved runway`() throws {
    let wetGrass = (declared: #""wet""#, replacement: #""wet-grass""#)

    try Fixtures.withAircraft("jet", "afm", replacing: [wetGrass]) { aircraft in
      let figure = Calculation(
        aircraft: aircraft,
        choices: ["runway-contamination": "wet-grass"],
        inputs: inputs([.weight: 8000])
      )
      .evaluate("landing/distance")

      #expect(figure.assumedDepth?.value == 0.1)
    }
  }

  @Test
  func `asks for a depth where corrections are published for two`() throws {
    let figure = try calculation(
      "jet",
      "afm",
      choices: ["runway-contamination": "dry-snow"],
      [.weight: 8000]
    )
    .evaluate("takeoff/rotation-distance")

    #expect(figure.refusal?.kind == .invalid)
    #expect(figure.assumedDepth == nil)
  }

  @Test
  func `reports a chosen condition that only a limit reads`() throws {
    let figure = try calculation(
      "metric-twin",
      "standard",
      choices: ["runway-contamination": "slush", "flaps": "up"],
      [.weight: 4000, .isaDeviation: 0, .headwind: 0, .tailwind: 0]
    )
    .evaluate(.takeoffGroundRoll)

    #expect(figure.exceeded.map(\.name).contains("flaps-on-slush"))
    #expect(figure.unreadChoices == ["runway-contamination": "slush"])
  }

  @Test
  func `lists a document that isn't approved without giving its figure a status`() throws {
    let figure = try calculation(
      "trainer",
      "poh+flap-stc",
      choices: ["landing-flaps": "forty"],
      [.weight: 2000, .tailwind: 0]
    )
    .evaluate(.landingGroundRoll)

    #expect(figure.value != nil)
    #expect(figure.unapprovedDocuments.map(\.id) == ["flap-stc"])
    #expect(figure.statuses.isEmpty)
    #expect(figure.worstStatus == .approved)
  }

  @Test
  func `names an unset axis that a correction left out depends on`() throws {
    let figure = try calculation("jet", "afm", [.weight: 8000, .slope: 0])
      .evaluate("takeoff/ground-run")

    #expect(figure.value != nil)
    #expect(figure.unsetAxes == ["runway-texture"])
  }

  @Test(
    arguments: [
      ("climb/rate", 5000.0),
      ("climb/speed-climb", 35_000)
    ] as [(Identity, Double)]
  )
  func `asks for the axis a figure depends on`(identity: Identity, altitude: Double) throws {
    let figure = try calculation("jet", "afm", [.altitude: altitude]).evaluate(identity)

    #expect(figure.refusal?.kind == .choiceRequired(axis: "icing", values: ["off", "on"]))
  }

  @Test
  func `asks for an axis only where the inputs leave it to matter`() throws {
    func figure(depth: Double?) throws -> Figure {
      let inputs: [Variable: Double] = depth.map { [.depth: $0] } ?? [:]
      return try calculation("jet", "afm", inputs).evaluate("landing/coefficient")
    }
    let question = Refusal.Kind.choiceRequired(axis: "braking-action", values: ["good", "poor"])

    let deep = try figure(depth: 4)

    #expect(deep.value == 2)
    #expect(deep.choices?.selection["braking-action"] == nil)
    #expect(try figure(depth: 3).refusal?.kind == question)
    #expect(try figure(depth: nil).refusal?.kind == question)
  }

  @Test
  func `asks for an axis only where a limit on it is in force`() throws {
    func figure(altitude: Double) throws -> Figure {
      try calculation("jet", "afm", [.altitude: altitude]).evaluate("takeoff/limit-weight")
    }
    let question = Refusal.Kind.choiceRequired(axis: "failure", values: ["yaw-damper", "spoiler"])

    #expect(try figure(altitude: 2000).refusal == nil)
    #expect(try figure(altitude: 9000).refusal?.kind == question)
  }

  @Test
  func `leaves out no correction whose own table the configuration lacks`() throws {
    let figure = try calculation("trainer", "poh", [.weight: 2000, .tailwind: 0])
      .evaluate("takeoff/total-distance")

    #expect(figure.value != nil)
    #expect(figure.unsetAxes.isEmpty)
  }

  @Test
  func `warns of a limit, or refuses by it`() throws {
    let inputs: [Variable: Double] = [.weight: 2400, .tailwind: 0]
    let warned = try calculation("trainer", "poh", inputs).evaluate(.landingGroundRoll)
    let refused = try calculation("trainer", "poh", limits: .refuse, inputs)
      .evaluate(.landingGroundRoll)

    #expect(warned.exceeded.map(\.name) == ["maximum-landing-weight"])
    #expect(warned.value != nil)
    #expect(refused.refusal?.kind == .limit(name: "maximum-landing-weight"))
  }

  @Test
  func `warns of a limit exceeded where there is no figure`() throws {
    let figure = try calculation(
      "trainer",
      "poh",
      choices: ["flaps": "ten"],
      [.weight: 2600, .temperature: 10, .headwind: 0, .tailwind: 0]
    )
    .evaluate(.takeoffGroundRoll)

    #expect(figure.refusal?.kind == .outsideEnvelope(.above))
    #expect(figure.refusal?.outsideInput?.variable == "weight")
    #expect(figure.exceeded.map(\.name) == ["maximum-takeoff-weight"])
  }

  @Test
  func `names no input outside a table that the caller doesn't give`() throws {
    try Fixtures.withCopy(of: "jet") { directory in
      try "weight,value\n8000,100\n10000,130\n".write(
        to: directory.appending(path: "afm/landing/speed-ref.csv"),
        atomically: true,
        encoding: .utf8
      )
      let calculation = Calculation(
        aircraft: try Aircraft(
          package: PerformancePackage(directory: directory),
          configuration: "afm"
        ),
        inputs: inputs([.weight: 10_000])
      )

      let refusal = calculation.evaluate("v-ref").refusal

      #expect(refusal?.kind == .outsideEnvelope(.above))
      #expect(refusal?.outsideInput == nil)
    }
  }

  @Test
  func `gives no number for a limit that sets none`() throws {
    let figure = try calculation("jet", "afm", [.altitude: 2000]).evaluate("takeoff/limit-weight")

    #expect(figure.isUnlimited)
    #expect(figure.value == nil)
    #expect(figure.measurement == nil)
    #expect(figure.refusal == nil)
  }

  @Test
  func `measures a percentage as a slope only where it is a gradient`() throws {
    var cruise = try calculation("jet", "afm", [.altitude: 10_000])
    cruise.inputs.set("percent-power", number: 60)

    let power = cruise.evaluate("cruise/percent-power")
    let gradient = cruise.evaluate("cruise/step-climb-gradient")

    #expect(power.value == 70)
    #expect(power.unit == "percent")
    #expect(power.measurement == nil)
    #expect(gradient.measurement == Measurement<Dimension>(value: 2, unit: UnitSlope.percent))
  }

  @Test(
    arguments: [
      ("cruise/corrected-step-climb", 1.5, UnitSlope.percent),
      ("cruise/net-step-climb", 1.2, .percent),
      ("cruise/step-climb-share", 60, nil)
    ] as [(Identity, Double, UnitSlope?)],
    ["percent", "percent-gradient"] as [PackageUnit]
  )
  func `measures a percentage produced from gradients as a slope only where it is one`(
    expected: (identity: Identity, value: Double, unit: UnitSlope?),
    printed: PackageUnit
  ) throws {
    try Fixtures.withCopy(of: "jet") { directory in
      let manifest = directory.appending(path: "manifest.json")
      try Fixtures.edit(manifest) { root in
        root["features"] = (root["features"] as? [String] ?? []) + ["gradient-unit"]
      }
      try Fixtures.edit(
        manifest,
        "tables",
        setting: ["afm/cruise/step-climb-gradient.csv": ["unit": printed.rawValue]]
      )
      let package = try PerformancePackage(directory: directory)
      var cruise = Calculation(
        aircraft: try Aircraft(package: package, configuration: "afm"),
        inputs: inputs([.altitude: 10_000])
      )
      cruise.inputs.set("percent-power", number: 60)

      let figure = cruise.evaluate(expected.identity)

      #expect(figure.unit == (expected.unit == nil ? "percent" : printed))
      #expect(figure.value.map { $0.isApproximatelyEqual(to: expected.value) } == true)
      #expect(figure.measurement?.unit == expected.unit)
    }
  }

  @Test
  func `gives no measurement of a figure whose unit converts to no other`() throws {
    let cruise = try calculation("jet", "afm", [.altitude: 10_000, .weight: 10_000])

    let figure = cruise.evaluate("specific-range")

    #expect(figure.value == 4.5)
    #expect(figure.unit == "NM/gal")
    #expect(figure.measurement == nil)
  }

  @Test(
    arguments: [("climb/distance", 24), ("descent/descent-distance", 12)] as [(Identity, Double)]
  )
  func `gives a segment from the inputs that differ at its start`(
    identity: Identity,
    distance: Double
  ) throws {
    let upper = try calculation("jet", "afm", [.altitude: 8000, .headwind: 0])

    let figure = upper.segment(identity, from: inputs([.altitude: 2000]))

    #expect(try #require(figure.value).isApproximatelyEqual(to: distance))
    #expect(figure.tables == ["afm/\(identity).csv"])
  }

  @Test
  func `tells once what several tables read already allow for`() throws {
    let climb = try calculation(
      "jet",
      "afm",
      [.weight: 9000, .altitude: 18_000, .isaDeviation: 0]
    )

    let assumptions = climb.evaluate("climb/time").assumptions

    #expect(Set(assumptions.map(\.name)) == ["startup", "bleed-air"])
    #expect(assumptions.count == 2)
  }

  @Test
  func `passes the package's statuses through`() throws {
    let climb = try calculation(
      "jet",
      "afm",
      [.weight: 9000, .altitude: 18_000, .isaDeviation: 0]
    )

    let figure = climb.evaluate("climb/time")

    #expect(figure.statuses == [.estimated])
    #expect(figure.worstStatus == .estimated)
    #expect(figure.statusContributions.map(\.name) == ["climb-time-by-weight"])
    let interpolation = try #require(
      figure.contributions.first {
        $0.source == .interpolation(name: "climb-time-by-weight", variable: .weight)
      }
    )
    #expect(interpolation.label == "Interpolated between 8,000 and 10,000 lb of weight")
  }

  @Test
  func `gives both ends of a range`() throws {
    let composite = try calculation("jet", "afm", [:]).composite("landing/speed-range")

    guard case .range(let low, let high) = try composite.outcome.get() else {
      Issue.record("Not a range")
      return
    }
    #expect(try #require(low.value) < #require(high.value))
  }

  @Test
  func `leaves out the part of a schedule the manual doesn't print there`() throws {
    let composite = try calculation("jet", "afm", [.altitude: 10_000])
      .composite("climb/speed-schedule")

    guard case let .schedule(airspeed, mach) = try composite.outcome.get() else {
      Issue.record("Not a schedule")
      return
    }
    #expect(airspeed?.value != nil)
    #expect(mach == nil)
  }
}
