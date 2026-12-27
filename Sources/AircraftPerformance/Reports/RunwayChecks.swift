import Foundation
import MeasurementKit

/// Compares a report's figures with the runway and what is off its end.
struct RunwayChecks {
  let request: RunwayRequest

  /// Everything the checked figures say against the runway, and what an obstacle requires of the
  /// climb.
  func check(_ figures: CheckedFigures)
    -> (requirement: ClimbRequirement?, notes: [PerformanceNote])
  {
    var notes = lengths(
      run: figures.run,
      governing: figures.governing,
      accelerateStop: figures.accelerateStop
    )
    notes += limitWeights(figures.limitWeights)
    if let answer = figures.goAround { notes += goAround(answer) }
    guard let climb = figures.climb else { return (nil, notes) }
    let checked = obstacle(
      length: figures.governing,
      screen: climb.screen,
      gradient: climb.gradient
    )
    return (checked.requirement, notes + checked.notes)
  }

  /// The run and the governing length against the runway, and the accelerate-stop distance where
  /// there is one. Without a run, a takeoff distance has to fit the run available, which the run
  /// then does too. With neither run nor governing length, the runway isn't checked, and an
  /// accelerate-stop distance the aircraft defines and gives no value of is unchecked.
  private func lengths(
    run: ReportFigure<UnitLength>,
    governing: ReportFigure<UnitLength>,
    accelerateStop: ReportFigure<UnitLength>? = nil
  ) -> [PerformanceNote] {
    let isWithoutRun = run.measurement == nil && run.question == nil
    var notes = [run, governing, accelerateStop].compactMap(\.self)
      .compactMap { comparison(of: $0, isWithoutRun: isWithoutRun) }
    if run.measurement == nil && governing.measurement == nil {
      notes.append(PerformanceNote(.runwayNotChecked, [run.field, governing.field]))
    }
    if let stop = accelerateStop, stop.measurement == nil, let figure = stop.figure {
      notes.append(unchecked(figure, of: stop.identity, stop.field))
    }
    return notes
  }

  /// The weight against each limit weight, one without a value being unchecked.
  private func limitWeights(_ weights: [LimitWeight]) -> [PerformanceNote] {
    let flown = request.loadout.computedWeight
    return weights.compactMap { weight in
      let figure = weight.figure
      switch weight.standing {
        case .noLimit: return nil
        case .unavailable:
          return unchecked(figure.figure, of: figure.identity, .limitWeights)
        case .limits:
          guard let limit = figure.measurement, flown > limit else { return nil }
          return PerformanceNote(
            .weightAboveLimitWeight(
              figure.identity,
              weight: flown,
              limit: limit
            ),
            [.limitWeights]
          )
      }
    }
  }

  /// What clearing the obstacle requires of the climb, and whether the climb gives it.
  ///
  /// - Parameter screen: The height the takeoff length clears, or nil where nothing says.
  private func obstacle(
    length: ReportFigure<UnitLength>,
    screen: Measurement<UnitLength>?,
    gradient: ReportFigure<UnitSlope>
  ) -> (requirement: ClimbRequirement?, notes: [PerformanceNote]) {
    guard let obstacle = request.obstacle else { return (nil, []) }
    let fields: Set<ReportField> = [length.field, gradient.field]
    guard let distance = length.measurement else {
      return (nil, [PerformanceNote(.obstacleNotChecked(.takeoffLength), fields)])
    }
    guard let screen else {
      return (nil, [PerformanceNote(.obstacleNotChecked(.screenHeight), fields)])
    }
    let requirement = Obstacle(
      height: obstacle.height - screen.converted(to: obstacle.height.unit)
        + Obstacle.screenHeight.converted(to: obstacle.height.unit),
      distanceFromDepartureEnd: obstacle.distanceFromDepartureEnd
    )
    .climbRequirement(
      takeoffDistance: distance,
      availableTakeoffRun: request.runway.availableTakeoffRun
    )
    return (requirement, notes(on: requirement, gradient.measurement, obstacle, fields))
  }

