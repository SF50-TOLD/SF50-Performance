import Foundation
import MeasurementKit
import Testing

@testable import AircraftPerformance

@Suite
struct `Figures on a runway condition` {
  private static let twin: Choices = ["tires": "large", "propeller": "three-blade"]
  private static let onSlush: Choices = ["runway-contamination": "slush"]

  private func compare(
    _ name: String,
    _ identity: Identity,
    _ contamination: Contamination,
    surface: SurfaceType = .paved,
    given: Choices = [:],
    tailwind: Double = 0
  ) throws -> Comparison {
    let configuration: ConfigurationID =
      ["jet": "afm", "trainer": "poh", "metric-twin": "standard"][name] ?? ""
    let aircraft = try Fixtures.aircraft(name, configuration)
    let phase = try #require(identity.phase)
    func figure(_ contamination: Contamination?) throws -> Figure {
      let runway = try RunwayConditionResolver()
        .resolve(
          surface: surface,
          contamination: contamination,
          phase: phase,
          for: aircraft,
          given: given
        )
        .get()
      return Calculation(
        aircraft: aircraft,
        inputs: inputs(name, tailwind: tailwind),
        runway: runway
      )
      .evaluate(identity)
    }
    return Comparison(figure: try figure(contamination), dry: try figure(nil))
  }

  /// A figure from a runway's resolution and a caller's own description of the runway.
  private func figure(
    _ name: String,
    _ configuration: ConfigurationID,
    _ identity: Identity,
    _ surface: SurfaceType,
    _ contamination: Contamination?,
    choices: Choices = [:],
    given: Choices = [:],
    adding added: Inputs = Inputs(),
    limits: LimitPolicy = .warn
  ) throws -> Figure {
    try calculation(
      name,
      configuration,
      try #require(identity.phase),
      surface,
      contamination,
      choices: choices,
      given: given,
      adding: added,
      limits: limits
    )
    .evaluate(identity)
  }

  private func calculation(
    _ name: String,
    _ configuration: ConfigurationID,
    _ phase: Phase,
    _ surface: SurfaceType,
    _ contamination: Contamination?,
    choices: Choices = [:],
    given: Choices = [:],
    adding added: Inputs = Inputs(),
    limits: LimitPolicy = .warn
  ) throws -> Calculation {
    let aircraft = try Fixtures.aircraft(name, configuration)
    let runway = try RunwayConditionResolver()
      .resolve(
        surface: surface,
        contamination: contamination,
        phase: phase,
        for: aircraft,
        given: given
      )
      .get()
    return Calculation(
      aircraft: aircraft,
      choices: choices,
      inputs: inputs(name, tailwind: 0).merging(added),
      limits: limits,
      runway: runway
    )
  }

  private func inputs(code: Double) -> Inputs {
    var inputs = Inputs()
    inputs.set(.rwycc, number: code)
    return inputs
  }

  private func inputs(_ name: String, tailwind: Double) -> Inputs {
    var inputs = Inputs()
    switch name {
      case "jet":
        inputs.set(.weight, Measurement(value: 9000, unit: UnitMass.pounds))
        inputs.set(.headwind, Measurement(value: 0, unit: UnitSpeed.knots))
      case "trainer":
        inputs.set(.weight, Measurement(value: 2000, unit: UnitMass.pounds))
        inputs.set(.temperature, Measurement(value: 10, unit: UnitTemperature.celsius))
        inputs.set(.headwind, Measurement(value: 0, unit: UnitSpeed.knots))
        inputs.set(.tailwind, Measurement(value: tailwind, unit: UnitSpeed.knots))
      default:
        inputs.set("v-ref", Measurement(value: 70, unit: UnitSpeed.knots))
        inputs.set(.weight, Measurement(value: 1800, unit: UnitMass.kilograms))
        inputs.set(.isaDeviation, Measurement(value: 0, unit: UnitTemperature.celsius))
        inputs.set(.headwind, Measurement(value: 0, unit: UnitSpeed.knots))
        inputs.set(.tailwind, Measurement(value: 0, unit: UnitSpeed.knots))
    }
    return inputs
  }

  @Test
  func `applies a condition the package has data for, without a warning`() throws {
    let found = try compare("trainer", .landingGroundRoll, .wetRunway)

    #expect(try #require(found.figure.value) > #require(found.dry.value))
    #expect(found.figure.runwayCondition == nil)
  }

