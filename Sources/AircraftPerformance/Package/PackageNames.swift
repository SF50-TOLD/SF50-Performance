/// A name a data package uses, such as an axis, a value or an identity.
///
/// Every set of names is open: the constants are conveniences, and a package may declare others.
public protocol PackageName: RawRepresentable<String>, Hashable, Comparable, Sendable, Codable,
  ExpressibleByStringLiteral, CustomStringConvertible, CodingKeyRepresentable
{
  /// The name a package spells `rawValue`.
  init(rawValue: String)
}

extension PackageName {
  /// The name as the package spells it.
  public var description: String { rawValue }

  /// The name a package spells as the literal.
  public init(stringLiteral value: String) {
    self.init(rawValue: value)
  }

  /// Whether one name sorts before another by its spelling.
  public static func < (lhs: Self, rhs: Self) -> Bool {
    lhs.rawValue < rhs.rawValue
  }
}

/// The id of an aircraft type, which is its package's name.
public struct AircraftTypeID: PackageName {
  /// The name as the package spells it.
  public let rawValue: String

  /// The name a package spells `rawValue`.
  public init(rawValue: String) {
    self.rawValue = rawValue
  }
}

/// The name of a configuration: a base manual with a set of supplements.
public struct ConfigurationID: PackageName {
  /// The name as the package spells it.
  public let rawValue: String

  /// The name a package spells `rawValue`.
  public init(rawValue: String) {
    self.rawValue = rawValue
  }
}

/// The id of a modification an airframe may embody, such as a service bulletin or a kit.
public struct ModificationID: PackageName {
  /// The name as the package spells it.
  public let rawValue: String

  /// The name a package spells `rawValue`.
  public init(rawValue: String) {
    self.rawValue = rawValue
  }
}

/// An axis of alternatives, such as the flap setting or the runway surface.
public struct Axis: PackageName {
  /// The flap setting.
  public static let flaps: Self = "flaps"
  /// Whether the airframe carries ice.
  public static let airframeIce: Self = "airframe-ice"
  /// Whether anti-ice is on.
  public static let antiIce: Self = "anti-ice"
  /// Which of the manual's climbs is flown, such as a normal one or one over an obstacle.
  public static let climbSchedule: Self = "climb-schedule"
  /// How a climb is flown, such as rich or lean of peak.
  public static let climbTechnique: Self = "climb-technique"
  /// How cruise power is set.
  public static let cruisePower: Self = "cruise-power"
  /// The fuel reserve a range or endurance leaves.
  public static let reserve: Self = "reserve"
  /// The fuel tanks fitted.
  public static let fuelTanks: Self = "fuel-tanks"
  /// How a descent is flown.
  public static let descentProfile: Self = "descent-profile"
  /// What the runway is made of, such as pavement or grass.
  public static let runwaySurface: Self = "runway-surface"
  /// What lies on the runway, such as water or snow.
  public static let runwayContamination: Self = "runway-contamination"
  /// Whether pavement is grooved or smooth.
  public static let runwayTexture: Self = "runway-texture"
  /// Whether the air conditioner is on.
  public static let airConditioner: Self = "air-conditioner"
  /// The power or thrust setting.
  public static let thrust: Self = "thrust"
  /// How a takeoff is flown, such as a short field one.
  public static let takeoffTechnique: Self = "takeoff-technique"
  /// The landing flap setting, for a package that tells it from the takeoff one.
  public static let landingFlaps: Self = "landing-flaps"
  /// How a landing is flown, such as in a crosswind.
  public static let landingTechnique: Self = "landing-technique"
  /// The propeller fitted.
  public static let propeller: Self = "propeller"

  /// The name as the package spells it.
  public let rawValue: String

  /// The name a package spells `rawValue`.
  public init(rawValue: String) {
    self.rawValue = rawValue
  }
}

/// One of an axis's values.
public struct AxisValue: PackageName {
  /// The name as the package spells it.
  public let rawValue: String

  /// The name a package spells `rawValue`.
  public init(rawValue: String) {
    self.rawValue = rawValue
  }
}

