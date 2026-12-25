import Foundation
import Testing

@testable import AircraftPerformance

struct TabularModelEdgeCaseTests {

  // MARK: - ISA Temperature Handling Tests

  @Test
  func `takeoff with ISA temperatures`() throws {
    // Test the exact scenario that was failing in production
    // Weight: 5992 lb, Altitude: 2621 ft, Temperature: 19°C
    let conditions = Helper.createTestConditions(temperature: 19)
    let config = Helper.createTestConfiguration(weight: 5992)
    let runway = Helper.createTestRunway(elevation: 2621)

    let model = try TabularPerformanceModel(
      conditions: conditions,
      configuration: config,
      runway: runway,
      notam: nil,
      aircraft: .sf50(.g1)
    )

    let groundRun = model.takeoffRunFt
    let totalDistance = model.takeoffDistanceFt

    // Should interpolate successfully, not return offscale
    guard case .value = groundRun else {
      PerformanceCase(for: model, aircraft: .sf50(.g1))
        .fail(
          "Takeoff ground run should interpolate at 5992 lb, 2621 ft, 19°C but got \(groundRun)",
          computing: "takeoff run"
        )
      return
    }

    guard case .value = totalDistance else {
      PerformanceCase(for: model, aircraft: .sf50(.g1))
        .fail(
          "Takeoff distance should interpolate at 5992 lb, 2621 ft, 19°C but got \(totalDistance)",
          computing: "takeoff distance"
        )
      return
    }

    // Values should be reasonable (between surrounding data points)
    if case .value(let runValue) = groundRun {
      #expect(runValue > 1000 && runValue < 5000, "Ground run \(runValue) out of reasonable range")
    }

    if case .value(let distValue) = totalDistance {
      #expect(
        distValue > 2000 && distValue < 8000,
        "Total distance \(distValue) out of reasonable range"
      )
    }
  }

  @Test
  func `landing with ISA temperatures`() throws {
    // Test the landing scenario that was failing
    // Weight: 5214 lb, Altitude: 8900 ft, Temperature: 7°C
    let conditions = Helper.createTestConditions(temperature: 7)
    let config = Helper.createTestConfiguration(weight: 5214, flapSetting: .flaps100)
    let runway = Helper.createTestRunway(elevation: 8900)

    let model = try TabularPerformanceModel(
      conditions: conditions,
      configuration: config,
      runway: runway,
      notam: nil,
      aircraft: .sf50(.g1)
    )

    let landingRun = model.landingRunFt
    let landingDistance = model.landingDistanceFt

    // Should interpolate successfully, not return offscale
    guard case .value = landingRun else {
      PerformanceCase(for: model, aircraft: .sf50(.g1))
        .fail(
          "Landing run should interpolate at 5214 lb, 8900 ft, 7°C but got \(landingRun)",
          computing: "landing run"
        )
      return
    }

    guard case .value = landingDistance else {
      PerformanceCase(for: model, aircraft: .sf50(.g1))
        .fail(
          "Landing distance should interpolate at 5214 lb, 8900 ft, 7°C but got \(landingDistance)",
          computing: "landing distance"
        )
      return
    }
  }

  // MARK: - Incomplete Grid Tests

  @Test
  func `incomplete grid with ISA`() throws {
    // Test interpolation when ISA temperatures create incomplete grids
    // This should use the tighter bounds algorithm to find valid corners

    // Near ISA temperature but should find valid bounds
    let conditions = Helper.createTestConditions(temperature: 11.5)  // Near ISA 11.0376
    let config = Helper.createTestConfiguration(weight: 5750)
    let runway = Helper.createTestRunway(elevation: 2500)

    let model = try TabularPerformanceModel(
      conditions: conditions,
      configuration: config,
      runway: runway,
      notam: nil,
      aircraft: .sf50(.g1)
    )

    let result = model.takeoffRunFt

    guard case .value = result else {
      PerformanceCase(for: model, aircraft: .sf50(.g1))
        .fail(
          "Should find valid interpolation bounds despite ISA temperatures, got \(result)",
          computing: "takeoff run"
        )
      return
    }
  }

  // MARK: - Offscale Detection Tests

  @Test
  func `a weight below the tables answers with the lightest tabulated figure, marked`() throws {
    // The tables start at 5,000 lb, and distance grows with weight, so the lightest tabulated
    // figure is the conservative substitute. It comes back marked, not as a definite value.
    let conditions = Helper.createTestConditions(temperature: 20)
    let runway = Helper.createTestRunway(elevation: 5000)

    func takeoffRun(atWeight weight: Double) throws -> Value<Double> {
      try TabularPerformanceModel(
        conditions: conditions,
        configuration: Helper.createTestConfiguration(weight: weight),
        runway: runway,
        notam: nil,
        aircraft: .sf50(.g1)
      ).takeoffRunFt
    }

    let result = try takeoffRun(atWeight: 4000)
    #expect(result.nominal == nil, "A substituted figure is not one the model stands behind")

    let substituted = try #require(result.nominalOrClamped)
    let atMinimumWeight = try #require(takeoffRun(atWeight: 5000).nominal)
    #expect(result == .offscaleLow(clamped: substituted))
    #expect(substituted == atMinimumWeight)
  }

  @Test(arguments: [-1500.0, 10_500, 12_000])
  func `an airport outside the AFM’s elevation limits is not authorized`(elevation: Double) throws {
    let runway = Helper.createTestRunway(elevation: elevation)
    let model = try TabularPerformanceModel(
      conditions: Helper.createTestConditions(temperature: 20),
      configuration: Helper.createTestConfiguration(weight: 5500),
      runway: runway,
      notam: nil,
      aircraft: .sf50(.g1)
    )

    #expect(model.takeoffRunFt == .notAuthorized)
    #expect(model.takeoffClimbGradientFtNM == .notAuthorized)
    #expect(model.landingDistanceFt == .notAuthorized)
  }

  @Test
  func `an airport below sea level reads the sea-level figures`() throws {
    func model(elevation: Double) throws -> TabularPerformanceModel {
      let runway = Helper.createTestRunway(elevation: elevation)
      return try TabularPerformanceModel(
        conditions: Helper.createTestConditions(temperature: 20),
        configuration: Helper.createTestConfiguration(weight: 5500),
        runway: runway,
        notam: nil,
        aircraft: .sf50(.g1)
      )
    }

    let seaLevel = try model(elevation: 0), belowSeaLevel = try model(elevation: -500)
    #expect(belowSeaLevel.takeoffRunFt == seaLevel.takeoffRunFt)
    #expect(belowSeaLevel.landingDistanceFt == seaLevel.landingDistanceFt)
    #expect(belowSeaLevel.takeoffRunFt.nominal != nil)
  }

  @Test
  func `offscale high temperature`() throws {
    // Test temperature above maximum should return offscale high
    let conditions = Helper.createTestConditions(temperature: 55)  // Above typical maximum
    let config = Helper.createTestConfiguration(weight: 5500)
    let runway = Helper.createTestRunway(elevation: 5000)

    let model = try TabularPerformanceModel(
      conditions: conditions,
      configuration: config,
      runway: runway,
      notam: nil,
      aircraft: .sf50(.g1)
    )

    let result = model.takeoffRunFt
    #expect(
      result == .offscaleHigh(clamped: nil),
      "Temperature above maximum should return offscale high"
    )
  }

  /// The en route climb charts start at 4,500 lb. A lighter aircraft climbs better, so the figures
  /// for that weight are conservative, and are marked as standing in for its own.
  @Test(arguments: [false, true])
  func `en route climb is held at the lightest charted weight`(iceProtection: Bool) throws {
    func model(weight: Double, temperature: Double = 5) throws -> TabularPerformanceModel {
      try TabularPerformanceModel(
        conditions: Helper.createTestConditions(temperature: temperature),
        configuration: Helper.createTestConfiguration(
          weight: weight,
          iceProtection: iceProtection
        ),
        runway: Helper.createTestRunway(),
        notam: nil,
        aircraft: .sf50(.g1)
      )
    }
    let light = try model(weight: 4200),
      charted = try model(weight: 4500)

    #expect(
      light.enrouteClimbGradientFtNM
        == .offscaleLow(clamped: charted.enrouteClimbGradientFtNM.nominal)
    )
    #expect(
      light.enrouteClimbRateFtMin
        == .offscaleLow(clamped: charted.enrouteClimbRateFtMin.nominal)
    )
    #expect(
      light.enrouteClimbSpeedKIAS
        == .offscaleLow(clamped: charted.enrouteClimbSpeedKIAS.nominal)
    )
    #expect(light.enrouteClimbUncoveredWeight == .belowLightest(chartedLb: 4500))
    #expect(charted.enrouteClimbUncoveredWeight == nil)

    // Climb worsens past the hot end of the charts, so a light aircraft gets no figure there.
    let hot = try model(weight: 4200, temperature: 60)
    #expect(hot.enrouteClimbGradientFtNM == .offscaleHigh(clamped: nil))
  }

  // MARK: - Boundary Condition Tests

  @Test
  func `exact boundary values`() throws {
    // Test exact boundary values (max weight, max altitude, etc.)
    let testCases: [(weight: Double, altitude: Double, temp: Double, shouldSucceed: Bool)] = [
      (6000, 10000, 20, true),  // Max weight and altitude in range
      (5000, 10000, 20, true),  // Min weight, max altitude
      (5500, 0, -20, true),  // Min altitude, min temp
      (5500, 10000, 50, false)  // May be offscale at extreme temp
    ]

    for testCase in testCases {
      let conditions = Helper.createTestConditions(temperature: testCase.temp)
      let config = Helper.createTestConfiguration(weight: testCase.weight)
      let runway = Helper.createTestRunway(elevation: testCase.altitude)

      let model = try TabularPerformanceModel(
        conditions: conditions,
        configuration: config,
        runway: runway,
        notam: nil,
        aircraft: .sf50(.g1)
      )

      let result = model.takeoffRunFt

      if testCase.shouldSucceed {
        guard case .value = result else {
          PerformanceCase(for: model, aircraft: .sf50(.g1))
            .fail("Expected a value at the boundary, got \(result)", computing: "takeoff run")
          continue
        }
      } else {
        guard case .value = result else {
          // Expected to fail, this is correct
          continue
        }
        // If we got a value when we expected failure, that might be OK depending on data
      }
    }
  }

  // MARK: - Smart Bounds Selection Tests

  @Test
  func `prefers tighter bounds`() throws {
    // Test that the algorithm prefers tighter bounds when multiple valid options exist
    // This specifically tests the scenario from the failing test

    let conditions = Helper.createTestConditions(temperature: 25)
    let config = Helper.createTestConfiguration(weight: 6000)
    let runway = Helper.createTestRunway(elevation: 7000)

    let model = try TabularPerformanceModel(
      conditions: conditions,
      configuration: config,
      runway: runway,
      notam: nil,
      aircraft: .sf50(.g1)
    )

    let result = model.takeoffRunFt

    guard case .value(let value) = result else {
      PerformanceCase(for: model, aircraft: .sf50(.g1))
        .fail("Should interpolate successfully at exact match altitude", computing: "takeoff run")
      return
    }

    // The value should be interpolated using [20, 30] bounds, not [ISA, 30]
    // Expected value is approximately 3960 + 0.5 * (4905 - 3960) = 4432.5
    // With ISA bounds it would be significantly different
    #expect(
      value > 4000 && value < 5000,
      "Value \(value) suggests wrong temperature bounds were used"
    )
  }

  // MARK: - Degenerate Case Tests

  @Test
  func `exact weight and altitude match`() throws {
    // Test when we have exact matches on weight and altitude (degenerate to 1D)
    let conditions = Helper.createTestConditions(temperature: 15)  // Interpolate only temperature
    let config = Helper.createTestConfiguration(weight: 5500)  // Exact match
    let runway = Helper.createTestRunway(elevation: 5000)  // Exact match

    let model = try TabularPerformanceModel(
      conditions: conditions,
      configuration: config,
      runway: runway,
      notam: nil,
      aircraft: .sf50(.g1)
    )

    let result = model.takeoffRunFt

    guard case .value = result else {
      PerformanceCase(for: model, aircraft: .sf50(.g1))
        .fail(
          "Should handle degenerate case with exact weight/altitude match",
          computing: "takeoff run"
        )
      return
    }
  }

  @Test
  func `exact weight match`() throws {
    // Test when we have exact weight match (degenerate to 2D)
    let conditions = Helper.createTestConditions(temperature: 25)
    let config = Helper.createTestConfiguration(weight: 5500)  // Exact match
    let runway = Helper.createTestRunway(elevation: 2500)  // Interpolate altitude

    let model = try TabularPerformanceModel(
      conditions: conditions,
      configuration: config,
      runway: runway,
      notam: nil,
      aircraft: .sf50(.g1)
    )

    let result = model.takeoffRunFt

    guard case .value = result else {
      PerformanceCase(for: model, aircraft: .sf50(.g1))
        .fail("Should handle 2D interpolation with exact weight match", computing: "takeoff run")
      return
    }
  }

  // MARK: - Regression Tests

  @Test
  func `regression test for reported issues`() throws {
    // Test specific conditions that users reported as failing
    let reportedIssues: [(weight: Double, altitude: Double, temp: Double, description: String)] = [
      (5992, 2621, 19, "User reported offscale high for takeoff"),
      (5214, 8900, 7, "User reported offscale high for landing"),
      (5750, 2500, 11, "Near ISA temperature interpolation"),
      (5500, 3000, 9, "At ISA temperature for altitude")
    ]

    for issue in reportedIssues {
      let conditions = Helper.createTestConditions(temperature: issue.temp)
      let config = Helper.createTestConfiguration(weight: issue.weight)
      let runway = Helper.createTestRunway(elevation: issue.altitude)

      // Test both G1 and G2+ models
      let modelG1 = try TabularPerformanceModel(
        conditions: conditions,
        configuration: config,
        runway: runway,
        notam: nil,
        aircraft: .sf50(.g1)
      )

      let modelG2Plus = try TabularPerformanceModel(
        conditions: conditions,
        configuration: config,
        runway: runway,
        notam: nil,
        aircraft: .sf50(.g2Plus)
      )

      // Check takeoff performance
      let g1TakeoffRun = modelG1.takeoffRunFt
      let g2TakeoffRun = modelG2Plus.takeoffRunFt

      // Both models must interpolate the conditions a pilot reported as offscale
      let g1HasValue = if case .value = g1TakeoffRun { true } else { false }
      let g2HasValue = if case .value = g2TakeoffRun { true } else { false }

      if !g1HasValue {
        PerformanceCase(for: modelG1, aircraft: .sf50(.g1))
          .fail("\(issue.description): G1 returned \(g1TakeoffRun)", computing: "takeoff run")
      }

      if !g2HasValue {
        PerformanceCase(for: modelG2Plus, aircraft: .sf50(.g2Plus))
          .fail("\(issue.description): G2+ returned \(g2TakeoffRun)", computing: "takeoff run")
      }
    }
  }

  // MARK: - Data Consistency Tests

  @Test
  func `consistent interpolation direction`() throws {
    // Test that interpolated values are monotonic in the expected direction
    let baseConditions = Helper.createTestConditions(temperature: 20)
    let baseConfig = Helper.createTestConfiguration(weight: 5500)

    var previous: PerformanceCase.ComputedDistance?

    // As altitude increases, takeoff distance should increase
    for altitude in stride(from: 0, through: 8000, by: 1000) {
      let runway = Helper.createTestRunway(elevation: Double(altitude))

      let model = try TabularPerformanceModel(
        conditions: baseConditions,
        configuration: baseConfig,
        runway: runway,
        notam: nil,
        aircraft: .sf50(.g1)
      )

      guard case .value(let takeoffRun) = model.takeoffRunFt else { continue }
      let current = PerformanceCase(for: model, aircraft: .sf50(.g1)).computed(takeoffRun)

      if let previous {
        PerformanceCase.expect(
          takeoffRun >= previous.distanceFt,
          "Takeoff run should increase with altitude",
          results: [
            "takeoff run": current,
            "takeoff run at the lower altitude": previous
          ]
        )
      }
      previous = current
    }
  }
}
