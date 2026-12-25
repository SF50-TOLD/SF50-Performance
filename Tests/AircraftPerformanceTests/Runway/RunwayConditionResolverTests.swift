import Foundation
import Testing

@testable import AircraftPerformance

@Suite
struct `Runway conditions` {
  private static let depth = Measurement(value: 0.25, unit: UnitLength.inches)

  private func resolve(
    _ name: String,
    _ surface: SurfaceType,
    _ contamination: Contamination?,
    _ phase: Phase = .takeoff,
    in configuration: ConfigurationID? = nil,
    given: Choices = [:]
  ) throws -> Result<RunwayResolution, Refusal> {
    let bases: [String: ConfigurationID] = [
      "jet": "afm", "trainer": "poh", "metric-twin": "standard"
    ]
    return RunwayConditionResolver()
      .resolve(
        surface: surface,
        contamination: contamination,
        phase: phase,
        for: try Fixtures.aircraft(name, configuration ?? bases[name] ?? ""),
        given: given
      )
  }

  private func question(_ result: Result<RunwayResolution, Refusal>) -> (Axis, [AxisValue])? {
    guard case .failure(let refusal) = result,
      case let .choiceRequired(axis, values) = refusal.kind
    else { return nil }
    return (axis, values)
  }

  private func isWithoutData(_ result: Result<RunwayResolution, Refusal>) -> Bool {
    if case .failure(let refusal) = result { return refusal.kind == .noData }
    return false
  }