/// A variable a package reads, such as an input of a calculation.
public struct Variable: PackageName {
  /// The weight in the phase computed for.
  public static let weight: Self = "weight"
  /// The weight at takeoff, for a package that tells it from the weight later on.
  public static let takeoffWeight: Self = "takeoff-weight"
  /// The weight before taxiing.
  public static let rampWeight: Self = "ramp-weight"
  /// The weight without usable fuel.
  public static let zeroFuelWeight: Self = "zero-fuel-weight"
  /// The fuel aboard.
  public static let fuel: Self = "fuel"
  /// The pressure altitude.
  public static let altitude: Self = "altitude"
  /// The airport's elevation.
  public static let airportElevation: Self = "airport-elevation"
  /// The outside air temperature.
  public static let temperature: Self = "temperature"
  /// How far the temperature is above the standard atmosphere's.
  public static let isaDeviation: Self = "isa-deviation"
  /// The wind from ahead; zero where there is none.
  public static let headwind: Self = "headwind"
  /// The wind from behind; zero where there is none.
  public static let tailwind: Self = "tailwind"
  /// The wind across the runway, from either side.
  public static let crosswind: Self = "crosswind"
  /// The headwind at the altitude climbed to, for a package that tells it from the runway's.
  public static let headwindAtAltitude: Self = "headwind-at-altitude"
  /// The tailwind at the altitude climbed to.
  public static let tailwindAtAltitude: Self = "tailwind-at-altitude"
  /// The wind's speed.
  public static let windSpeed: Self = "wind-speed"
  /// Where the wind blows from, against the same north as ``runwayHeading``: with a tower's magnetic
  /// wind, give the magnetic heading.
  public static let windDirection: Self = "wind-direction"
  /// The angle between the wind and the runway.
  public static let windAngle: Self = "wind-angle"
  /// The runway's heading, against the same north as ``windDirection``.
  public static let runwayHeading: Self = "runway-heading"
  /// How far the peak gust is above the steady wind.
  public static let gustFactor: Self = "gust-factor"
  /// The runway's slope, positive uphill in the direction of travel.
  public static let slope: Self = "slope"
  /// The depth of what lies on the runway.
  public static let depth: Self = "depth"
  /// The runway condition code.
  public static let rwycc: Self = "rwycc"
  /// The height a distance clears.
  public static let obstacleHeight: Self = "obstacle-height"
  /// The length of runway available.
  public static let runwayLength: Self = "runway-length"
  /// A factor the manual multiplies a landing distance by to give the one required.
  public static let operationalFactor: Self = "operational-factor"
  /// The center of gravity.
  public static let cg: Self = "cg"
  /// The indicated airspeed.
  public static let indicatedAirspeed: Self = "indicated-airspeed"
  /// The share of rated power.
  public static let percentPower: Self = "percent-power"
  /// The engine's speed.
  public static let engineRPM: Self = "engine-rpm"
  /// The manifold pressure.
  public static let manifoldPressure: Self = "manifold-pressure"
  /// The time spent holding.
  public static let holdingDuration: Self = "holding-duration"
  /// The rate of descent.
  public static let descentRate: Self = "descent-rate"
  /// The height a glide begins above the ground.
  public static let heightAboveTerrain: Self = "height-above-terrain"

  /// The name as the package spells it.
  public let rawValue: String

  /// The name a package spells `rawValue`.
  public init(rawValue: String) {
    self.rawValue = rawValue
  }
}

/// A phase of flight.
public enum Phase: String, Sendable, Hashable, CaseIterable, Codable {
  /// The takeoff, with its climb.
  case takeoff

  /// The climb en route.
  case climb

  /// Level flight, range, endurance and holding among it.
  case cruise

  /// Any descent before the landing, a glide among them.
  case descent

  /// The landing, with its approach.
  case landing

  /// A go-around or balked landing.
  case goAround = "go-around"

  /// The identities whose data settles a phase's default choices.
  public var principalIdentities: [Identity] {
    switch self {
      case .takeoff:
        [.takeoffGroundRoll, .takeoffDistanceOverObstacle, .takeoffFieldLength]
      case .landing:
        [.landingGroundRoll, .landingDistanceOverObstacle, .landingFieldLength]
      case .climb: [.climbClimbRate, .climbClimbGradient]
      case .cruise: [.cruiseTrueAirspeed, .cruiseFuelFlow]
      case .descent: [.descentDescentTime, .descentDescentFuel, .descentDescentDistance]
      case .goAround: [.goAroundClimbRate, .goAroundClimbGradient]
    }
  }

