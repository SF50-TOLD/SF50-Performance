public import Foundation

extension PerformanceCalculator {
  /// The highest takeoff weight the runway, the obstacle and the operating limits allow.
  ///
  /// The loadout's weight is ignored.
  ///
  /// - Parameters:
  ///   - request: The takeoff.
  ///   - minimumWeight: The lowest weight to search, such as the empty weight; nil for the least
  ///     weight the package prints.
  public func maxTakeoffWeight(
    _ request: RunwayRequest,
    minimumWeight: Measurement<UnitMass>? = nil
  ) -> LimitSearchResult<UnitMass> {
    LimitSearch(self, request, phase: .takeoff).maximumWeight(from: minimumWeight)
  }

  /// The highest landing weight the runway, the go-around and the operating limits allow.
  ///
  /// The loadout's weight is ignored. A landing weight the package records without bounding a
  /// landing by it isn't among the limits: see ``AircraftLimitations/maxLandingWeight(choices:)``.
  ///
  /// - Parameters:
  ///   - request: The landing.
  ///   - minimumWeight: The lowest weight to search, such as the empty weight; nil for the least
  ///     weight the package prints.
  public func maxLandingWeight(
    _ request: RunwayRequest,
    minimumWeight: Measurement<UnitMass>? = nil
  ) -> LimitSearchResult<UnitMass> {
    LimitSearch(self, request, phase: .landing).maximumWeight(from: minimumWeight)
  }

  /// The highest temperature a takeoff at the loadout's weight allows.
  ///
  /// The temperature of the conditions is ignored.
  public func maxTakeoffTemperature(_ request: RunwayRequest)
    -> LimitSearchResult<UnitTemperature>
  {
    LimitSearch(self, request, phase: .takeoff).maximumTemperature()
  }

  /// The highest temperature a landing at the loadout's weight allows.
  ///
  /// The temperature of the conditions is ignored.
  public func maxLandingTemperature(_ request: RunwayRequest)
    -> LimitSearchResult<UnitTemperature>
  {
    LimitSearch(self, request, phase: .landing).maximumTemperature()
  }
}