  @Test
  func `gives the dry figure with a warning where the condition is unsupported`() throws {
    let found = try compare("trainer", .takeoffGroundRoll, .wetRunway)

    #expect(found.figure.value == found.dry.value)
    #expect(found.figure.runwayCondition == .runwayConditionNotApplied(.wetRunway))
    #expect(found.dry.runwayCondition == nil)
  }

  @Test
  func `falls back on wet grass to dry grass`() throws {
    let found = try compare(
      "metric-twin",
      .landingGroundRoll,
      .wetRunway,
      surface: .turf,
      given: ["runway-surface": "short-grass"]
    )

    #expect(found.figure.value == found.dry.value)
    #expect(found.figure.runwayCondition == .runwayConditionNotApplied(.wetRunway))
  }

  @Test
  func `refuses a value a limit on a selection forbids rather than fall back`() throws {
    let snow = Contamination.slushOrWetSnow(depth: .init(value: 1, unit: .inches))
    let found = try compare("trainer", "takeoff/speed-rotate", snow)

    #expect(found.figure.refusal?.kind == .unsupportedSelection)
  }

  @Test
  func `refuses data the package doesn't hold rather than fall back`() throws {
    let snow = Contamination.slushOrWetSnow(depth: .init(value: 1, unit: .inches))
    let found = try compare("trainer", .landingGroundRoll, snow)

    #expect(found.figure.refusal?.kind == .unextractedSelection)
  }

  @Test
  func `refuses where another refusal is in force`() throws {
    let found = try compare("trainer", .takeoffGroundRoll, .wetRunway, tailwind: 12)

    #expect(found.figure.refusal?.kind == .unextractedSelection)
  }

  @Test
  func `gives the dry length where the condition's is shorter`() throws {
    let found = try compare("jet", .takeoffFieldLength, .wetRunway)
    let dry = try #require(found.dry.value)

    #expect(found.figure.value == dry)
    guard case .runwayConditionShorterThanDry(let shorter) = found.figure.runwayCondition else {
      Issue.record("No warning: \(String(describing: found.figure.runwayCondition))")
      return
    }
    #expect(shorter < dry)
    #expect(!found.dry.unreadInputs.contains(.rwycc))
  }

