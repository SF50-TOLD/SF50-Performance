import Foundation
import Testing

@testable import AircraftPerformance

@Suite
struct `Required inputs` {
  private func inputs(
    _ name: String,
    _ configuration: ConfigurationID,
    for identity: Identity,
    choices: Choices = [:]
  ) throws -> [Variable: InputRequirement] {
    let requirements = try Fixtures.aircraft(name, configuration)
      .requiredInputs(for: [identity], choices: choices)
    return Dictionary(uniqueKeysWithValues: requirements.map { ($0.variable, $0) })
  }

  private func required(_ inputs: [Variable: InputRequirement]) -> Set<Variable> {
    Set(inputs.values.filter(\.isRequired).map(\.variable))
  }

  @Test
  func `asks for what tables, drivers and tests read`() throws {
    let time = try inputs("jet", "afm", for: "climb/time")

    #expect(required(time) == [.altitude, .weight, .isaDeviation])
  }

  @Test
  func `marks an input only an "if given" limit reads as optional`() throws {
    let roll = try inputs("trainer", "poh", for: .takeoffGroundRoll)

    #expect(roll[.crosswind]?.isRequired == false)
    #expect(roll[.weight]?.isRequired == true)
  }

  @Test
  func `marks an input only a refusal's test reads as optional`() throws {
    let run = try inputs("jet", "afm", for: "takeoff/ground-run")

    #expect(run[.depth]?.isRequired == false)
  }

  @Test
  func `gives the variables an input can be derived from, however deeply`() throws {
    let roll = try inputs("metric-twin", "standard", for: .takeoffGroundRoll)

    let headwind = try #require(roll[.headwind])
    #expect(
      Set(headwind.alternatives) == [
        [.windSpeed, .windAngle], [.windSpeed, .windDirection, .runwayHeading]
      ]
    )
    #expect(headwind.isSatisfied(by: [.windSpeed, .windAngle]))
    #expect(!headwind.isSatisfied(by: [.windSpeed]))
  }

  @Test
  func `asks for no carried value and no produced one`() throws {
    let speed = try inputs("jet", "afm", for: "landing/speed-ref")

    #expect(speed["kias"] == nil)
    #expect(speed["v-ref"] == nil)
  }

  @Test
  func `asks for no weight where the weight is solved for`() throws {
    let limit = try inputs("jet", "afm", for: "takeoff/field-length-limit-weight")

    #expect(required(limit) == [.runwayLength, .headwind])
  }

  @Test
  func `reads a correction only where it matches, with the one value it's published for`() throws {
    let dry = try inputs("jet", "afm", for: "landing/distance")
    let snow = try inputs(
      "jet",
      "afm",
      for: "landing/distance",
      choices: ["runway-contamination": "dry-snow"]
    )

    #expect(dry[.depth] == nil)
    let depth = try #require(snow[.depth]?.onlyValue)
    #expect(depth.value == 2)
    #expect(depth.unit == UnitLength.inches)
  }

  @Test(
    arguments: [
      ("landing/distance", "dry-snow", 2, false),
      ("landing/distance", "slush-wet-snow", 0.5, true),
      ("takeoff/rotation-distance", "dry-snow", nil, true)
    ] as [(Identity, AxisValue, Double?, Bool)]
  )
  func `requires no depth in dry snow where corrections are published for one alone`(
    identity: Identity,
    contaminant: AxisValue,
    onlyDepth: Double?,
    isRequired: Bool
  ) throws {
    let found = try inputs(
      "jet",
      "afm",
      for: identity,
      choices: ["runway-contamination": ChosenValues(contaminant)]
    )

    let depth = try #require(found[.depth])
    #expect(depth.onlyValue?.value == onlyDepth)
    #expect(depth.isRequired == isRequired)
  }

  @Test
  func `reads no operand a combination's documents can't give`() throws {
    let run = try inputs("jet", "afm+s1", for: "takeoff/supplement-run")

    #expect(run.isEmpty)
  }
}
