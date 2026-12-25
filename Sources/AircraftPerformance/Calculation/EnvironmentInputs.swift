public import Foundation
import MeasurementKit

/// Where an input derived from a runway and the weather came from.
public enum InputOrigin: Sendable, Hashable {
  /// The weather.
  case conditions

  /// The runway.
  case runway

  /// The caller.
  case caller

  /// There is no altimeter setting, so the field elevation is taken as the pressure altitude.
  case fieldElevation

  /// No temperature is reported, or the conditions are ISA, so the deviation from the standard
  /// atmosphere is taken as zero.
  case standardAtmosphere

  /// The runway's gradient is unknown, so it is taken as level.
  case assumedLevel

  /// No gust is reported, so the wind is taken as steady.
  case assumedSteadyWind

  /// The wind is variable or unreported, so no component of it is counted.
  case undirectedWind

  /// There is no course or no wind speed, so a climb is figured without wind.
  case assumedStillAir
}

/// Inputs derived from a runway and the weather, with where each came from.
///
/// Directions are given in degrees true, which both sources are.
public struct EnvironmentInputs: Hashable, Sendable {
  private static let noWind = Measurement(value: 0, unit: UnitSpeed.knots)

  /// The parts of a unit a pressure altitude is kept to, which leaves out the noise of working it
  /// out: one that falls on the edge of a table is on it.
  private static let pressureAltitudeParts = 1e6

  /// The inputs.
  public private(set) var inputs = Inputs()

  /// Where each input came from.
  public private(set) var origins: [Variable: InputOrigin] = [:]

  /// The inputs for a takeoff from or landing on a runway.
  ///
  /// - Parameters:
  ///   - runway: The runway.
  ///   - conditions: The weather.
  ///   - windGust: The peak gust, when one is reported. With no wind speed to compare it with, no
  ///     gust factor is given, so that a figure that takes one refuses.
  ///   - obstacleHeight: For a package whose tables take the height a distance clears.
  public init(
    runway: RunwayInput,
    conditions: Conditions,
    windGust: Measurement<UnitSpeed>? = nil,
    obstacleHeight: Measurement<UnitLength>? = nil
  ) {
    addAtmosphere(elevation: runway.elevation, conditions: conditions)
    addWind(conditions, heading: runway.trueHeading)
    addGustFactor(conditions, gust: windGust)
    addSurface(of: runway)
    if let obstacleHeight { add(.obstacleHeight, obstacleHeight, from: .caller) }
  }

  /// The pressure altitude and temperature only, for a climb.
  public init(elevation: Measurement<UnitLength>, conditions: Conditions) {
    addAtmosphere(elevation: elevation, conditions: conditions)
  }

  /// Adds the wind along a climb's course, as a headwind and a tailwind under both of the names a
  /// package may read them by. A speed or direction that is none gives neither, so that a figure
  /// that takes one refuses.
  ///
  /// - Parameters:
  ///   - conditions: The weather at the altitude.
  ///   - course: The true course flown, or nil where none is given.
  mutating func addAlongTrackWind(_ conditions: Conditions, course: Measurement<UnitAngle>?) {
    guard let speed = conditions.windSpeed, speed.value == 0 || course != nil else {
      addAlongTrack(from: .assumedStillAir)
      return
    }
    guard speed.value != 0, let course else {
      addAlongTrack(from: .conditions)
      return
    }
    guard let direction = conditions.windDirection else {
      addAlongTrack(from: .undirectedWind)
      return
    }
    let angle = Wind.relativeAngle(
      direction: direction.converted(to: .degrees).value,
      heading: course.converted(to: .degrees).value
    )
    guard let wind = try? Wind.components(speed: speed.value, angle: angle) else { return }
    addAlongTrack(
      headwind: Measurement(value: wind.headwind, unit: speed.unit),
      tailwind: Measurement(value: wind.tailwind, unit: speed.unit),
      from: .conditions
    )
  }

  private mutating func addAlongTrack(
    headwind: Measurement<UnitSpeed> = noWind,
    tailwind: Measurement<UnitSpeed> = noWind,
    from origin: InputOrigin
  ) {
    for variable in [Variable.headwind, .headwindAtAltitude] {
      add(variable, headwind, from: origin)
    }
    for variable in [Variable.tailwind, .tailwindAtAltitude] {
      add(variable, tailwind, from: origin)
    }
  }

  private mutating func add<U: Dimension>(
    _ variable: Variable,
    _ measurement: Measurement<U>,
    from origin: InputOrigin
  ) {
    inputs.set(variable, measurement)
    origins[variable] = origin
  }

  private mutating func addAtmosphere(
    elevation: Measurement<UnitLength>,
    conditions: Conditions
  ) {
    let pressureAltitude = conditions.pressureAltitude(elevation: elevation)
    let parts = Self.pressureAltitudeParts
    add(
      .altitude,
      Measurement(
        value: (pressureAltitude.value * parts).rounded() / parts,
        unit: pressureAltitude.unit
      ),
      from: conditions.hasAltimeterSetting ? .conditions : .fieldElevation
    )
    if let temperature = conditions.temperature, conditions.source != .ISA {
      add(.temperature, temperature, from: .conditions)
    } else {
      add(
        .isaDeviation,
        Measurement(value: 0, unit: UnitTemperature.celsius),
        from: .standardAtmosphere
      )
    }
  }

  /// Gives the wind in one form: its speed and direction where both are known, else no component
  /// along the runway, and none across it only where it is calm.
  private mutating func addWind(_ conditions: Conditions, heading: Measurement<UnitAngle>) {
    switch (conditions.windSpeed, conditions.windDirection) {
      case let (speed?, _) where speed.value == 0:
        addNoComponent(of: [.headwind, .tailwind, .crosswind], from: .conditions)
      case let (speed?, direction?):
        add(.windSpeed, speed, from: .conditions)
        add(.windDirection, direction, from: .conditions)
        add(.runwayHeading, heading, from: .runway)
      default:
        addNoComponent(of: [.headwind, .tailwind], from: .undirectedWind)
    }
  }

  private mutating func addNoComponent(of variables: [Variable], from origin: InputOrigin) {
    for variable in variables { add(variable, Self.noWind, from: origin) }
  }

  private mutating func addGustFactor(_ conditions: Conditions, gust: Measurement<UnitSpeed>?) {
    guard let gust else {
      add(.gustFactor, Self.noWind, from: .assumedSteadyWind)
      return
    }
    guard let speed = conditions.windSpeed else { return }
    let excess = gust - speed
    add(.gustFactor, excess.value > 0 ? excess : Self.noWind, from: .conditions)
  }

  private mutating func addSurface(of runway: RunwayInput) {
    let gradient = runway.hasKnownGradient ? Double(runway.gradient) : 0
    add(
      .slope,
      Measurement(value: gradient, unit: UnitSlope.ratio).converted(to: .percent),
      from: runway.hasKnownGradient ? .runway : .assumedLevel
    )
    add(.airportElevation, runway.elevation, from: .runway)
  }
}
