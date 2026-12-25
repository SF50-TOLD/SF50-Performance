import Foundation
import MeasurementKit
import RealModule
import Testing

@testable import AircraftPerformance

@Suite
struct `Calculation inputs` {
  private func converted(
    _ name: String,
    _ variable: Variable,
    _ value: Inputs.Value
  ) throws -> Double? {
    var inputs = Inputs()
    inputs[variable] = value
    return try Fixtures.package(name).converted(inputs)[variable.rawValue]
  }

  private func measurement<U: Dimension>(_ value: Double, _ unit: U) -> Inputs.Value {
    .measurement(Measurement<Dimension>(value: value, unit: unit))
  }

  @Test
  func `converts a measurement to the package's unit`() throws {
    let weight = try converted("metric-twin", .weight, measurement(1000, UnitMass.pounds))

    #expect(try #require(weight).isApproximatelyEqual(to: 453.592, absoluteTolerance: 1e-3))
  }

  @Test(arguments: [(Variable.isaDeviation, 18.0), (.temperature, 50)])
  func `scales a temperature deviation without the offset of a temperature`(
    variable: Variable,
    fahrenheit: Double
  ) throws {
    let value = try converted("jet", variable, measurement(10, UnitTemperature.celsius))

    #expect(try #require(value).isApproximatelyEqual(to: fahrenheit))
  }

  @Test(
    arguments: [
      ("trainer", .weight, Measurement(value: 1133.98, unit: UnitMass.kilograms), 2500),
      ("trainer", .weight, Measurement(value: 1133.980_925, unit: UnitMass.kilograms), 2500),
      ("trainer", .weight, Measurement(value: 40_000, unit: UnitMass.ounces), 2500),
      ("trainer", .weight, Measurement(value: 2100.0 / 14, unit: UnitMass.stones), 2100),
      ("trainer", .weight, Measurement(value: 1.25, unit: UnitMass.shortTons), 2500),
      ("trainer", .weight, Measurement(value: 1179.3392, unit: UnitMass.kilograms), 2600),
      ("trainer", .headwind, Measurement(value: 37.04, unit: UnitSpeed.kilometersPerHour), 20),
      ("trainer", .altitude, Measurement(value: 9448.8, unit: UnitLength.meters), 31_000),
      ("trainer", .temperature, Measurement(value: 32, unit: UnitTemperature.fahrenheit), 0),
      (
        "trainer", "altimeter-setting",
        Measurement(value: 1013.207_481_190_027_2, unit: UnitPressure.hectopascals), 29.92
      ),
      ("trainer", .fuel, Measurement(value: 37.854_117_84, unit: UnitVolume.liters), 10),
      (
        "jet", "engine-fuel-flow",
        Measurement(
          value: 75.708_235_68,
          unit: UnitVolumetricFlowRate(volume: .liters, per: .hours)
        ), 20
      ),
      ("metric-twin", .isaDeviation, Measurement(value: 66.6, unit: UnitTemperature.fahrenheit), 37)
    ] as [(String, Variable, Measurement<Dimension>, Double)]
  )
  func `converts a printed value given in another unit to that value`(
    name: String,
    variable: Variable,
    given: Measurement<Dimension>,
    printed: Double
  ) throws {
    #expect(try converted(name, variable, .measurement(given)) == printed)
  }

  @Test(arguments: [(0.0, 1.0), (100, 3)])
  func `reads a table at an edge that is a repeating decimal in its own unit`(
    fahrenheit: Double,
    factor: Double
  ) throws {
    func outcome(_ temperature: Double) throws -> Figure {
      var inputs = Inputs()
      inputs.set(.temperature, Measurement(value: temperature, unit: UnitTemperature.fahrenheit))
      return Calculation(aircraft: try Fixtures.aircraft("trainer", "poh"), inputs: inputs)
        .evaluate("takeoff/temperature-factor")
    }
    let beyond = fahrenheit + (fahrenheit == 0 ? -1e-6 : 1e-6)

    #expect(try outcome(fahrenheit).value == factor)
    #expect(try outcome(beyond).refusal?.isWantOfData == true)
  }

  @Test
  func `reads a table at an edge for the temperature its deviation gives`() throws {
    var inputs = Inputs()
    inputs.set(.weight, Measurement(value: 2000, unit: UnitMass.pounds))
    inputs.set(.altitude, Measurement(value: 6500, unit: UnitLength.feet))
    // The standard temperature at 6500 ft is 2.1222 °C, which the sum misses in its last digit.
    inputs.set(.isaDeviation, Measurement(value: -2.1222, unit: UnitTemperature.celsius))
    for wind in [Variable.headwind, .tailwind] {
      inputs.set(wind, Measurement(value: 0, unit: UnitSpeed.knots))
    }
    inputs.set(.slope, Measurement(value: 0, unit: UnitSlope.percent))

    let figure = Calculation(aircraft: try Fixtures.aircraft("commuter", "afm"), inputs: inputs)
      .evaluate(.takeoffGroundRoll)

    #expect(figure.value == 800)
  }

  @Test
  func `keeps a value beyond an edge, or in the package's unit, as it is`() throws {
    let beyond = try converted("trainer", .weight, measurement(1133.980_95, UnitMass.kilograms))
    let given = try converted("trainer", .weight, measurement(2500.000_000_000_1, UnitMass.pounds))

    #expect(try #require(beyond) > 2500)
    #expect(given == 2500.000_000_000_1)
  }

  @Test(
    arguments: [
      ("trainer", .weight, .number(2000)),
      (
        "trainer", .weight,
        .measurement(Measurement<Dimension>(value: 2000, unit: UnitLength.feet))
      ),
      ("jet", .slope, .number(1)),
      (
        "jet", "percent-power",
        .measurement(Measurement<Dimension>(value: 65, unit: UnitSlope.percent))
      )
    ] as [(String, Variable, Inputs.Value)]
  )
  func `refuses a value in no unit the package's converts from`(
    name: String,
    variable: Variable,
    value: Inputs.Value
  ) {
    let refusal = #expect(throws: Refusal.self) { try converted(name, variable, value) }

    #expect(refusal?.kind == .invalid)
  }

  @Test(arguments: ["v-ref", "kias", "landing/distance"] as [Variable])
  func `refuses what the package produces or carries`(variable: Variable) {
    let refusal = #expect(throws: Refusal.self) { try converted("jet", variable, .number(1)) }

    #expect(refusal?.kind == .invalid)
  }

  @Test
  func `replaces the wind and the temperature whole`() {
    var environment = Inputs()
    environment.set(.headwind, number: 0)
    environment.set(.tailwind, number: 0)
    environment.set(.isaDeviation, number: 0)
    environment.set(.altitude, number: 1000)
    var pilot = Inputs()
    pilot.set(.windSpeed, number: 10)
    pilot.set(.temperature, number: 20)

    #expect(
      environment.merging(pilot).variables == [.windSpeed, .temperature, .altitude]
    )
  }

  @Test
  func `gives a loadout's additional inputs over its own`() {
    var additional = Inputs()
    additional.set(.weight, Measurement(value: 900, unit: UnitMass.kilograms))
    let loadout = Loadout(
      weight: .init(value: 800, unit: .kilograms),
      fuel: .volume(.init(value: 20, unit: .gallons)),
      additionalInputs: additional
    )

    #expect(loadout.inputs[.weight] == measurement(900, UnitMass.kilograms))
    #expect(loadout.inputs.variables == [.weight, .fuel])
  }
}