  @Test
  func `picks the value covering all of a condition, with the surface it implies`() throws {
    let water = try resolve("jet", .paved, .waterOrSlush(depth: Self.depth)).get()
    let snow = try resolve("jet", .paved, .drySnow).get()

    #expect(
      water.choices == [
        "runway-surface": "paved", "runway-contamination": "water", "runway-texture": "smooth"
      ]
    )
    #expect(water.inputs[.depth] != nil)
    #expect(snow.choices[.runwaySurface] == "contaminated")
  }

  @Test
  func `asks where values only cover part of a condition`() throws {
    let result = try resolve("metric-twin", .paved, .waterOrSlush(depth: Self.depth))
    let asked = try #require(question(result))

    #expect(asked.0 == .runwayContamination)
    #expect(asked.1 == ["water", "slush"])
  }

  @Test
  func `offers no value that leads to no resolution`() throws {
    let takeoff = try resolve("metric-twin", .paved, .slushOrWetSnow(depth: Self.depth))
    let landing = try resolve("metric-twin", .paved, .rwyCC(3), .landing).get()

    #expect(try #require(question(takeoff)).1 == ["slush"])
    #expect(landing.conditionChoices.valuesByAxis.isEmpty)
  }

  @Test
  func `offers a value that leads to a question on another axis`() throws {
    let dry = #""dry": {"label": "Dry", "implies": {}, "effectivity": []},"#
    let twoPaved = (
      declared: dry,
      replacement: dry + #" "paved": {"label": "Paved", "implies": {}, "effectivity": []},"#
    )
    let listed = (declared: #"["dry", "wet", "#, replacement: #"["dry", "paved", "wet", "#)

    try Fixtures.withAircraft("metric-twin", "standard", replacing: [twoPaved, listed]) {
      aircraft in
      let result = RunwayConditionResolver()
        .resolve(
          surface: .paved,
          contamination: .waterOrSlush(depth: Self.depth),
          phase: .takeoff,
          for: aircraft
        )

      let asked = try #require(question(result))
      #expect(asked.0 == .runwaySurface)
    }
  }

  @Test
  func `asks no second question on the axis just answered`() throws {
    func resolve(_ condition: Contamination, given: Choices = [:]) throws
      -> Result<RunwayResolution, Refusal>
    {
      try self.resolve("metric-twin", .turf, condition, in: "strip", given: given)
    }

    let grass: Choices = ["runway-surface": "short-grass"]
    let code = try resolve(.rwyCC(5), given: grass).get()
    let wet = try resolve(.wetRunway, given: grass).get()

    #expect(code.conditionChoices == ["runway-surface": "wet-grass"])
    #expect(wet.conditionChoices == code.conditionChoices)
  }

  @Test
  func `takes a partial value without asking where no figure has data for it`() throws {
    let result = try resolve("trainer", .paved, .slushOrWetSnow(depth: Self.depth)).get()

    #expect(result.choices[.runwayContamination] == "loose-snow")
  }

  @Test
  func `asks which grass, and takes the answer for wet grass`() throws {
    let asked = try #require(question(try resolve("metric-twin", .turf, nil)))
    let wet = try resolve(
      "metric-twin",
      .turf,
      .wetRunway,
      given: ["runway-surface": "short-grass"]
    )
    .get()

    #expect(asked.1 == ["short-grass", "high-grass"])
    #expect(wet.choices == ["runway-contamination": "wet-grass"])
  }

  @Test
  func `refuses a contaminant on turf before asking for the grass`() throws {
    #expect(isWithoutData(try resolve("metric-twin", .turf, .waterOrSlush(depth: Self.depth))))
    #expect(isWithoutData(try resolve("trainer", .turf, .wetRunway)))
  }

  @Test
  func `passes over a chosen value for part of a condition another covers whole`() throws {
    let snow = Contamination.slushOrWetSnow(depth: Self.depth)
    let stale = try resolve("jet", .paved, snow, given: ["runway-contamination": "water"]).get()

    #expect(try resolve("jet", .paved, snow).get().choices == stale.choices)
    #expect(stale.choices[.runwayContamination] == "slush-wet-snow")
  }

  @Test
  func `refuses a chosen value that doesn't cover the condition`() throws {
    let result = try resolve(
      "metric-twin",
      .paved,
      .wetRunway,
      given: ["runway-surface": "dry"]
    )

    #expect(isWithoutData(result))
  }

  @Test(arguments: [(SurfaceType.paved, "smooth"), (.grooved, "grooved"), (.pfc, "grooved")])
  func `gives a paved runway its texture`(_ surface: SurfaceType, _ texture: String) throws {
    let result = try resolve("jet", surface, nil).get()

    #expect(result.choices[.runwayTexture] == AxisValue(rawValue: texture))
  }

  @Test(arguments: [(.rwyCC(3), 3), (nil, 6)] as [(Contamination?, Double)])
  func `gives a code to an aircraft that reads it`(contamination: Contamination?, code: Double)
    throws
  {
    let result = try resolve("jet", .paved, contamination, .landing).get()

    #expect(result.inputs[.rwycc] == .number(code))
    #expect(result.choices[.runwayContamination] == nil)
  }

  @Test
  func `asks an aircraft that reads no code for the condition it has data for`() throws {
    let landing = try resolve("trainer", .paved, .rwyCC(3), .landing)
    let takeoff = try resolve("trainer", .paved, .rwyCC(3), .takeoff).get()
    let answered = try resolve(
      "trainer",
      .paved,
      .rwyCC(3),
      .landing,
      given: ["runway-contamination": "wet"]
    )
    .get()

    #expect(try #require(question(landing)).1 == ["wet"])
    #expect(takeoff.conditionChoices.valuesByAxis.isEmpty)
    #expect(takeoff.choices == ["runway-surface": "paved"])
    #expect(answered.conditionChoices == ["runway-contamination": "wet"])
  }

  @Test
  func `takes a wet code on turf as wet grass, once the grass is chosen`() throws {
    let grass: Choices = ["runway-surface": "high-grass"]

    let asked = try resolve("metric-twin", .turf, .rwyCC(5))
    let takeoff = try resolve("metric-twin", .turf, .rwyCC(5), given: grass).get()
    let landing = try resolve("metric-twin", .turf, .rwyCC(5), .landing, given: grass).get()

    #expect(try #require(question(asked)).1 == ["short-grass", "high-grass"])
    #expect(takeoff.choices == ["runway-contamination": "wet-grass"])
    #expect(landing.choices == ["runway-contamination": "wet-grass"])
  }

  @Test
  func `has nothing for a code below wet's on turf where the phase has data for wet grass`() throws
  {
    let chosen: Choices = [
      "runway-surface": "high-grass", "runway-contamination": "wet-grass"
    ]
    let grass: Choices = ["runway-surface": "high-grass"]

    let landing = try resolve("metric-twin", .turf, .rwyCC(2), .landing, given: grass).get()

    #expect(isWithoutData(try resolve("metric-twin", .turf, .rwyCC(4))))
    #expect(isWithoutData(try resolve("metric-twin", .turf, .rwyCC(0), given: chosen)))
    #expect(landing.conditionChoices.valuesByAxis.isEmpty)
  }

  @Test
  func `takes the value a wet runway does for a wet code on turf, among several`() throws {
    let wetGrassSurface = (
      declared: #""variations": {"runway-surface": {"absent": ["wet-grass"]}}"#,
      replacement: #""variations": {}"#
    )

    try Fixtures.withAircraft("metric-twin", "standard", replacing: [wetGrassSurface]) {
      aircraft in
      func resolve(_ condition: Contamination) throws -> RunwayResolution {
        try RunwayConditionResolver()
          .resolve(
            surface: .turf,
            contamination: condition,
            phase: .takeoff,
            for: aircraft,
            given: ["runway-surface": "short-grass"]
          )
          .get()
      }

      let code = try resolve(.rwyCC(5))
      #expect(code.choices == (try resolve(.wetRunway).choices))
      #expect(code.assumed?.axis == .runwayContamination)
    }
  }

  @Test
  func `passes over a chosen surface that is another runway's`() throws {
    let turf = try resolve("trainer", .turf, nil, given: ["runway-surface": "paved"]).get()
    let snow = try resolve("jet", .paved, .drySnow, given: ["runway-surface": "paved"]).get()

    #expect(turf.choices == ["runway-surface": "dry-grass"])
    #expect(snow.choices[.runwaySurface] == "contaminated")
  }

  @Test
  func `lets water cover slush where the axis has no slush, and wet cover wet grass`() throws {
    let jet = try Fixtures.package("jet").declaredVariations(in: "afm")
    let twin = try Fixtures.package("metric-twin").declaredVariations(in: "standard")
    func states(_ variations: [String: Variation], _ name: String) throws -> Set<RunwayState>? {
      let axis = try #require(variations["runway-contamination"])
      let value = try axis.value(name)
      return RunwayVocabulary.states(ofContamination: value, in: axis, hasSurfaceAxis: true)
    }
    let surfaceless = Variation.Value(
      name: "wet",
      entry: .init(label: "Wet", implies: [:], effectivity: [])
    )
    let axis = try #require(jet["runway-contamination"])

    #expect(try states(jet, "water") == [.standingWater, .slush])
    #expect(try states(twin, "water") == [.standingWater])
    #expect(try states(jet, "wet") == [.wetPaved])
    #expect(
      RunwayVocabulary.states(ofContamination: surfaceless, in: axis, hasSurfaceAxis: true)
        == [.wetPaved, .wetGrass]
    )
  }
}
