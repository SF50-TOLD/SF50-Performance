extension PerformanceCalculator {
  /// The climb gradient, rate and speed of some schedules by altitude.
  ///
  /// The safety factors and the approach additive don't apply to a climb.
  public func climbProfile(_ request: ClimbRequest) -> ClimbProfile {
    ClimbBuilder(self, request.loadout, course: request.course).profile(request)
  }

  /// The time, fuel and distance to climb from one level to another.
  public func timeFuelDistanceToClimb(_ request: ClimbSegmentRequest) -> ClimbTimeFuelDistance {
    ClimbBuilder(self, request.loadout, course: request.course).segment(request)
  }
}
