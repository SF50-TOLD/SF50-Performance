import Foundation

/// Standard temperature, to convert between a temperature and its ISA deviation, and the true
/// airspeed of a calibrated one.
///
/// The standard temperature at a pressure altitude is the ICAO standard atmosphere's, unless a manual
/// defines its own (``Definition``), as a sea level value changing linearly with pressure altitude.
enum Atmosphere {
  private static let seaLevel = 15.0
  private static let lowest = -5_000.0
  private static let kelvin = 273.15

  /// The speed of sound at sea level in the standard atmosphere, in knots.
  private static let speedOfSound = 661.4786

  /// The acceleration of gravity over the gas constant of air, in kelvin per metre: how fast
  /// pressure falls with height at a temperature.
  private static let lapseExponent = 9.80665 / 287.05287

  /// Each layer's top, in geopotential metres, and its temperature gradient in °C per metre, upward
  /// from sea level; the lowest layer's gradient holds down to ``lowest``.
  private static let layers: [(top: Double, gradient: Double)] = [
    (11_000, -6.5e-3), (20_000, 0), (32_000, 1.0e-3), (47_000, 2.8e-3), (51_000, 0),
    (71_000, -2.8e-3), (80_000, -2.0e-3)
  ]

  private static let metres: [String: Double] = ["m": 1, "ft": 0.3048]

  /// The standard atmosphere's temperature, in °C, at a pressure altitude in metres.
  static func standardTemperature(metres altitude: Double) throws(Refusal) -> Double {
    let layer = try layers(to: altitude)
    return layer.reduce(seaLevel) { $0 + $1.gradient * $1.height }
  }

  /// The standard atmosphere's pressure at a pressure altitude in metres, over its pressure at sea
  /// level.
  static func pressureRatio(metres altitude: Double) throws(Refusal) -> Double {
    try layers(to: altitude).reduce(1) { ratio, layer in
      let base = layer.base + kelvin
      return ratio
        * (layer.gradient == 0
          ? exp(-lapseExponent * layer.height / base)
          : pow(1 + layer.gradient * layer.height / base, -lapseExponent / layer.gradient))
    }
  }

  /// The true airspeed, in knots, of a calibrated airspeed in knots at a pressure altitude and
  /// temperature, by compressible subsonic flow.
  static func trueAirspeed(
    calibrated: Double,
    altitude: Double,
    altitudeUnit: String,
    temperature: Double,
    temperatureUnit: String
  ) throws(Refusal) -> Double {
    guard calibrated >= 0, calibrated < speedOfSound else {
      throw Refusal(
        .invalid,
        "a calibrated airspeed of \(calibrated.formatted) kt isn't from 0 to below \(speedOfSound.formatted) kt"
      )
    }
    let impact = pow(1 + 0.2 * pow(calibrated / speedOfSound, 2), 3.5) - 1
    let ratio = try pressureRatio(metres: altitude * (try metresPer(altitudeUnit)))
    let mach = (5 * (pow(impact / ratio + 1, 2.0 / 7) - 1)).squareRoot()
    guard mach < 1 else {
      throw Refusal(
        .invalid,
        "a calibrated airspeed of \(calibrated.formatted) kt at \(altitude.formatted) \(altitudeUnit) is beyond Mach 1"
      )
    }
    let celsius = try toCelsius(temperature, unit: temperatureUnit)
    return mach * speedOfSound * ((celsius + kelvin) / (seaLevel + kelvin)).squareRoot()
  }

  /// Each layer from sea level to a pressure altitude in metres: the temperature at its base, its
  /// gradient, and the height within it up to its top or the altitude, negative below sea level.
  private static func layers(to altitude: Double) throws(Refusal)
    -> [(base: Double, gradient: Double, height: Double)]
  {
    let ceiling = layers[layers.count - 1].top
    guard lowest <= altitude, altitude <= ceiling else {
      throw Refusal(
        .invalid,
        "\(altitude.formatted) m is outside the standard atmosphere's \(lowest.formatted) to \(ceiling.formatted) m"
      )
    }
    var temperature = seaLevel
    var bottom = 0.0
    var passed = [(base: Double, gradient: Double, height: Double)]()
    for (top, gradient) in layers {
      passed.append((temperature, gradient, min(altitude, top) - bottom))
      if altitude <= top { break }
      temperature += gradient * (top - bottom)
      bottom = top
    }
    return passed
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
