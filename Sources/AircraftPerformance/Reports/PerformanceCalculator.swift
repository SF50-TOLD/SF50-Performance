public import Foundation

/// Computes the takeoff and landing reports of an aircraft.
///
/// Nothing throws: where the package gives no figure, the report's field says why.
public struct PerformanceCalculator: Sendable {
  /// The airplane computed for.
  public let aircraft: Aircraft

  /// What the operator adds to the manual's figures.
  public var policies: PerformancePolicies

  /// Which reader computes the tables.
  public var reader: TableReaderPreference

  /// How tables are read between printed values.
  public var mode: ReadMode

  /// The lengths a package gives for a runway condition under names of their own.
  let conditionLengths: ConditionLengths

  /// A calculator for one airplane.
  public init(
    aircraft: Aircraft,
    policies: PerformancePolicies = PerformancePolicies(),
    reader: TableReaderPreference = .lookup,
    mode: ReadMode = .interpolate
  ) {
    self.aircraft = aircraft
    self.policies = policies
    self.reader = reader
    self.mode = mode
    conditionLengths = ConditionLengths(aircraft)
  }

  /// Every figure of a takeoff.
  public func takeoff(_ request: RunwayRequest) -> TakeoffReport {
    ReportBuilder(self, request, phase: .takeoff).takeoffReport()
  }

  /// Every figure of a landing, with its go-around.
  public func landing(_ request: RunwayRequest) -> LandingReport {
    ReportBuilder(self, request, phase: .landing).landingReport()
  }
}

/// A takeoff or landing on one runway.
public struct RunwayRequest: Sendable {
  /// The weather.
  public var conditions: Conditions

  /// What the airplane carries, and the values chosen on the package's axes.
  public var loadout: Loadout

  /// The runway.
  public var runway: RunwayInput

  /// The peak gust, when one is reported.
  public var windGust: Measurement<UnitSpeed>?

  /// What is on the runway. Starts as what the runway's NOTAM reports; nil is a dry runway.
  public var contamination: Contamination?

  /// The obstacle to clear. Starts as the one the runway's NOTAM reports.
  public var obstacle: Obstacle?

  /// A request for a runway, with what its NOTAM reports.
  public init(
    conditions: Conditions,
    loadout: Loadout,
    runway: RunwayInput,
    windGust: Measurement<UnitSpeed>? = nil
  ) {
    self.conditions = conditions
    self.loadout = loadout
    self.runway = runway
    self.windGust = windGust
    contamination = runway.notam?.contamination
    obstacle = runway.notam?.obstacle
  }
}
