extension PerformanceCalculator {
  /// Every identity that ``timeFuelDistanceToClimb(_:)`` may show a figure of.
  public var timeFuelDistanceIdentities: Set<Identity> {
    aircraft.identities.intersection(ClimbBuilder.segmentIdentities)
  }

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

  /// Every identity that ``climbProfile(_:)`` may show a figure of, for schedules of a phase.
  ///
  /// Give them to ``Aircraft/options(for:given:)-(Set<Identity>,_)``, as
  /// ``takeoffIdentities`` are.
  public func climbProfileIdentities(of phase: Phase = .climb) -> Set<Identity> {
    aircraft.identities.intersection(ClimbBuilder.profileIdentities(of: phase))
  }
}
