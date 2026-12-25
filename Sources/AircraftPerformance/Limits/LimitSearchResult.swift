public import Foundation

/// The highest weight or temperature a takeoff or landing allows, and what stops it going higher.
public struct LimitSearchResult<UnitType: Dimension>: Sendable {
  /// The highest value tried that satisfies every constraint; nil where nothing in the range does,
  /// or where a question or an input not given stopped the search.
  ///
  /// A constraint the package has no data to judge at a value, such as a limit weight whose chart
  /// begins above it or ends below it, still rules the value out where the constraint is violated
  /// at the nearest value it can be judged at, on either side, or at any lower value tried. So a
  /// constraint may be unchecked at the limit itself, but isn't violated beside it. Where one is,
  /// ``notes`` name it under the code `limit_not_checked`. One the package has no data for anywhere
  /// in the range rules nothing out.
  public let limit: Measurement<UnitType>?

  /// The constraint the next value up violates or is ruled out by, or what sets the top of the
  /// range where every constraint holds there; where nothing in the range works, the one violated
  /// at the lowest value that has figures. Nil only where a question stopped the search.
  public let bindingConstraint: BindingConstraint?

  /// The operating limit or limit-weight identity that binds, where one does; the input that stopped
  /// the search, which the lengths need and nothing gives; or `rwycc` where the length compared with
  /// the runway isn't given for its condition code.
  public let limitName: String?

  /// The values searched, in ``unit``; nil where the package gives no range to search.
  public let range: ClosedRange<Double>?

  /// The package's unit, in which the search stepped.
  public let unit: UnitType

  /// Whether a value below the limit has lengths and fails, so that not every lower value works.
  public let isNonMonotonic: Bool

  /// Whether a figure checked at the limit was read at the edge of its data or beyond it.
  public let reliesOnOffscaleData: Bool

  /// The statuses of the figures checked, at the limit, else at the value that shows why there is
  /// none.
  public let statuses: Set<DataStatus>

  /// The choices to make before the search can finish.
  public let questions: [ChoiceQuestion]

  /// The notes of the report at the limit, else at the bottom of the range, or at the value that
  /// asked a question or lacked an input.
  public let notes: [PerformanceNote]
}

/// What stops a takeoff or landing limit from going any higher.
public enum BindingConstraint: String, Sendable, Hashable, CaseIterable, Codable {
  /// A distance exceeds what the runway declares available, or a limit weight for the field's
  /// length is exceeded.
  case fieldLength = "field_length"

  /// The package gives no figure for the lengths, or none without an input that isn't given.
  case AFMData = "afm_data"

  /// The takeoff climb doesn't clear an obstacle off the departure end.
  case obstacleClearance = "obstacle_clearance"

  /// The airplane doesn't meet the go-around climb gradient.
  case goAroundClimbGradient = "go_around_climb_gradient"

  /// A maximum weight.
  case structuralLimit = "structural_limit"

  /// An operating limit on the temperature.
  case temperatureLimit = "temperature_limit"

  /// An operating limit on the wind.
  case windLimit = "wind_limit"

  /// An operating limit on the airport's elevation or the pressure altitude.
  case elevationLimit = "elevation_limit"

  /// The accelerate-stop distance exceeds the takeoff run available.
  case accelerateStop = "accelerate_stop"

  /// A weight limited by the climb.
  case climbLimitWeight = "climb_limit_weight"

  /// A weight limited by the brakes' energy.
  case brakeEnergyLimitWeight = "brake_energy_limit_weight"

  /// Any other operating limit, such as one on the slope or on a selection.
  case operatingLimit = "operating_limit"
}
