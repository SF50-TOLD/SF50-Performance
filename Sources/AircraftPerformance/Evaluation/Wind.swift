import Foundation

/// A wind given by its speed and direction, resolved along and across the runway.
///
/// A manual's wind component chart draws this trigonometry, so a calculation given the wind's speed
/// and its angle to the runway takes its components from here rather than from a table.
enum Wind {
  /// The share of the wind speed within which a component is zero, so that a direct crosswind gives
  /// no headwind or tailwind for want of floating-point exactness.
  private static let snap = 1e-9

  /// The inputs that give the wind as its components along and across the runway.
  private static let componentInputs = ["headwind", "tailwind", "crosswind"]

  /// The inputs that give the wind by its speed and direction.
  private static let directionInputs = [
    "wind-speed", "wind-angle", "wind-direction", "runway-heading"
  ]

  /// Refuses inputs that give the wind both as its components and by its speed and direction.
  static func refuseGivenTwice(_ inputs: [String: Double]) throws(Refusal) {
    let components = componentInputs.filter { inputs[$0] != nil }
    let direction = directionInputs.filter { inputs[$0] != nil }
    guard components.isEmpty || direction.isEmpty else {
      throw Refusal(
        .invalid,
        "\(components.joined(separator: ", ")) and \(direction.joined(separator: ", ")): a calculation gives the wind as its components or by its speed and direction, not both"
      )
    }
  }

  /// The angle, in degrees, between the direction the wind blows from and the runway heading, both
  /// in the same reference.
  static func relativeAngle(direction: Double, heading: Double) -> Double { direction - heading }

  /// The components of a wind of `speed` blowing from `angle` degrees off the runway heading, each
  /// zero or more, in the unit of the speed.
  static func components(speed: Double, angle: Double) throws(Refusal) -> Components {
    guard speed >= 0 else {
      throw Refusal(.invalid, "a wind speed of \(speed.formatted) is negative")
    }
    guard angle.isFinite else {
      throw Refusal(.invalid, "a wind angle of \(angle.formatted) is no direction")
    }
    let radians = angle * (.pi / 180)
    let along = snapped(speed * cos(radians), speed: speed)
    let across = snapped(speed * sin(radians), speed: speed)
    return Components(
      headwind: along > 0 ? along : 0,
      tailwind: along < 0 ? -along : 0,
      crosswind: abs(across)
    )
  }

  private static func snapped(_ component: Double, speed: Double) -> Double {
    abs(component) <= snap * speed ? 0 : component
  }

  struct Components {
    let headwind: Double
    let tailwind: Double
    let crosswind: Double
  }
}
