public import Foundation
public import MeasurementKit

/// The performance numbers for one runway on one leg.
///
/// Which fields are populated depends on the leg: a takeoff has a Vx climb gradient and no reference
/// speed, a landing the reverse. Every number keeps its ``Value`` wrapper, so that
/// a readout can say why there is none instead of showing a plausible-looking number.
public struct RunwayPerformance: Sendable {
  /// Ground run: brake release to liftoff, or touchdown to full stop.
  public let groundRun: Value<Measurement<UnitLength>>

  /// The total distance over the screen on takeoff and from it on landing, or the field length
  /// where the aircraft gives no such distance.
  public let distance: Value<Measurement<UnitLength>>

  /// Climb gradient at Vx. Takeoff only.
  public let climbGradient: Value<Measurement<UnitSlope>>?

  /// Reference approach speed. Landing only.
  public let VREF: Value<Measurement<UnitSpeed>>?

  /// Creates a result from already-calculated values.
  ///
  /// - Parameters:
  ///   - groundRun: Ground run distance.
  ///   - distance: Total distance over or from the screen height.
  ///   - climbGradient: Vx climb gradient, for a takeoff.
  ///   - VREF: Reference approach speed, for a landing.
  public init(
    groundRun: Value<Measurement<UnitLength>>,
    distance: Value<Measurement<UnitLength>>,
    climbGradient: Value<Measurement<UnitSlope>>? = nil,
    VREF: Value<Measurement<UnitSpeed>>? = nil
  ) {
    self.groundRun = groundRun
    self.distance = distance
    self.climbGradient = climbGradient
    self.VREF = VREF
  }

  /// Creates a result standing in for a calculation that couldn't be set up.
  ///
  /// - Parameter operation: The leg that was being calculated, which decides which fields exist.
  public init(invalidFor operation: Operation) {
    groundRun = .invalid
    distance = .invalid
    climbGradient = operation == .takeoff ? .invalid : nil
    VREF = operation == .landing ? .invalid : nil
  }
}

extension RunwayPerformance {
  /// The numbers of a takeoff report a readout shows.
  public init(_ report: TakeoffReport) {
    self.init(
      groundRun: report.results.takeoffRun.value,
      distance: report.results.governingLength.value,
      climbGradient: report.results.takeoffClimbGradient.value
    )
  }

  /// The numbers of a landing report a readout shows.
  public init(_ report: LandingReport) {
    self.init(
      groundRun: report.results.landingRun.value,
      distance: report.results.governingLength.value,
      VREF: report.results.Vref.value
    )
  }
}

/// Everything a headless readout needs about one airport at one moment.
public struct AirportPerformance: Sendable {
  /// The airport's `recordID`.
  public let airportRecordID: String

  /// The airport's name.
  public let airportName: String

  /// The identifier a readout shows for the airport.
  public let airportDisplayID: String

  /// The leg these numbers were calculated for.
  public let operation: Operation

  /// Every runway at the airport.
  public let runways: [RunwaySnapshot]

  /// The conditions the numbers were calculated from, or `nil` when weather could not be loaded.
  public let conditions: Conditions?

  /// Results keyed by runway name. Empty when there were no conditions to calculate from.
  public let results: [String: RunwayPerformance]

  /// Creates a result set.
  ///
  /// - Parameters:
  ///   - airportRecordID: The airport's `recordID`.
  ///   - airportName: The airport's name.
  ///   - airportDisplayID: The identifier a readout shows for the airport.
  ///   - operation: The leg calculated.
  ///   - runways: Every runway at the airport.
  ///   - conditions: The conditions used, or `nil` if weather could not be loaded.
  ///   - results: Results keyed by runway name.
  public init(
    airportRecordID: String,
    airportName: String,
    airportDisplayID: String,
    operation: Operation,
    runways: [RunwaySnapshot],
    conditions: Conditions?,
    results: [String: RunwayPerformance]
  ) {
    self.airportRecordID = airportRecordID
    self.airportName = airportName
    self.airportDisplayID = airportDisplayID
    self.operation = operation
    self.runways = runways
    self.conditions = conditions
    self.results = results
  }

  /// The runway with the given name, if the airport has one.
  ///
  /// - Parameter name: The runway designator.
  /// - Returns: The runway snapshot, or `nil` if the airport has no such runway.
  public func runway(named name: String) -> RunwaySnapshot? {
    runways.first { $0.name == name }
  }
}
