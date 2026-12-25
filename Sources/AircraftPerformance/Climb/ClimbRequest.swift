public import Foundation

/// The weather at one altitude of a climb.
public struct ClimbLevel: Sendable, Equatable {
  /// The altitude: the pressure altitude, unless the conditions carry an altimeter setting that
  /// corrects it.
  public var altitude: Measurement<UnitLength>

  /// The weather there. Its wind direction is in degrees true.
  public var conditions: Conditions

  /// The weather at an altitude.
  public init(altitude: Measurement<UnitLength>, conditions: Conditions) {
    self.altitude = altitude
    self.conditions = conditions
  }
}

/// A way of flying a climb that the package has figures for.
public struct ClimbSchedule: Sendable, Hashable {
  /// The phase climbed in: ``Phase/takeoff``, ``Phase/climb`` or ``Phase/goAround``.
  public let phase: Phase

  /// The values on the package's axes that make it this schedule, which win over the loadout's.
  public let choices: Choices

  /// A phase flown with some values chosen.
  public init(phase: Phase = .climb, choices: Choices = [:]) {
    self.phase = phase
    self.choices = choices
  }
}

/// The climb figures asked for at a set of altitudes.
public struct ClimbRequest: Sendable {
  /// What the airplane carries, and the values chosen on the package's axes.
  public var loadout: Loadout

  /// The schedules to read.
  public var schedules: [ClimbSchedule]

  /// The weather by altitude.
  public var levels: [ClimbLevel]

  /// The true course flown; nil figures the climb in still air.
  public var course: Measurement<UnitAngle>?

  /// The schedules' figures through some levels.
  public init(
    loadout: Loadout,
    schedules: [ClimbSchedule],
    levels: [ClimbLevel],
    course: Measurement<UnitAngle>? = nil
  ) {
    self.loadout = loadout
    self.schedules = schedules
    self.levels = levels
    self.course = course
  }
}

/// A climb between two altitudes.
public struct ClimbSegmentRequest: Sendable {
  /// What the airplane carries, and the values chosen on the package's axes.
  public var loadout: Loadout

  /// Where the climb starts.
  public var bottom: ClimbLevel

  /// Where it ends.
  public var top: ClimbLevel

  /// The true course flown; nil figures the climb in still air.
  public var course: Measurement<UnitAngle>?

  /// The climb from one level to another.
  public init(
    loadout: Loadout,
    from bottom: ClimbLevel,
    to top: ClimbLevel,
    course: Measurement<UnitAngle>? = nil
  ) {
    self.loadout = loadout
    self.bottom = bottom
    self.top = top
    self.course = course
  }
}