  private func notes(
    on requirement: ClimbRequirement,
    _ gradient: Measurement<UnitSlope>?,
    _ obstacle: Obstacle,
    _ fields: Set<ReportField>
  ) -> [PerformanceNote] {
    guard !requirement.isMet(by: gradient) else { return [] }
    switch requirement {
      case .none: return []
      case .unclearable:
        return [PerformanceNote(.obstacleWithinTakeoffDistance(height: obstacle.height), fields)]
      case .gradient(let required):
        return [
          PerformanceNote(
            .insufficientClimbGradient(required: required, available: gradient),
            fields
          )
        ]
    }
  }

  /// A go-around that doesn't meet its requirement, or one the aircraft defines an answer for and
  /// gives none here.
  private func goAround(_ answer: ReportAnswer) -> [PerformanceNote] {
    switch answer.value {
      case .value(false): [PerformanceNote(.doesNotMeetGoAroundGradient, [answer.field])]
      case .value(true): []
      default:
        answer.identity.map { identity in
          [
            PerformanceNote(
              .goAroundNotChecked(
                name: identity.rawValue,
                reason: answer.figure?.refusal?.message ?? "",
                isPublished: answer.isPublished
              ),
              [answer.field]
            )
          ]
        } ?? []
    }
  }

  private func unchecked(_ figure: Figure?, of identity: Identity, _ field: ReportField)
    -> PerformanceNote
  {
    let reason = figure?.refusal?.message ?? ""
    return PerformanceNote(.limitNotChecked(name: identity.rawValue, reason: reason), [field])
  }

  private func comparison(of length: ReportFigure<UnitLength>, isWithoutRun: Bool)
    -> PerformanceNote?
  {
    guard let required = length.measurement,
      let compared = PerformanceNote.ComparedLength(length.field)
    else { return nil }
    let available = available(to: compared, isWithoutRun: isWithoutRun)
    guard required > available else { return nil }
    return PerformanceNote(
      .lengthExceedsAvailable(compared, required: required, available: available),
      [length.field]
    )
  }

  private func available(to length: PerformanceNote.ComparedLength, isWithoutRun: Bool)
    -> Measurement<UnitLength>
  {
    let runway = request.runway
    let shorterTakeoff = min(runway.availableTakeoffRun, runway.availableTakeoffDistance)
    return switch length {
      case .takeoffRun, .accelerateStopDistance: runway.availableTakeoffRun
      case .takeoffDistance: isWithoutRun ? shorterTakeoff : runway.availableTakeoffDistance
      case .takeoffFieldLength: shorterTakeoff
      case .landingRun, .landingDistance, .landingFieldLength: runway.availableLandingDistance
    }
  }
}

/// The figures of a takeoff or landing that are checked against its runway.
struct CheckedFigures {
  let run: ReportFigure<UnitLength>

  /// The length compared with the runway beside the run.
  let governing: ReportFigure<UnitLength>

  var accelerateStop: ReportFigure<UnitLength>?
  let limitWeights: [LimitWeight]

  /// The takeoff climb, which clears an obstacle.
  var climb: Climb?

  var goAround: ReportAnswer?

  /// Every package figure checked.
  var figures: [Figure] {
    let lengths = [run, governing] + [accelerateStop].compactMap(\.self)
    return lengths.flatMap(\.figures) + limitWeights.flatMap(\.figure.figures)
      + (climb?.gradient.figures ?? []) + [goAround?.figure].compactMap(\.self)
  }

  /// Every status of the figures checked, with that of a derived gradient.
  var statuses: Set<DataStatus> {
    figures.reduce(into: climb?.gradient.statuses ?? []) { $0.formUnion($1.statuses) }
  }

  struct Climb {
    let gradient: ReportFigure<UnitSlope>

    /// The height the takeoff length clears, or nil where nothing says.
    let screen: Measurement<UnitLength>?
  }
}

extension ReportFigure {
  /// The value shown, or nil where there is none.
  var measurement: Measurement<UnitType>? {
    switch value {
      case .value(let measurement), .valueWithUncertainty(let measurement, _): measurement
      case .invalid, .notAvailable, .notAuthorized, .offscaleHigh, .offscaleLow: nil
    }
  }
}
