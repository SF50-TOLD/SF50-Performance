public import Foundation
public import MeasurementKit

/// The climb figures of some schedules by altitude.
///
/// Between two levels a figure is read linearly, and where either of them has none, so has the
/// interval between. Below the lowest level and above the highest, their figures hold.
public struct ClimbProfile: Sendable {
  /// The step of the distance integration.
  private static let distanceStep = 0.1

  /// The step of the altitude integration, and of the search for altitudes without a gradient.
  private static let altitudeStep = 50.0

  /// The levels in ascending order: those asked for, and one at every multiple of 500 ft between
  /// them.
  public let levels: [Level]

  /// The choices to make, one per axis, sorted by axis.
  public let questions: [ChoiceQuestion]

  /// What to say beside the figures.
  public let notes: [PerformanceNote]

  /// A profile of some levels' figures, as a preview or a test shows one.
  public init(
    levels: [Level],
    questions: [ChoiceQuestion] = [],
    notes: [PerformanceNote] = []
  ) {
    self.levels = levels.sorted { $0.altitude < $1.altitude }
    self.questions = questions
    self.notes = notes
  }

  /// The climb gradient at an altitude.
  public func gradient(at altitude: Measurement<UnitLength>, schedule: ClimbSchedule)
    -> Value<Measurement<UnitSlope>>
  {
    read(at: altitude, schedule: schedule) { $0.gradient.value }
  }

  /// The true airspeed of the climb speed at an altitude.
  public func trueAirspeed(at altitude: Measurement<UnitLength>, schedule: ClimbSchedule)
    -> Value<Measurement<UnitSpeed>>
  {
    read(at: altitude, schedule: schedule, \.trueAirspeed)
  }

  /// The direction the wind is from at an altitude, in degrees true; nil where it has none.
  public func windDirection(at altitude: Measurement<UnitLength>) -> Measurement<UnitAngle>? {
    switch position(at: altitude) {
      case nil: nil
      case .at(let level): level.conditions.windDirection
      case let .between(low, high, fraction):
        ClimbLevel.direction(
          low.conditions.windDirection,
          high.conditions.windDirection,
          fraction
        )
    }
  }

  /// The wind's speed at an altitude; nil where it isn't known.
  public func windSpeed(at altitude: Measurement<UnitLength>) -> Measurement<UnitSpeed>? {
    switch position(at: altitude) {
      case nil: nil
      case .at(let level): level.conditions.windSpeed
      case let .between(low, high, fraction):
        ClimbLevel.linear(low.conditions.windSpeed, high.conditions.windSpeed, fraction)
    }
  }

  /// The distance over the ground, without wind, to climb from one altitude to a higher one; nil
  /// where the climb passes an altitude without a positive gradient.
  public func distance(
    from bottom: Measurement<UnitLength>,
    to top: Measurement<UnitLength>,
    schedule: ClimbSchedule
  ) -> Measurement<UnitLength>? {
    var altitude = bottom.converted(to: .feet).value
    var remaining = top.converted(to: .feet).value - altitude
    guard remaining > 0 else { return nil }
    var total = 0.0
    while remaining > 0 {
      let step = min(Self.altitudeStep, remaining)
      guard let low = feetPerNauticalMile(at: altitude, schedule),
        let high = feetPerNauticalMile(at: altitude + step, schedule), low > 0, high > 0
      else { return nil }
      total += step / ((low + high) / 2)
      altitude += step
      remaining -= step
    }
    return Measurement(value: total, unit: .nauticalMiles)
  }

  /// The altitude reached after a distance over the ground, without wind; nil for a negative
  /// distance, or where the climb passes an altitude without a gradient.
  public func altitude(
    after distance: Measurement<UnitLength>,
    from bottom: Measurement<UnitLength>,
    schedule: ClimbSchedule
  ) -> Measurement<UnitLength>? {
    var remaining = distance.converted(to: .nauticalMiles).value
    var altitude = bottom.converted(to: .feet).value
    guard remaining >= 0, !levels.isEmpty else { return nil }
    while remaining > 0 {
      let step = min(Self.distanceStep, remaining)
      guard let low = feetPerNauticalMile(at: altitude, schedule),
        let high = feetPerNauticalMile(at: altitude + low * step, schedule)
      else { return nil }
      altitude += (low + high) / 2 * step
      remaining -= step
    }
    return Measurement(value: altitude, unit: .feet)
  }

  /// The lowest altitude between two that has no gradient, and why.
  public func firstGradientGap(
    from bottom: Measurement<UnitLength>,
    to top: Measurement<UnitLength>,
    schedule: ClimbSchedule
  ) -> (altitude: Measurement<UnitLength>, reason: Value<Measurement<UnitSlope>>)? {
    steps(from: bottom, to: top).lazy
      .map { (altitude: $0, reason: gradient(at: $0, schedule: schedule)) }
      .first { $0.reason.nominal == nil }
  }

