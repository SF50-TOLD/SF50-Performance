import Foundation
import Testing

@testable import AircraftPerformance

@Suite
struct `Operating limitations` {
  @Test
  func `gives each phase its own limit, in its unit`() throws {
    let limits = try Fixtures.aircraft("trainer", "poh").limitations

    #expect(limits.maxTakeoffWeight() == Measurement(value: 2500, unit: .pounds))
    #expect(limits.maxLandingWeight() == Measurement(value: 2300, unit: .pounds))
    #expect(limits.maxTailwind(.takeoff) == Measurement(value: 10, unit: .knots))
  }

  @Test
  func `gives the most restrictive of the limits that might apply`() throws {
    let limits = try Fixtures.aircraft("metric-twin", "standard").limitations

    #expect(limits.maximum(.weight)?.value == .number(1800))
    #expect(limits.maximum(.weight, choices: ["tires": "large"])?.value == .number(2000))
  }

  @Test
  func `leaves out a limit the airframe rules out`() throws {
    let airframe = Airframe(embodied: [])
    let unmodified = try Fixtures.aircraft("trainer", "poh", airframe: airframe)
    let unstated = try Fixtures.aircraft("trainer", "poh")

    #expect(unstated.limitations.maxRampWeight() == Measurement(value: 2550, unit: .pounds))
    #expect(unmodified.limitations.maxRampWeight() == nil)
  }

  @Test
  func `bounds nothing by a limit recorded only`() throws {
    let limits = try Fixtures.aircraft("trainer", "poh").limitations

    #expect(limits.all.contains { $0.name == "demonstrated-crosswind" })
    #expect(limits.maxCrosswind(.takeoff) == nil)
  }
}