  @Test
  func `marks a length the condition doesn't change apart from one that doesn't read it`() throws {
    let depth = Measurement(value: 0.25, unit: UnitLength.inches)
    let slush = try compare("jet", .takeoffFieldLength, .slushOrWetSnow(depth: depth))
    let water = try compare("jet", .takeoffFieldLength, .waterOrSlush(depth: depth))

    #expect(slush.figure.value == slush.dry.value)
    #expect(slush.figure.runwayCondition == .runwayConditionUnchanged)
    #expect(water.figure.value == water.dry.value)
    #expect(
      water.figure.runwayCondition == .runwayConditionNotApplied(.waterOrSlush(depth: depth))
    )
  }

  @Test
  func `compares a choice that implies the condition with the dry runway without it`() throws {
    func figure(_ contamination: Contamination?, _ choices: Choices = [:]) throws -> Figure {
      try self.figure("jet", "afm+s1", .takeoffFieldLength, .paved, contamination, choices: choices)
    }
    let dry = try #require(try figure(nil).value)

    let packed = try figure(.drySnow, ["cover": "packed"])
    let heavy = try figure(.drySnow, ["cover": "heavy"])
    let thin = try figure(.drySnow, ["cover": "thin"])
    let contradicted = try figure(nil, ["cover": "packed"])

    #expect(packed.value == dry)
    guard case .runwayConditionShorterThanDry(let shorter) = packed.runwayCondition else {
      Issue.record("No warning: \(String(describing: packed.runwayCondition))")
      return
    }
    #expect(shorter < dry)
    #expect(packed.unreadChoices["cover"] == "packed")
    #expect(packed.exceeded.map(\.name) == ["maximum-landing-distance-in-snow"])
    #expect(packed.assumedDepth?.value == 2)
    #expect(try #require(heavy.value) > dry)
    #expect(heavy.runwayCondition == nil)
    #expect(heavy.unreadChoices[.runwayContamination] == "dry-snow")
    #expect(thin.runwayCondition == .runwayConditionUnchanged)
    #expect(contradicted.refusal?.kind == .contradictorySelection)
  }

  @Test
  func `compares with the dry runway without a choice its own values contradict`() throws {
    let dryBraking = (
      declared: #""dry": {"label": "Dry", "implies": {}"#,
      replacement: #""dry": {"label": "Dry", "implies": {"braking-action": "good"}"#
    )

    try Fixtures.withAircraft("jet", "afm+s1", replacing: [dryBraking]) { aircraft in
      let figure = try figure(
        aircraft,
        .takeoffFieldLength,
        .drySnow,
        choices: ["cover": "thin", "braking-action": "poor"],
        inputs: inputs("jet", tailwind: 0)
      )

      #expect(figure.runwayCondition == .runwayConditionUnchanged)
    }
  }

  @Test
  func `checks limits at the condition's settings where the dry figure's contradict it`() throws {
    try Fixtures.withAircraft("trainer", "poh", replacing: [wetImplying("flaps", "up")]) {
      aircraft in
      let figure = try figure(
        aircraft,
        .takeoffGroundRoll,
        .wetRunway,
        inputs: inputs("trainer", tailwind: 4)
      )

      #expect(figure.value != nil)
      #expect(figure.exceeded.map(\.name) == ["maximum-tailwind-when-wet"])
    }
  }

  @Test
  func `computes the dry figure at the baselines the condition settled`() throws {
    let landingLimit = #""name": "contaminants-for-landing","#
    let offBaselineWhenDry = (
      declared: landingLimit,
      replacement: #""name": "flaps-when-dry", "sources": ["fixture"], "#
        + #""conditions": {"runway-contamination": "none"}, "value": ["approach"], "#
        + #""unit": null, "bounds": "flaps", "side": "among", "#
        + #""identities": ["takeoff/ground-roll"], "where": [], "requires": [], "#
        + #""excludes": [], "if_given": false}, {"# + landingLimit
    )
    let listed = (declared: "3, 4, 5],", replacement: "3, 4, 5, 6],")
    let water = Contamination.waterOrSlush(depth: .init(value: 0.25, unit: .inches))

    try Fixtures.withAircraft("metric-twin", "standard", replacing: [offBaselineWhenDry, listed]) {
      aircraft in
      let figure = try figure(
        aircraft,
        .takeoffGroundRoll,
        water,
        choices: Self.twin.merging(["runway-contamination": "water"]),
        given: ["runway-contamination": "water"],
        inputs: inputs("metric-twin", tailwind: 0)
      )

      #expect(figure.runwayCondition == .runwayConditionNotApplied(water))
    }
  }

  @Test
  func `asks the dry figure's question where it stands in for the condition`() throws {
    let normal = wetImplying("technique", "normal")

    try Fixtures.withAircraft("trainer", "poh+flap-stc", replacing: [normal]) { aircraft in
      let figure = try figure(
        aircraft,
        "takeoff/total-distance",
        .wetRunway,
        inputs: inputs("trainer", tailwind: 0)
      )

      #expect(
        figure.refusal?.kind
          == .choiceRequired(axis: "technique", values: ["normal", "short-field"])
      )
      #expect(figure.unreadChoices[.runwayContamination] == "wet")
    }
  }

  @Test
  func `repeats no question of the dry figure on an axis the caller answered`() throws {
    let shortField = #""Short field", "implies": {}, "effectivity": []}"#
    let inRain = (
      declared: shortField,
      replacement: shortField
        + #", "rain": {"label": "Rain", "implies": {"runway-contamination": "wet"}, "#
        + #""effectivity": []}"#
    )
    let listed = (
      declared: #"["normal", "short-field"]"#, replacement: #"["normal", "short-field", "rain"]"#
    )

    try Fixtures.withAircraft("trainer", "poh+flap-stc", replacing: [inRain, listed]) {
      aircraft in
      let figure = try figure(
        aircraft,
        "takeoff/total-distance",
        .wetRunway,
        choices: ["technique": "rain"],
        inputs: inputs("trainer", tailwind: 0)
      )

      #expect(figure.refusal?.kind == .unsupportedSelection)
    }
  }

  /// A wet runway declared to imply a value on another axis of the trainer.
  private func wetImplying(_ axis: String, _ value: String) -> (
    declared: String, replacement: String
  ) {
    let wet = #""wet": {"label": "Wet", "implies": {"runway-surface": "paved""#
    return (declared: wet, replacement: wet + #", "\#(axis)": "\#(value)""#)
  }

  /// A figure on an airplane's paved runway.
  private func figure(
    _ aircraft: Aircraft,
    _ identity: Identity,
    _ contamination: Contamination,
    choices: Choices = [:],
    given: Choices = [:],
    inputs: Inputs
  ) throws -> Figure {
    let runway = try RunwayConditionResolver()
      .resolve(
        surface: .paved,
        contamination: contamination,
        phase: try #require(identity.phase),
        for: aircraft,
        given: given
      )
      .get()
    return Calculation(aircraft: aircraft, choices: choices, inputs: inputs, runway: runway)
      .evaluate(identity)
  }

  @Test
  func `compares the condition with the dry runway at the settings the condition allows`() throws {
    func figure(_ contamination: Contamination?, flaps: Choices = [:]) throws -> Figure {
      try self.figure(
        "metric-twin",
        "standard",
        .takeoffGroundRoll,
        .paved,
        contamination,
        choices: Self.twin.merging(flaps),
        given: Self.onSlush
      )
    }
    let slush = Contamination.slushOrWetSnow(depth: .init(value: 0.25, unit: .inches))
    let dry = try figure(nil, flaps: ["flaps": "approach"])

    let found = try figure(slush)

    #expect(found.value == dry.value)
    #expect(try #require(found.value) < #require(figure(nil).value))
    #expect(found.runwayCondition == .runwayConditionShorterThanDry(conditionValue: 315))
    #expect(found.choices?.origins["flaps"] == .onlyValueWithData)
    #expect(found.exceeded.isEmpty)
  }

  @Test
  func `warns of a setting of the dry figure that the condition prohibits, or refuses for it`()
    throws
  {
    func figure(_ limits: LimitPolicy) throws -> Figure {
      try self.figure(
        "metric-twin",
        "standard",
        .takeoffDistanceOverObstacle,
        .paved,
        .slushOrWetSnow(depth: .init(value: 0.25, unit: .inches)),
        choices: Self.twin,
        given: Self.onSlush,
        limits: limits
      )
    }

    let warned = try figure(.warn)

    #expect(warned.runwayCondition == .runwayConditionShorterThanDry(conditionValue: 550))
    #expect(warned.choices?.selection["flaps"] == "up")
    #expect(warned.exceeded.map(\.name) == ["flaps-on-slush"])
    #expect(try figure(.refuse).refusal?.kind == .limit(name: "flaps-on-slush"))
  }

  @Test
  func `takes a figure read by depth alone as one for the condition`() throws {
    let water = Contamination.waterOrSlush(depth: .init(value: 1.5, unit: .inches))
    var inputs = Inputs()
    inputs.set(.slope, Measurement(value: 0, unit: UnitSlope.percent))
    var deep = Inputs()
    deep.set(.depth, Measurement(value: 1.5, unit: UnitLength.inches))

    let factor = try figure("jet", "afm", "takeoff/water-factor", .paved, water)
    let snow = try figure("jet", "afm", "takeoff/water-factor", .paved, .drySnow, adding: deep)
    let run = try figure("jet", "afm", "takeoff/ground-run", .paved, water, adding: inputs)

    #expect(factor.value != nil)
    #expect(factor.runwayCondition == nil)
    #expect(factor.unreadChoices[.runwayContamination] == "water")
    #expect(snow.value == factor.value)
    #expect(snow.runwayCondition == nil)
    #expect(run.value != nil)
    #expect(run.runwayCondition == .runwayConditionNotApplied(water))
  }

  @Test
  func `reports no surface as unread that a test it passed without looked at`() throws {
    let table =
      "\"water-factor\",\n      \"unit\": \"1\",\n      "
      + "\"inputs\": [{\"name\": \"depth\", \"unit\": \"in\"}],\n      "
      + "\"conditions\": {},\n      "
    let pavedOrDeep = (
      declared: table + #""where": []"#,
      replacement: table
        + #""where": [{"any_of": [{"axis": "runway-surface", "value": "paved"}, "#
        + #"{"variable": "depth", "operator": ">", "value": 0}]}]"#
    )
    var deep = Inputs()
    deep.set(.depth, Measurement(value: 1.5, unit: UnitLength.inches))

    try Fixtures.withAircraft("jet", "afm", replacing: [pavedOrDeep]) { aircraft in
      let snow = try figure(aircraft, "takeoff/water-factor", .drySnow, inputs: deep)

      #expect(snow.value != nil)
      #expect(snow.unreadChoices[.runwayContamination] == "dry-snow")
      #expect(snow.unreadChoices[.runwaySurface] == nil)
    }
  }

  @Test
  func `computes a range on the runway's condition`() throws {
    func high(_ contamination: Contamination?) throws -> Double? {
      let composite = try calculation("jet", "afm", .landing, .paved, contamination)
        .composite("landing/speed-range")
      guard case .range(_, let high) = try composite.outcome.get() else { return nil }
      return high.value
    }
    let dry = try #require(try high(nil))

    #expect(try high(.wetRunway) == dry + 10)
  }

  @Test
  func `takes no description of the runway from a segment's start`() throws {
    func segment(_ contamination: Contamination?, startingIn depth: Double? = nil) throws
      -> Figure
    {
      var climb = try calculation("jet", "afm", .takeoff, .paved, contamination)
      climb.inputs.set(.altitude, Measurement(value: 8000, unit: UnitLength.feet))
      var start = Inputs()
      start.set(.altitude, Measurement(value: 2000, unit: UnitLength.feet))
      if let depth { start.set(.depth, Measurement(value: depth, unit: UnitLength.inches)) }
      return climb.segment("climb/distance", from: start)
    }
    let slush = Contamination.slushOrWetSnow(depth: .init(value: 1, unit: .inches))

    for contamination in [slush, nil] {
      let plain = try segment(contamination)
      let overriding = try segment(contamination, startingIn: 3)
      #expect(plain.value != nil)
      #expect(overriding.value == plain.value)
      #expect(overriding.unreadInputs == plain.unreadInputs.union([.depth]))
    }
    #expect(try #require(segment(slush).value) > #require(segment(nil).value))
  }

  @Test
  func `says of any figure that nothing in it depends on the condition`() throws {
    let found = try compare("jet", "landing/speed-ref", .wetRunway)

    #expect(found.figure.value == found.dry.value)
    #expect(found.figure.runwayCondition == .runwayConditionNotApplied(.wetRunway))
    #expect(found.figure.unreadChoices[.runwayContamination] == "wet")
  }

  @Test(
    arguments: [
      ("takeoff/total-distance", .turf, nil, ["runway-surface": "paved"]),
      ("takeoff/total-distance", .paved, nil, ["runway-surface": "dry-grass"]),
      (.landingGroundRoll, .paved, .wetRunway, ["runway-contamination": "dry"])
    ] as [(Identity, SurfaceType, Contamination?, Choices)]
  )
  func `describes the runway by its resolution, reporting the caller's other values`(
    identity: Identity,
    surface: SurfaceType,
    contamination: Contamination?,
    choices: Choices
  ) throws {
    func figure(_ choices: Choices) throws -> Figure {
      try self.figure("trainer", "poh", identity, surface, contamination, choices: choices)
    }
    let flaps: Choices = ["flaps": "ten"]

    let resolved = try figure(flaps)
    let overriding = try figure(flaps.merging(choices))

    #expect(resolved.value != nil)
    #expect(overriding.value == resolved.value)
    #expect(overriding.runwayCondition == resolved.runwayCondition)
    #expect(overriding.unreadChoices == resolved.unreadChoices.merging(choices))
  }

  @Test(arguments: [.rwyCC(3), nil] as [Contamination?])
  func `takes the resolution's code over the caller's`(contamination: Contamination?) throws {
    func figure(adding inputs: Inputs = Inputs()) throws -> Figure {
      try self.figure(
        "jet",
        "afm",
        "landing/distance-factor",
        .paved,
        contamination,
        adding: inputs
      )
    }

    let resolved = try figure()
    let overriding = try figure(adding: inputs(code: 5))

    #expect(resolved.value != nil)
    #expect(resolved.unreadInputs.contains(.rwycc) == false)
    #expect(overriding.value == resolved.value)
    #expect(overriding.unreadInputs.contains(.rwycc))
  }

  @Test
  func `refuses a figure that reads a code on a condition that isn't one`() throws {
    let figure = try figure(
      "jet",
      "afm",
      "landing/distance-factor",
      .paved,
      .wetRunway,
      adding: inputs(code: 1)
    )

    #expect(figure.refusal?.kind == .noData)
    #expect(figure.unreadInputs.contains(.rwycc))
  }

  @Test(arguments: [[:], ["runway-texture": "grooved"]] as [Choices])
  func `asks for nothing about the runway that its resolution leaves out`(choices: Choices) throws {
    func figure(_ surface: SurfaceType) throws -> Figure {
      try self.figure(
        "metric-twin",
        "standard",
        "landing/texture-factor",
        surface,
        nil,
        choices: choices,
        given: surface == .turf ? ["runway-surface": "short-grass"] : [:]
      )
    }

    #expect(try figure(.turf).refusal?.kind == .noData)
    #expect(try figure(.paved).value != nil)
  }

  @Test
  func `lists a limit it can't check on the condition once, or refuses for it`() throws {
    func figure(altitude: Double, _ limits: LimitPolicy) throws -> Figure {
      var inputs = Inputs()
      for component in [Variable.headwind, .tailwind, .crosswind] {
        inputs.set(component, Measurement(value: 0, unit: UnitSpeed.knots))
      }
      inputs.set(.altitude, Measurement(value: altitude, unit: UnitLength.feet))
      return try self.figure(
        "trainer",
        "poh",
        .takeoffGroundRoll,
        .paved,
        .wetRunway,
        adding: inputs,
        limits: limits
      )
    }

    let warned = try figure(altitude: 9000, .warn)

    #expect(warned.value != nil)
    #expect(warned.exceeded.map(\.name) == ["maximum-crosswind"])
    #expect(try figure(altitude: 0, .refuse).refusal?.kind == .unsupportedSelection)
  }

  @Test
  func `warns of the condition's limits beside the dry figure in its place`() throws {
    let unsupported = try compare("trainer", .takeoffGroundRoll, .wetRunway, tailwind: 4)
    let operand = try compare("trainer", "takeoff/air-distance", .wetRunway, tailwind: 4)
    let shorter = try compare("jet", .takeoffFieldLength, .wetRunway)
    var heavy = Inputs()
    heavy.set(.weight, Measurement(value: 10_000, unit: UnitMass.pounds))
    let long = try figure("jet", "afm", .takeoffFieldLength, .paved, .wetRunway, adding: heavy)

    #expect(unsupported.figure.value == unsupported.dry.value)
    #expect(unsupported.figure.exceeded.map(\.name) == ["maximum-tailwind-when-wet"])
    #expect(operand.figure.value == operand.dry.value)
    #expect(operand.figure.exceeded.map(\.name) == ["maximum-tailwind-when-wet"])
    #expect(shorter.figure.value == shorter.dry.value)
    #expect(shorter.figure.exceeded.map(\.name) == ["maximum-takeoff-weight-when-wet"])
    #expect(long.exceeded.count { $0.name == "maximum-field-length" } == 1)
  }

  @Test
  func `says which value it took for a wet code on turf, where it computed with it`() throws {
    let grass: Choices = ["runway-surface": "short-grass"]
    func figure(_ identity: Identity, _ given: Choices) throws -> Figure {
      try self.figure(
        "metric-twin",
        "standard",
        identity,
        .turf,
        .rwyCC(5),
        choices: Self.twin,
        given: given
      )
    }
    let chosen = grass.merging(["runway-contamination": "wet-grass"])

    let taken = try figure(.takeoffGroundRoll, grass)

    #expect(taken.value != nil)
    #expect(taken.assumedRunwayValue?.label == "Wet grass")
    #expect(try figure(.takeoffGroundRoll, chosen).assumedRunwayValue == nil)
    #expect(try figure(Identity(.takeoff, "speed-rotate"), grass).assumedRunwayValue == nil)
  }

  @Test(arguments: [("jet", Identity.takeoffFieldLength), ("trainer", .takeoffGroundRoll)])
  func `warns of a code a figure doesn't take in`(_ name: String, _ identity: Identity) throws {
    let found = try compare(name, identity, .rwyCC(3))

    #expect(found.figure.value == found.dry.value)
    #expect(found.figure.runwayCondition == .runwayConditionNotApplied(.rwyCC(3)))
  }

  /// A figure on a paved or turf runway beside the one for the same surface when dry.
  private struct Comparison {
    let figure, dry: Figure
  }
}