  /// The bands between two altitudes without a gradient, lowest first.
  public func bandsWithoutGradient(
    from bottom: Measurement<UnitLength>,
    to top: Measurement<UnitLength>,
    schedule: ClimbSchedule
  ) -> [ClosedRange<Measurement<UnitLength>>] {
    var bands = [ClosedRange<Measurement<UnitLength>>]()
    var start: Measurement<UnitLength>?
    let altitudes = steps(from: bottom, to: top)
    for altitude in altitudes {
      let isCovered = gradient(at: altitude, schedule: schedule).nominal != nil
      if !isCovered && start == nil {
        start = altitude
      } else if isCovered, let began = start {
        bands.append(began...altitude)
        start = nil
      }
    }
    if let start, let last = altitudes.last { bands.append(start...last) }
    return bands
  }

  private func steps(
    from bottom: Measurement<UnitLength>,
    to top: Measurement<UnitLength>
  ) -> [Measurement<UnitLength>] {
    let start = bottom.converted(to: .feet).value
    let end = top.converted(to: .feet).value
    guard end > start else { return [] }
    return (Array(stride(from: start, to: end, by: Self.altitudeStep)) + [end])
      .map { Measurement(value: $0, unit: .feet) }
  }

  private func feetPerNauticalMile(at feet: Double, _ schedule: ClimbSchedule) -> Double? {
    gradient(at: Measurement(value: feet, unit: .feet), schedule: schedule).nominal?
      .converted(to: .feetPerNauticalMile).value
  }

  private func read<UnitType: Dimension>(
    at altitude: Measurement<UnitLength>,
    schedule: ClimbSchedule,
    _ figure: (ClimbData) -> Value<Measurement<UnitType>>
  ) -> Value<Measurement<UnitType>> {
    func value(_ level: Level) -> Value<Measurement<UnitType>> {
      level.climbData(for: schedule).map(figure) ?? .notAvailable
    }
    return switch position(at: altitude) {
      case nil: .notAvailable
      case .at(let level): value(level)
      case let .between(low, high, fraction): value(low).interpolated(to: value(high), fraction)
    }
  }

  /// Where an altitude falls among the levels.
  private func position(at altitude: Measurement<UnitLength>) -> Position? {
    guard let lowest = levels.first, let highest = levels.last else { return nil }
    if altitude <= lowest.altitude { return .at(lowest) }
    guard let above = levels.firstIndex(where: { $0.altitude >= altitude }) else {
      return .at(highest)
    }
    let high = levels[above]
    if high.altitude == altitude { return .at(high) }
    let low = levels[above - 1]
    let fraction =
      (altitude.converted(to: .feet) - low.altitude.converted(to: .feet)).value
      / (high.altitude.converted(to: .feet) - low.altitude.converted(to: .feet)).value
    return .between(low, high, fraction: fraction)
  }

  private enum Position {
    case at(Level)
    case between(Level, Level, fraction: Double)
  }

  /// The climb figures at one altitude.
  public struct Level: Sendable {
    /// The altitude, as a ``ClimbLevel`` gives it.
    public let altitude: Measurement<UnitLength>

    /// The weather there.
    public let conditions: Conditions

    let data: [ClimbSchedule: ClimbData]

    /// The figures at an altitude, by schedule.
    public init(
      altitude: Measurement<UnitLength>,
      conditions: Conditions,
      data: [ClimbSchedule: ClimbData]
    ) {
      self.altitude = altitude
      self.conditions = conditions
      self.data = data
    }

    /// The figures of a schedule; nil for one that wasn't asked for.
    public func climbData(for schedule: ClimbSchedule) -> ClimbData? { data[schedule] }
  }

  /// The climb figures of one schedule at one altitude.
  public struct ClimbData: Sendable {
    /// The climb gradient, in still air.
    public let gradient: ReportFigure<UnitSlope>

    /// The rate of climb.
    public let rate: ReportFigure<UnitSpeed>

    /// The speed to climb at, as the package gives it.
    public let speed: ReportFigure<UnitSpeed>

    /// The true airspeed of that speed.
    public let trueAirspeed: Value<Measurement<UnitSpeed>>

    /// The figures of a schedule.
    public init(
      gradient: ReportFigure<UnitSlope>,
      rate: ReportFigure<UnitSpeed>,
      speed: ReportFigure<UnitSpeed>,
      trueAirspeed: Value<Measurement<UnitSpeed>>
    ) {
      self.gradient = gradient
      self.rate = rate
      self.speed = speed
      self.trueAirspeed = trueAirspeed
    }
  }
}

extension Value {
  /// The value a fraction of the way to another, with its uncertainty where both have one, or
  /// whichever of the two has no value.
  fileprivate func interpolated<UnitType: Dimension>(to other: Self, _ fraction: Double) -> Self
  where T == Measurement<UnitType> {
    guard let low = nominal else { return self }
    guard let high = other.nominal?.converted(to: low.unit) else { return other }
    let between = { (from: Double, to: Double) in
      Measurement(value: from + (to - from) * fraction, unit: low.unit)
    }
    let value = between(low.value, high.value)
    guard let spread = uncertainty(in: low.unit),
      let otherSpread = other.uncertainty(in: low.unit)
    else { return .value(value) }
    return .valueWithUncertainty(value, uncertainty: between(spread, otherSpread))
  }

  private func uncertainty<UnitType: Dimension>(in unit: UnitType) -> Double?
  where T == Measurement<UnitType> {
    guard case .valueWithUncertainty(_, let uncertainty) = self else { return nil }
    return uncertainty.converted(to: unit).value
  }
}
