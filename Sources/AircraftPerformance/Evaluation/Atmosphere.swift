/// Standard temperature, to convert between a temperature and its ISA deviation.
///
/// The standard temperature at a pressure altitude is the ICAO standard atmosphere's, unless a manual
/// defines its own (``Definition``), as a sea level value changing linearly with pressure altitude.
enum Atmosphere {
  private static let seaLevel = 15.0
  private static let lowest = -5_000.0

  /// Each layer's top, in geopotential metres, and its temperature gradient in °C per metre, upward
  /// from sea level; the lowest layer's gradient holds down to ``lowest``.
  private static let layers: [(top: Double, gradient: Double)] = [
    (11_000, -6.5e-3), (20_000, 0), (32_000, 1.0e-3), (47_000, 2.8e-3), (51_000, 0),
    (71_000, -2.8e-3), (80_000, -2.0e-3)
  ]

  private static let metres: [String: Double] = ["m": 1, "ft": 0.3048]

  /// The standard atmosphere's temperature, in °C, at a pressure altitude in metres.
  static func standardTemperature(metres altitude: Double) throws(Refusal) -> Double {
    let top = layers[layers.count - 1].top
    guard lowest <= altitude, altitude <= top else {
      throw Refusal(
        .invalid,
        "\(altitude.formatted) m is outside the standard atmosphere's \(lowest.formatted) to \(top.formatted) m"
      )
    }
    var temperature = seaLevel
    var base = 0.0
    for (top, gradient) in layers {
      if altitude <= top { return temperature + gradient * (altitude - base) }
      temperature += gradient * (top - base)
      base = top
    }
    return temperature
  }

  static func standard(
    at altitude: Double,
    unit: String,
    definition: Definition?
  ) throws(Refusal) -> Double {
    if let definition { return try definition.at(altitude, unit: unit) }
    return try standardTemperature(metres: altitude * metresPer(unit))
  }

  static func isaDeviation(
    temperature: Double,
    altitude: Double,
    temperatureUnit: String,
    altitudeUnit: String,
    deviationUnit: String,
    definition: Definition?
  ) throws(Refusal) -> Double {
    let standard = try standard(at: altitude, unit: altitudeUnit, definition: definition)
    return try fromCelsiusDifference(
      toCelsius(temperature, unit: temperatureUnit) - standard,
      unit: deviationUnit
    )
  }

  static func temperature(
    deviation: Double,
    altitude: Double,
    deviationUnit: String,
    altitudeUnit: String,
    temperatureUnit: String,
    definition: Definition?
  ) throws(Refusal) -> Double {
    let standard = try standard(at: altitude, unit: altitudeUnit, definition: definition)
    return try fromCelsius(
      standard + toCelsiusDifference(deviation, unit: deviationUnit),
      unit: temperatureUnit
    )
  }

  static func metresPer(_ unit: String) throws(Refusal) -> Double {
    guard let metres = metres[unit] else {
      throw Refusal(
        .invalid,
        "Altitude in \(unit.debugDescription) can't be converted; use ft or m"
      )
    }
    return metres
  }

  static func convert(altitude: Double, from unit: String, to: String) throws(Refusal) -> Double {
    unit == to ? altitude : altitude * (try metresPer(unit)) / (try metresPer(to))
  }

  static func toCelsius(_ temperature: Double, unit: String) throws(Refusal) -> Double {
    try temperatureUnit(unit) == "degC" ? temperature : (temperature - 32) * 5 / 9
  }

  static func fromCelsius(_ temperature: Double, unit: String) throws(Refusal) -> Double {
    try temperatureUnit(unit) == "degC" ? temperature : temperature * 9 / 5 + 32
  }

  static func toCelsiusDifference(_ difference: Double, unit: String) throws(Refusal) -> Double {
    try temperatureUnit(unit) == "degC" ? difference : difference * 5 / 9
  }

  static func fromCelsiusDifference(_ difference: Double, unit: String) throws(Refusal) -> Double {
    try temperatureUnit(unit) == "degC" ? difference : difference * 9 / 5
  }

  private static func temperatureUnit(_ unit: String) throws(Refusal) -> String {
    guard unit == "degC" || unit == "degF" else {
      throw Refusal(
        .invalid,
        "A temperature in \(unit.debugDescription) can't be converted; use degC or degF"
      )
    }
    return unit
  }

  /// A manual's own definition of standard temperature.
  struct Definition: Sendable {
    let seaLevel: Double
    let gradient: Double
    let per: Double
    let unit: String
    let altitudeUnit: String

    init(_ entry: Manifest.StandardTemperature) throws(Refusal) {
      guard entry.per > 0 else {
        throw Refusal(
          .invalidPackage,
          "A standard temperature's gradient is given per a positive altitude, not \(entry.per.formatted)"
        )
      }
      _ = try temperatureUnit(entry.unit)
      _ = try metresPer(entry.altitudeUnit)
      seaLevel = entry.seaLevel
      gradient = entry.gradient
      per = entry.per
      unit = entry.unit
      altitudeUnit = entry.altitudeUnit
    }

    func at(_ altitude: Double, unit altitudeUnit: String) throws(Refusal) -> Double {
      let own = try convert(altitude: altitude, from: altitudeUnit, to: self.altitudeUnit)
      return try toCelsius(seaLevel + gradient * own / per, unit: unit)
    }
  }
}
