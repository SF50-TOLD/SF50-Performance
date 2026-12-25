import Foundation
import RealModule
import Testing

@testable import AircraftPerformance

@Suite
struct `Environment inputs` {
  private func runway(elevation: Double = 500, gradient: Float? = 0.02) -> RunwayInput {
    RunwayInput(
      id: "09",
      elevation: .init(value: elevation, unit: .feet),
      trueHeading: .init(value: 90, unit: .degrees),
      gradient: gradient ?? 0,
      length: .init(value: 3000, unit: .feet),
      takeoffRun: nil,
      takeoffDistance: nil,
      landingDistance: nil,
      surfaceType: .paved,
      recordedSurfaceType: .paved,
      hasKnownGradient: gradient != nil,
      notam: nil,
      airportVariation: .init(value: 0, unit: .degrees),
      thresholdCrossingHeight: nil,
      glidepathAngle: nil,
      displacedThresholdDistance: nil
    )
  }

  private func conditions(speed: Double?, direction: Double?) -> Conditions {
    Conditions(
      windDirection: direction.map { .init(value: $0, unit: .degrees) },
      windSpeed: speed.map { .init(value: $0, unit: .knots) },
      temperature: .init(value: 20, unit: .celsius)
    )
  }

  private func value(_ environment: EnvironmentInputs, _ variable: Variable) -> Double? {
    guard case .measurement(let measurement) = environment.inputs[variable] else { return nil }
    return measurement.value
  }

  @Test(
    arguments: [
      (10.0, 180.0, [Variable.windSpeed, .windDirection, .runwayHeading], InputOrigin.conditions),
      (0, 180, [.headwind, .tailwind, .crosswind], .conditions),
      (10, nil, [.headwind, .tailwind], .undirectedWind),
      (nil, nil, [.headwind, .tailwind], .undirectedWind)
    ] as [(Double?, Double?, [Variable], InputOrigin)]
  )
  func `gives the wind in one form`(
    speed: Double?,
    direction: Double?,
    variables: [Variable],
    origin: InputOrigin
  ) {
    let environment = EnvironmentInputs(
      runway: runway(),
      conditions: conditions(speed: speed, direction: direction)
    )
    let wind: Set<Variable> = [
      .headwind, .tailwind, .crosswind, .windSpeed, .windDirection, .runwayHeading
    ]

    #expect(environment.inputs.variables.intersection(wind) == Set(variables))
    #expect(environment.origins[variables[0]] == origin)
  }

  @Test
  func `keeps a pressure altitude below sea level and takes ISA as no deviation`() {
    let environment = EnvironmentInputs(
      elevation: .init(value: -100, unit: .feet),
      conditions: Conditions()
    )

    #expect(value(environment, .altitude) == -100)
    #expect(environment.origins[.altitude] == .fieldElevation)
    #expect(value(environment, .isaDeviation) == 0)
    #expect(environment.origins[.isaDeviation] == .standardAtmosphere)
    #expect(environment.inputs.variables == [.altitude, .isaDeviation])
  }

  @Test(arguments: [(9900.0, 29.82, 10_000.0), (100, 30.02, 0)])
  func `works a pressure altitude out to an exact number of feet`(
    elevation: Double,
    altimeter: Double,
    expected: Double
  ) {
    let environment = EnvironmentInputs(
      elevation: .init(value: elevation, unit: .feet),
      conditions: Conditions(
        seaLevelPressure: .init(value: altimeter, unit: .inchesOfMercury)
      )
    )

    #expect(value(environment, .altitude) == expected)
  }

  @Test(
    arguments: [
      (25.0, 15.0, InputOrigin.conditions),
      (nil, 0, .assumedSteadyWind)
    ] as [(Double?, Double, InputOrigin)]
  )
  func `gives the gust above the wind speed`(gust: Double?, factor: Double, origin: InputOrigin) {
    let environment = EnvironmentInputs(
      runway: runway(),
      conditions: conditions(speed: 10, direction: 90),
      windGust: gust.map { .init(value: $0, unit: .knots) }
    )

    #expect(value(environment, .gustFactor) == factor)
    #expect(environment.origins[.gustFactor] == origin)
  }

  @Test
  func `gives no gust factor for a gust with no wind speed`() {
    let environment = EnvironmentInputs(
      runway: runway(),
      conditions: conditions(speed: nil, direction: 20),
      windGust: .init(value: 25, unit: .knots)
    )

    #expect(environment.inputs[.gustFactor] == nil)
    #expect(environment.origins[.gustFactor] == nil)
  }

  @Test(
    arguments: [
      (0.02, 2.0, InputOrigin.runway),
      (nil, 0, .assumedLevel)
    ] as [(Float?, Double, InputOrigin)]
  )
  func `gives the slope in percent, level where unknown`(
    gradient: Float?,
    slope: Double,
    origin: InputOrigin
  ) throws {
    let environment = EnvironmentInputs(
      runway: runway(gradient: gradient),
      conditions: Conditions()
    )

    #expect(
      try #require(value(environment, .slope)).isApproximatelyEqual(
        to: slope,
        relativeTolerance: 1e-6
      )
    )
    #expect(environment.origins[.slope] == origin)
  }
}
