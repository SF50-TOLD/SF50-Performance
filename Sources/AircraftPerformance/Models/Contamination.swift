public import Foundation

/// What lies on a runway, or the condition code it is reported with.
///
/// A report finds the values of the aircraft's package that describe it, as <doc:RunwayConditions>
/// explains. Manuals have data for few of these, and none is used in place of another.
public enum Contamination: Sendable, Hashable {
  /// Standing water or slush on the runway surface
  case waterOrSlush(depth: Measurement<UnitLength>)

  /// Slush or wet snow on the runway surface
  case slushOrWetSnow(depth: Measurement<UnitLength>)

  /// Dry snow covering the runway
  case drySnow

  /// Compacted snow or ice on the runway
  case compactSnow

  /// Wet runway surface
  case wetRunway

  /// A runway condition code, from 6 for a dry runway down to 0 for no braking.
  case rwyCC(UInt8)

  /// Raw type string for persistence.
  public var type: String {
    switch self {
      case .waterOrSlush: ContaminationType.waterOrSlush.rawValue
      case .slushOrWetSnow: ContaminationType.slushOrWetSnow.rawValue
      case .drySnow: ContaminationType.drySnow.rawValue
      case .compactSnow: ContaminationType.compactSnow.rawValue
      case .wetRunway: ContaminationType.wetRunway.rawValue
      case .rwyCC: ContaminationType.rwyCC.rawValue
    }
  }

  /// Contamination depth in meters for types that require it.
  public var depth: Double? {
    switch self {
      case .waterOrSlush(let depth): depth.converted(to: .meters).value
      case .slushOrWetSnow(let depth): depth.converted(to: .meters).value
      case .drySnow, .compactSnow, .wetRunway, .rwyCC: nil
    }
  }

  /// The runway condition code of an `.rwyCC` contamination, nil for any other.
  public var rwyCC: UInt8? {
    if case .rwyCC(let code) = self { code } else { nil }
  }

  /// Creates contamination from persistence storage values.
  ///
  /// A depth of zero or less describes a runway with nothing on it, so the reading is rejected the
  /// way a missing one is: every reader, such as a runway readout or a report, then sees a clean
  /// runway and says the same thing about it.
  ///
  /// - Parameters:
  ///   - type: The raw type, as ``type`` gives it.
  ///   - depth: The contaminant depth in meters, for water and slush.
  ///   - rwyCC: The Runway Condition Code (1–6), for an RwyCC report.
  public init?(type: String?, depth: Double?, rwyCC: UInt8? = nil) {
    guard let type, let typeEnum = ContaminationType(rawValue: type) else { return nil }

    switch typeEnum {
      case .waterOrSlush:
        guard let depth, depth > 0 else { return nil }
        self = .waterOrSlush(depth: .init(value: depth, unit: .meters))
      case .slushOrWetSnow:
        guard let depth, depth > 0 else { return nil }
        self = .slushOrWetSnow(depth: .init(value: depth, unit: .meters))
      case .drySnow:
        self = .drySnow
      case .compactSnow:
        self = .compactSnow
      case .wetRunway:
        self = .wetRunway
      case .rwyCC:
        guard let rwyCC, (1...6).contains(rwyCC) else { return nil }
        self = .rwyCC(rwyCC)
    }
  }

  /// Raw string values for persistence.
  enum ContaminationType: String {
    /// Standing water or slush
    case waterOrSlush
    /// Slush or wet snow
    case slushOrWetSnow
    /// Dry snow coverage
    case drySnow
    /// Compacted snow or ice
    case compactSnow
    /// Wet runway surface
    case wetRunway
    /// Runway Condition Code
    case rwyCC
  }
}
