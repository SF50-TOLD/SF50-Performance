public import Foundation

/// Protocol defining aircraft performance calculation capabilities.
///
/// ``PerformanceModel`` abstracts the performance calculations for different
/// aircraft generations and calculation methods. Implementations include
/// tabular models (direct AFM table lookup) and regression models (curve-fitted
/// equations for smoother interpolation).
///
/// Performance models are configured with atmospheric conditions, aircraft
/// configuration, and runway data, then queried for specific performance values.
public protocol PerformanceModel {
  /// The pressure altitude the takeoff and landing tables are read at.
  var pressureAltitude: Measurement<UnitLength> { get }

  /// Takeoff climb gradient at Vx in feet per nautical mile.
  var takeoffClimbGradientFtNM: Value<Double> { get }

  /// Takeoff climb rate at Vx in feet per minute.
  var takeoffClimbRateFtMin: Value<Double> { get }

  /// Reference approach speed in knots.
  var VrefKts: Value<Double> { get }

  /// Whether the aircraft meets go-around climb gradient requirements.
  var meetsGoAroundClimbGradient: Value<Bool> { get }

  /// Balked landing climb gradient in feet per nautical mile.
  var balkedLandingClimbGradientFtNM: Value<Double> { get }

  /// Balked landing climb rate in feet per minute.
  var balkedLandingClimbRateFtMin: Value<Double> { get }

  /// En route climb gradient in feet per nautical mile.
  var enrouteClimbGradientFtNM: Value<Double> { get }

  /// En route climb rate in feet per minute.
  var enrouteClimbRateFtMin: Value<Double> { get }

  /// En route climb speed in knots indicated airspeed.
  var enrouteClimbSpeedKIAS: Value<Double> { get }

  /// How the aircraft's weight falls outside the en route climb charts, or `nil` where they cover
  /// it.
  ///
  /// Below the lightest charted weight there are still climb figures: the regression model's are
  /// extrapolated, and the tabular model's are those for the lightest charted weight, marked as
  /// offscale. Above the heaviest there are none.
  var enrouteClimbUncoveredWeight: ClimbProfile.UncoveredWeight? { get }

  /// Whether takeoff inputs are below the minimum AFM table bounds.
  var takeoffInputsOffscaleLow: Bool { get }

  /// Whether takeoff inputs are above the maximum AFM table bounds.
  var takeoffInputsOffscaleHigh: Bool { get }

  /// Whether landing inputs are below the minimum AFM table bounds.
  var landingInputsOffscaleLow: Bool { get }

  /// Whether landing inputs are above the maximum AFM table bounds.
  var landingInputsOffscaleHigh: Bool { get }

  /// Computes the adjusted distance and breakdown for a given target.
  func computeDistance(for target: DistanceTarget)
    -> (value: Value<Double>, breakdown: DistanceBreakdown)
}

extension PerformanceModel {
  public var enrouteClimbUncoveredWeight: ClimbProfile.UncoveredWeight? { nil }
}
