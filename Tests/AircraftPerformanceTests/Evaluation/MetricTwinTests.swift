import RealModule
import Testing

@testable import AircraftPerformance

/// A twin in metric units, whose wind is given by its speed and direction.
private enum MetricTwin {
  static let calm: [String: Double] = [
    "weight": 1800, "altitude": 0, "temperature": 15, "wind-speed": 0, "wind-direction": 90,
    "runway-heading": 90
  ]

  static func read(
    _ identity: String,
    _ changes: [String: Double] = [:],
    configuration: String = "standard",
    choices: [String: VariationChoice] = [:]
  ) throws -> Reading {
    try Fixtures.package("metric-twin").read(
      identity,
      inputs: calm.merging(changes) { $1 },
      choices: choices,
      configuration: configuration,
      preference: .lookup
    )
  }
}

@Suite
struct `Several values and unset equipment` {
  @Test(arguments: ["headwind", "crosswind"])
  func `refuses a wind given both ways`(component: String) {
    let refusal = #expect(throws: Refusal.self) {
      try MetricTwin.read("takeoff/ground-roll", [component: 0])
    }
    #expect(refusal?.kind == .invalid)
  }

  @Test
  func `adds the corrections of values held together`() throws {
    let both = try MetricTwin.read(
      "takeoff/ground-roll",
      choices: ["failure": ["generator", "boot"]]
    )
    #expect(both.value.isApproximatelyEqual(to: 385 * 1.15))
  }

  @Test
  func `refuses the baseline held with another value`() {
    let refusal = #expect(throws: Refusal.self) {
      try MetricTwin.read("takeoff/ground-roll", choices: ["failure": ["none", "boot"]])
    }
    #expect(refusal?.kind == .contradictorySelection)
  }

  @Test
  func `states the values chosen together against those a limit allows`() throws {
    let speed = try MetricTwin.read(
      "takeoff/speed-rotate",
      choices: ["failure": ["generator", "boot"]]
    )
    #expect(
      speed.exceeded.map(\.excess) == [
        .selection(chosen: ["boot", "generator"], allowed: ["none", "generator"])
      ]
    )
  }

  @Test
  func `enforces the limits of equipment the airplane might have until it's chosen`() throws {
    let unchosen = try MetricTwin.read("takeoff/ground-roll", ["weight": 1900])
    #expect(unchosen.exceeded.map(\.name) == ["maximum-weight-small-tires"])

    let large = try MetricTwin.read(
      "takeoff/ground-roll",
      ["weight": 1900],
      choices: ["tires": "large"]
    )
    #expect(large.exceeded.isEmpty)
  }

  @Test
  func `applies a configuration's own baseline and absent values`() throws {
    let cargo = try MetricTwin.read("takeoff/ground-roll", configuration: "cargo")
    #expect(cargo.value == 350)

    let refusal = #expect(throws: Refusal.self) {
      try MetricTwin.read(
        "takeoff/ground-roll",
        configuration: "cargo",
        choices: ["runway-surface": "high-grass"]
      )
    }
    #expect(refusal?.kind == .unknownSelection)
  }

  @Test
  func `refuses an unknown configuration name as a selection`() throws {
    let refusal = #expect(throws: Refusal.self) {
      try MetricTwin.read("takeoff/ground-roll", configuration: "amphibious")
    }
    #expect(refusal?.kind == .unknownSelection)
    #expect(refusal?.isSelection == true)
  }

  @Test
  func `names the input a calculation lacks`() throws {
    let refusal = #expect(throws: Refusal.self) {
      try Fixtures.package("metric-twin").read(
        "takeoff/ground-roll",
        inputs: MetricTwin.calm.filter { $0.key != "weight" },
        configuration: "standard",
        preference: .lookup
      )
    }
    #expect(refusal?.missingInput == "weight")
    #expect(refusal?.kind == .invalid)
  }
}
