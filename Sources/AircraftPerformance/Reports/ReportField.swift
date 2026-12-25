/// A figure of a report or of a climb.
public enum ReportField: String, Sendable, Hashable, Codable, CaseIterable {
  /// The ground roll to liftoff.
  case takeoffRun = "takeoff_run"
  /// The distance to clear the screen. It is the length compared with the distance available,
  /// beside the run, wherever the aircraft gives one.
  case takeoffDistance = "takeoff_distance"
  /// The field length for the takeoff. It is compared with the runway in place of
  /// ``takeoffDistance`` where the aircraft gives no such distance.
  case takeoffFieldLength = "takeoff_field_length"
  /// The distance to accelerate to the decision speed and stop.
  case accelerateStopDistance = "accelerate_stop_distance"
  /// The distance to lose an engine at the decision speed and continue to the screen.
  case accelerateGoDistance = "accelerate_go_distance"
  /// The climb gradient after takeoff, the package's or derived from ``takeoffClimbRate``.
  case takeoffClimbGradient = "takeoff_climb_gradient"
  /// The rate of climb after takeoff.
  case takeoffClimbRate = "takeoff_climb_rate"
  /// The reference speed of the approach.
  case Vref = "vref"
  /// The approach speed, where the aircraft gives one of its own.
  case approachSpeed = "approach_speed"
  /// The ground roll from touchdown.
  case landingRun = "landing_run"
  /// The distance from the screen to a stop. It is the length compared with the distance available,
  /// beside the run, wherever the aircraft gives one.
  case landingDistance = "landing_distance"
  /// The field length for the landing. It is compared with the runway in place of
  /// ``landingDistance`` where the aircraft gives no such distance.
  case landingFieldLength = "landing_field_length"
  /// Whether a go-around meets its required climb gradient.
  case meetsGoAroundClimbGradient = "meets_go_around_climb_gradient"
  /// The climb gradient of a go-around, the package's or derived from ``goAroundClimbRate``.
  case goAroundClimbGradient = "go_around_climb_gradient"
  /// The rate of climb of a go-around.
  case goAroundClimbRate = "go_around_climb_rate"
  /// A list: every other speed the aircraft gives for the phase, each told apart by its identity.
  case speeds
  /// A list: every weight the takeoff or landing is limited to, each told apart by its identity.
  case limitWeights = "limit_weights"
  /// A list: the lengths the package gives for the runway's condition under names of their own,
  /// each told apart by its identity.
  case otherLengths = "other_lengths"
  /// The climb gradient en route, the package's or derived from ``climbRate``.
  case climbGradient = "climb_gradient"
  /// The rate of climb en route.
  case climbRate = "climb_rate"
  /// The speed of the climb en route.
  case climbSpeed = "climb_speed"
  /// The time from one altitude to another.
  case timeToClimb = "time_to_climb"
  /// The fuel from one altitude to another.
  case fuelToClimb = "fuel_to_climb"
  /// The distance from one altitude to another.
  case distanceToClimb = "distance_to_climb"

  /// The one identity the field reads, or nil for a field that reads several or finds its own.
  var identity: Identity? {
    switch self {
      case .takeoffRun: .takeoffGroundRoll
      case .takeoffDistance: .takeoffDistanceOverObstacle
      case .takeoffFieldLength: .takeoffFieldLength
      case .accelerateStopDistance: .takeoffAccelerateStopDistance
      case .accelerateGoDistance: .takeoffAccelerateGoDistance
      case .takeoffClimbGradient: .takeoffClimbGradient
      case .takeoffClimbRate: .takeoffClimbRate
      case .Vref: .landingSpeedVref
      case .approachSpeed: .landingSpeedApproach
      case .landingRun: .landingGroundRoll
      case .landingDistance: .landingDistanceOverObstacle
      case .landingFieldLength: .landingFieldLength
      case .goAroundClimbGradient: .goAroundClimbGradient
      case .goAroundClimbRate: .goAroundClimbRate
      case .climbGradient: .climbClimbGradient
      case .climbRate: .climbClimbRate
      case .climbSpeed: .climbSpeedClimb
      case .timeToClimb: .climbClimbTime
      case .fuelToClimb: .climbClimbFuel
      case .distanceToClimb: .climbClimbDistance
      case .meetsGoAroundClimbGradient, .speeds, .limitWeights, .otherLengths: nil
    }
  }

  /// Whether an operator's safety factor and approach additive apply to the field. A landing field
  /// length beside a landing distance is a planning length the manual has factored already, so they
  /// apply to it only where it is the length compared with the runway.
  func isFactoredLength(landingFieldLengthGoverns: Bool) -> Bool {
    switch self {
      case .takeoffRun, .takeoffDistance, .takeoffFieldLength, .accelerateStopDistance,
        .accelerateGoDistance, .landingRun, .landingDistance:
        true
      case .landingFieldLength: landingFieldLengthGoverns
      default: false
    }
  }
}
