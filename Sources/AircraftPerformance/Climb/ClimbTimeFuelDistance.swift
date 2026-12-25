public import Foundation

/// The time, fuel and distance to climb between two altitudes.
///
/// Each is what the package gives from the bottom level to the top one, and none where the top
/// isn't above the bottom, or where the package gives less at the top than at the bottom. Fuel the
/// manual adds for start, taxi and takeoff isn't part of it.
public struct ClimbTimeFuelDistance: Sendable {
  /// The time to climb.
  public let time: ReportFigure<UnitDuration>

  /// The fuel burned, where the package gives it by volume.
  public let fuelVolume: ReportFigure<UnitVolume>

  /// The fuel burned, where the package gives it by mass.
  public let fuelMass: ReportFigure<UnitMass>

  /// The distance covered.
  public let distance: ReportFigure<UnitLength>

  /// The choices to make, one per axis, sorted by axis.
  public let questions: [ChoiceQuestion]

  /// What to say beside the figures.
  public let notes: [PerformanceNote]
}
