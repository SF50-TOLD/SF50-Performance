import Foundation
import MeasurementKit

/// How a unit's values convert to its dimension's base unit.
private struct UnitScale {
  /// The units whose Foundation coefficient is a rounding of the exact one, with the exact scale.
  private static let exact: [(unit: Dimension, scale: Self)] =
    masses + speeds + angles + pressures + volumes + [
      (UnitTemperature.fahrenheit, Self(coefficient: 5.0 / 9, constant: 459.67 * 5 / 9))
    ]

  private static let kilogramsPerPound = 0.453_592_37
  private static let metersPerFoot = 0.3048
  private static let metersPerInch = metersPerFoot / 12
  private static let standardGravity = 9.80665
  private static let pascalsPerMillimeterOfMercury = 133.322_387_415
  private static let litersPerCubicFoot = metersPerFoot * metersPerFoot * metersPerFoot * 1000
  private static let litersPerGallon = 3.785_411_784
  private static let litersPerImperialGallon = 4.546_09

  private static let masses: [(unit: Dimension, scale: Self)] = [
    (UnitMass.pounds, Self(coefficient: kilogramsPerPound)),
    (UnitMass.ounces, Self(coefficient: kilogramsPerPound / 16)),
    (UnitMass.stones, Self(coefficient: kilogramsPerPound * 14)),
    (UnitMass.shortTons, Self(coefficient: kilogramsPerPound * 2000)),
    (UnitMass.ouncesTroy, Self(coefficient: kilogramsPerPound * 480 / 7000)),
    (UnitMass.slugs, Self(coefficient: kilogramsPerPound * standardGravity / metersPerFoot))
  ]

  private static let speeds: [(unit: Dimension, scale: Self)] = [
    (UnitSpeed.knots, Self(coefficient: 1852.0 / 3600)),
    (UnitSpeed.kilometersPerHour, Self(coefficient: 1000.0 / 3600))
  ]

  private static let angles: [(unit: Dimension, scale: Self)] = [
    (UnitAngle.arcMinutes, Self(coefficient: 1.0 / 60)),
    (UnitAngle.arcSeconds, Self(coefficient: 1.0 / 3600))
  ]

  private static let pressures: [(unit: Dimension, scale: Self)] = [
    (UnitPressure.inchesOfMercury, Self(coefficient: pascalsPerMillimeterOfMercury * 25.4)),
    (UnitPressure.millimetersOfMercury, Self(coefficient: pascalsPerMillimeterOfMercury)),
    (
      UnitPressure.poundsForcePerSquareInch,
      Self(coefficient: kilogramsPerPound * standardGravity / (metersPerInch * metersPerInch))
    )
  ]

  private static let volumes: [(unit: Dimension, scale: Self)] = [
    (UnitVolume.cubicInches, Self(coefficient: litersPerCubicFoot / 1728)),
    (UnitVolume.cubicFeet, Self(coefficient: litersPerCubicFoot)),
    (UnitVolume.cubicYards, Self(coefficient: litersPerCubicFoot * 27)),
    (UnitVolume.cubicMiles, Self(coefficient: litersPerCubicFoot * 5280 * 5280 * 5280)),
    (UnitVolume.acreFeet, Self(coefficient: litersPerCubicFoot * 43_560)),
    (UnitVolume.bushels, Self(coefficient: litersPerCubicFoot * 2150.42 / 1728)),
    (UnitVolume.gallons, Self(coefficient: litersPerGallon)),
    (UnitVolume.quarts, Self(coefficient: litersPerGallon / 4)),
    (UnitVolume.pints, Self(coefficient: litersPerGallon / 8)),
    (UnitVolume.fluidOunces, Self(coefficient: litersPerGallon / 128)),
    (UnitVolume.tablespoons, Self(coefficient: litersPerGallon / 256)),
    (UnitVolume.teaspoons, Self(coefficient: litersPerGallon / 768)),
    (UnitVolume.imperialQuarts, Self(coefficient: litersPerImperialGallon / 4)),
    (UnitVolume.imperialPints, Self(coefficient: litersPerImperialGallon / 8)),
    (UnitVolume.imperialFluidOunces, Self(coefficient: litersPerImperialGallon / 160)),
    (UnitVolume.imperialTablespoons, Self(coefficient: litersPerImperialGallon / 256)),
    (UnitVolume.imperialTeaspoons, Self(coefficient: litersPerImperialGallon / 768))
  ]

