public import Foundation
import MeasurementKit

/// How an airspeed is measured.
public enum AirspeedKind: Sendable, Hashable {
  /// As the airspeed indicator reads.
  case indicated

  /// Corrected for the instrument's and its position's error.
  case calibrated

  /// Through the air.
  case `true`

  /// The manual doesn't say.
  case unstated
}

/// A unit as a package spells it, such as `ft`, `kias` or `ft/NM`.
public struct PackageUnit: PackageName {
  private static let litersPerHour = UnitVolumetricFlowRate(volume: .liters, per: .hours)

  /// The unit as the package spells it.
  public let rawValue: String

  /// The unit it converts through; nil when it is dimensionless or has none, as a distance flown per
  /// fuel burned has.
  ///
  /// A `percent` has none by itself, as it may be a share of power and not a slope.
  /// ``PerformancePackage/dimension(of:)`` tells an input's, and ``Figure/measurement`` a figure's.
  public var dimension: Dimension? {
    switch rawValue {
      case "ft": UnitLength.feet
      case "m": UnitLength.meters
      case "NM": UnitLength.nauticalMiles
      case "mi": UnitLength.miles
      case "in": UnitLength.inches
      case "mm": UnitLength.millimeters
      case "lb": UnitMass.pounds
      case "kg": UnitMass.kilograms
      case "degC": UnitTemperature.celsius
      case "degF": UnitTemperature.fahrenheit
      case "kt", "kias", "kcas", "ktas": UnitSpeed.knots
      case "mph", "mph-cas", "mph-tas", "mph-unstated": UnitSpeed.milesPerHour
      case "ft/min": UnitSpeed.feetPerMinute
      case "ft/NM": UnitSlope.feetPerNauticalMile
      case "percent-gradient": UnitSlope.percent
      case "min": UnitDuration.minutes
      case "h": UnitDuration.hours
      case "gal": UnitVolume.gallons
      case "l": UnitVolume.liters
      case "gal/h": UnitVolumetricFlowRate.gallonsPerHour
      case "l/h": Self.litersPerHour
      case "lb/h": UnitMassFlowRate.poundsPerHour
      case "kg/h": UnitMassFlowRate.kilogramsPerHour
      case "inHg": UnitPressure.inchesOfMercury
      case "psi": UnitPressure.poundsForcePerSquareInch
      case "deg": UnitAngle.degrees
      default: nil
    }
  }

  /// The unit of a slope stated in it; nil for a unit that states none.
  var slope: UnitSlope? { self == "percent" ? .percent : dimension as? UnitSlope }

  /// The unit as written after a number.
  var symbol: String { (dimension ?? slope)?.writtenSymbol ?? rawValue }

  /// How an airspeed in it is measured; nil for any other unit.
  public var airspeed: AirspeedKind? {
    switch rawValue {
      case "kias", "mph": .indicated
      case "kcas", "mph-cas": .calibrated
      case "ktas", "mph-tas": .true
      case "kt", "mph-unstated": .unstated
      default: nil
    }
  }

  /// The unit a package spells `rawValue`.
  public init(rawValue: String) {
    self.rawValue = rawValue
  }
}
