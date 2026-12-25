import Foundation

extension ClimbLevel {
  /// The altitudes between two levels that the climb figures are also read at.
  private static let readingStep = 500.0

  private var hasTemperature: Bool {
    conditions.temperature != nil && conditions.source != .ISA
  }

  /// The levels in ascending order, with one at every multiple of 500 ft between each two.
  static func filled(_ levels: [Self]) -> [Self] {
    let ascending = levels.sorted { $0.altitude < $1.altitude }
    guard let lowest = ascending.first else { return [] }
    return [lowest]
      + zip(ascending, ascending.dropFirst()).flatMap { low, high in
        between(low, high) + (high.altitude > low.altitude ? [high] : [])
      }
  }

  private static func between(_ low: Self, _ high: Self) -> [Self] {
    let bottom = low.altitude.converted(to: .feet).value
    let top = high.altitude.converted(to: .feet).value
    let first = ((bottom / readingStep).rounded(.down) + 1) * readingStep
    return stride(from: first, to: top, by: readingStep).map { feet in
      level(
        at: Measurement(value: feet, unit: .feet),
        between: low,
        high,
        fraction: (feet - bottom) / (top - bottom)
      )
    }
  }

  private static func level(
    at altitude: Measurement<UnitLength>,
    between low: Self,
    _ high: Self,
    fraction: Double
  ) -> Self {
    let below = low.conditions
    let above = high.conditions
    return Self(
      altitude: altitude,
      conditions: Conditions(
        windDirection: direction(below.windDirection, above.windDirection, fraction),
        windSpeed: linear(below.windSpeed, above.windSpeed, fraction),
        temperature: temperature(low, high, fraction),
        seaLevelPressure: pressure(below, above, fraction)
      )
    )
  }

  /// The value a fraction of the way between two, or nil where either is missing.
  static func linear<UnitType: Dimension>(
    _ low: Measurement<UnitType>?,
    _ high: Measurement<UnitType>?,
    _ fraction: Double
  ) -> Measurement<UnitType>? {
    guard let low, let high else { return nil }
    return low + (high.converted(to: low.unit) - low) * fraction
  }

  /// A direction turning the short way from one to the other.
  static func direction(
    _ low: Measurement<UnitAngle>?,
    _ high: Measurement<UnitAngle>?,
    _ fraction: Double
  ) -> Measurement<UnitAngle>? {
    guard let low, let high else { return nil }
    let from = low.converted(to: .degrees).value
    let turn = (high.converted(to: .degrees).value - from).remainder(dividingBy: 360)
    let degrees = (from + turn * fraction).truncatingRemainder(dividingBy: 360)
    return Measurement(value: degrees < 0 ? degrees + 360 : degrees, unit: .degrees)
  }

  /// The temperature between two levels, one without a temperature having the standard one; none
  /// where neither has one.
  private static func temperature(_ low: Self, _ high: Self, _ fraction: Double)
    -> Measurement<UnitTemperature>?
  {
    guard low.hasTemperature || high.hasTemperature else { return nil }
    return linear(
      low.conditions.temperature(at: low.altitude).converted(to: .celsius),
      high.conditions.temperature(at: high.altitude).converted(to: .celsius),
      fraction
    )
  }

  /// The altimeter setting between two levels, one without a setting having the standard one; none
  /// where neither has one.
  private static func pressure(_ low: Conditions, _ high: Conditions, _ fraction: Double)
    -> Measurement<UnitPressure>?
  {
    guard low.hasAltimeterSetting || high.hasAltimeterSetting else { return nil }
    let setting = { (conditions: Conditions) in
      conditions.hasAltimeterSetting
        ? conditions.seaLevelPressure ?? standardSeaLevelPressure : standardSeaLevelPressure
    }
    return linear(setting(low), setting(high), fraction)
  }
}