  /// Whether only a table says on which side of an input the phase's figures worsen. A cruise speed
  /// may rise with altitude and a headwind shortens a glide, so the side an input's variable gives
  /// doesn't hold for them.
  var hasOwnWorseSides: Bool { self == .cruise || self == .descent }
}

/// What a package computes: a canonical `<phase>/<quantity>`, or a produced name such as
/// `approach-speed`.
public struct Identity: PackageName {
  /// The distance along the ground to lift off.
  public static let takeoffGroundRoll = Self(.takeoff, "ground-roll")
  /// The takeoff distance to the manual's screen height.
  public static let takeoffDistanceOverObstacle = Self(.takeoff, "distance-over-obstacle")
  /// The runway length a takeoff requires.
  public static let takeoffFieldLength = Self(.takeoff, "field-length")
  /// The distance to accelerate and then stop.
  public static let takeoffAccelerateStopDistance = Self(.takeoff, "accelerate-stop-distance")
  /// The distance to accelerate, lose an engine and take off.
  public static let takeoffAccelerateGoDistance = Self(.takeoff, "accelerate-go-distance")
  /// The rate of climb after takeoff.
  public static let takeoffClimbRate = Self(.takeoff, "climb-rate")
  /// The climb gradient after takeoff.
  public static let takeoffClimbGradient = Self(.takeoff, "climb-gradient")
  /// The distance along the ground to stop.
  public static let landingGroundRoll = Self(.landing, "ground-roll")
  /// The landing distance from the manual's screen height.
  public static let landingDistanceOverObstacle = Self(.landing, "distance-over-obstacle")
  /// The runway length a landing requires.
  public static let landingFieldLength = Self(.landing, "field-length")
  /// The reference landing speed.
  public static let landingSpeedVref = Self(.landing, "speed-vref")
  /// The approach speed.
  public static let landingSpeedApproach = Self(.landing, "speed-approach")
  /// The rate of climb en route.
  public static let climbClimbRate = Self(.climb, "climb-rate")
  /// The climb gradient en route.
  public static let climbClimbGradient = Self(.climb, "climb-gradient")
  /// The airspeed to climb at.
  public static let climbSpeedClimb = Self(.climb, "speed-climb")
  /// The time to climb to an altitude.
  public static let climbClimbTime = Self(.climb, "climb-time")
  /// The fuel to climb to an altitude.
  public static let climbClimbFuel = Self(.climb, "climb-fuel")
  /// The distance to climb to an altitude.
  public static let climbClimbDistance = Self(.climb, "climb-distance")
  /// The true airspeed in cruise.
  public static let cruiseTrueAirspeed = Self(.cruise, "true-airspeed")
  /// The fuel flow in cruise.
  public static let cruiseFuelFlow = Self(.cruise, "fuel-flow")
  /// The range.
  public static let cruiseRange = Self(.cruise, "range")
  /// The endurance.
  public static let cruiseEndurance = Self(.cruise, "endurance")
  /// The time to descend from an altitude.
  public static let descentDescentTime = Self(.descent, "descent-time")
  /// The fuel to descend from an altitude.
  public static let descentDescentFuel = Self(.descent, "descent-fuel")
  /// The distance to descend from an altitude.
  public static let descentDescentDistance = Self(.descent, "descent-distance")
  /// The distance glided from a height.
  public static let descentGlideDistance = Self(.descent, "glide-distance")
  /// The rate of climb in a go-around.
  public static let goAroundClimbRate = Self(.goAround, "climb-rate")
  /// The climb gradient in a go-around.
  public static let goAroundClimbGradient = Self(.goAround, "climb-gradient")

  /// The name as the package spells it.
  public let rawValue: String

  /// The phase of a canonical name, or nil for any other.
  public var phase: Phase? { canonicalParts?.phase }

  /// The quantity of a canonical name, or nil for any other.
  public var quantity: String? { canonicalParts?.quantity }

  private var canonicalParts: (phase: Phase, quantity: String)? {
    let parts = rawValue.split(separator: "/", maxSplits: 1)
    guard parts.count == 2, let phase = Phase(rawValue: String(parts[0])) else { return nil }
    return (phase, String(parts[1]))
  }

  /// The name a package spells `rawValue`.
  public init(rawValue: String) {
    self.rawValue = rawValue
  }

  /// The canonical name of a phase's quantity.
  public init(_ phase: Phase, _ quantity: String) {
    self.init(rawValue: "\(phase.rawValue)/\(quantity)")
  }
}