  let coefficient: Double
  var constant = 0.0

  init(coefficient: Double, constant: Double = 0) {
    self.coefficient = coefficient
    self.constant = constant
  }

  /// The scale Foundation converts by, or nil for a unit that isn't linear.
  init?(foundation unit: Dimension) {
    guard let converter = unit.converter as? UnitConverterLinear else { return nil }
    self.init(coefficient: converter.coefficient, constant: converter.constant)
  }

  /// The exact scale, or nil for a unit that isn't linear.
  init?(exact unit: Dimension) {
    if let entry = Self.exact.first(where: { $0.unit == unit }) {
      self = entry.scale
    } else if let rate = unit as? any DerivedDimension, let scale = Self(exactRate: rate) {
      self = scale
    } else {
      self.init(foundation: unit)
    }
  }

  /// The exact scale of a unit of one quantity per another, or nil where it doesn't convert as the
  /// two units it names do.
  private init?(exactRate rate: any DerivedDimension) {
    let (numerator, denominator) = (rate.numeratorUnit, rate.denominatorUnit)
    guard
      Self(foundation: rate)?.coefficient == derivedCoefficient(numerator, per: denominator),
      let numerator = Self(exact: numerator), let denominator = Self(exact: denominator)
    else { return nil }
    self.init(coefficient: numerator.coefficient / denominator.coefficient)
  }
}

/// A value converted from one unit to another.
private struct Conversion {
  /// How far apart, as a share of the largest number computed with, two numbers may lie and still
  /// be the same number converted, which covers the noise of the arithmetic.
  private static let tolerance = 1e-11

  /// The significant digits kept of a number converted, which leaves that noise out.
  private static let digits = 12.0

  let value: Double

  /// The largest number it was computed from.
  let magnitude: Double

  /// The value to the digits that are significant in a number of its magnitude.
  var rounded: Double {
    guard value.isFinite, magnitude.isFinite, magnitude > 0 else { return value }
    let places = Self.digits - 1 - log10(magnitude).rounded(.down)
    let power = pow(10, abs(places))
    let rounded = places < 0 ? (value / power).rounded() * power : (value * power).rounded() / power
    return rounded == 0 ? 0 : rounded
  }

  /// A conversion of `value`, or of a difference of that size, which leaves out the units' offsets.
  init(_ value: Double, from: UnitScale, to: UnitScale, isDifference: Bool) {
    let offset = isDifference ? 0 : (from.constant - to.constant) / to.coefficient
    let scaled = value * from.coefficient / to.coefficient
    self.value = scaled + offset
    magnitude = max(abs(scaled), abs(offset))
  }

  /// The printed number the value is, if any.
  func printed(among numbers: [Double]) -> Double? {
    let nearest = numbers.min { abs($0 - value) < abs($1 - value) }
    return nearest.flatMap { abs($0 - value) <= Self.tolerance * magnitude ? $0 : nil }
  }
}

extension Measurement<Dimension> {
  /// The value in a unit. One already in the unit is as given.
  ///
  /// Where it converts to one of the `printed` numbers, exactly or by Foundation's rounded
  /// coefficients, it is that number, so that a printed value given in another unit reads as itself.
  /// Any other is converted exactly, to the digits that are significant in it.
  ///
  /// - Parameters:
  ///   - other: The unit, of the same dimension.
  ///   - isDifference: Whether it is a difference, such as of two temperatures, which a unit's offset
  ///     doesn't belong to.
  ///   - printed: The numbers a package prints for what is measured.
  func value(in other: Dimension, isDifference: Bool, printed: [Double]) -> Double {
    guard unit != other else { return value }
    guard let from = UnitScale(exact: unit), let to = UnitScale(exact: other),
      let foundationFrom = UnitScale(foundation: unit),
      let foundationTo = UnitScale(foundation: other)
    else { return converted(to: other).value }
    let exact = Conversion(value, from: from, to: to, isDifference: isDifference)
    let byFoundation = Conversion(
      value,
      from: foundationFrom,
      to: foundationTo,
      isDifference: isDifference
    )
    return exact.printed(among: printed) ?? byFoundation.printed(among: printed) ?? exact.rounded
  }
}
