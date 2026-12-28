import Foundation
import MeasurementKit

extension PerformanceNote {
  /// The note in words, stating its values. Text the package gives, such as a limit's name or why
  /// it gives no figure, is passed through as it is.
  public func message(in units: DisplayUnits = .standard) -> String {
    Message(units: units).text(of: kind)
  }
}

/// Writes notes with their values in a set of units.
private struct Message {
  /// The most decimals added to tell two numbers apart, past which a double has no more.
  private static let mostExtraDecimals = 17

  let units: DisplayUnits

  func text(of kind: PerformanceNote.Kind) -> String {
    switch kind {
      case .choiceRequired, .missingInput, .choiceNotUsed, .inputNotUsed, .choiceOpen,
        .configurationNote, .runwayConditionNotShown:
        textOfChoice(kind)
      case .noFigureInWind, .noLengthForCondition, .noClimb, .stillAirLength,
        .levelRunwayLength, .noFigure, .offscale,
        .inputHeld, .computedValueHeld, .correctionBeyondData, .dataNotApproved, .valueIsBound,
        .gradientFromRate,
        .assumed, .screenHeightAssumed, .assumedDepth, .assumedRunwayValue:
        textOfData(kind)
      case .runwayConditionNotApplied, .runwayConditionShorterThanDry, .runwayConditionUnchanged,
        .runwayConditionLengthSubstituted, .VREFAdditiveNotApplied, .VREFAdditiveApproximate,
        .rwyCCSafetyFactorNotApplied:
        textOfFigure(kind)
      case .limitExceeded, .crosswindAboveDemonstrated, .limitNotChecked, .goAroundNotChecked,
        .lengthExceedsAvailable, .weightAboveLimitWeight, .runwayNotChecked, .obstacleNotChecked,
        .obstacleWithinTakeoffDistance, .insufficientClimbGradient, .doesNotMeetGoAroundGradient:
        textOfRunway(kind)
    }
  }
}

// MARK: - Choices and inputs

extension Message {
  private func textOfChoice(_ kind: PerformanceNote.Kind) -> String {
    switch kind {
      case let .choiceRequired(_, label, offered):
        let values = list(offered.map(\.rawValue))
        return String(
          localized: "Choose \(label): \(values).",
          bundle: .module,
          comment: "A performance note. The arguments are what to choose and the values."
        )
      case .missingInput(let variable):
        return String(
          localized: "No figure without a value for “\(variable.rawValue)”.",
          bundle: .module,
          comment: "A performance note. The argument is the name of an input."
        )
      case let .choiceNotUsed(axis, chosen):
        let values = list(chosen.values.map(\.rawValue).sorted())
        return String(
          localized: "Your choice of \(values) for “\(axis.rawValue)” isn’t part of these figures.",
          bundle: .module,
          comment: "A performance note. The arguments are the values and the axis."
        )
      case .inputNotUsed(let variable):
        return String(
          localized: "Your value for “\(variable.rawValue)” isn’t part of these figures.",
          bundle: .module,
          comment: "A performance note. The argument is the name of an input."
        )
      case .choiceOpen(let axis):
        return String(
          localized:
            "Nothing is chosen for “\(axis.rawValue)”, so its correction isn’t in these figures.",
          bundle: .module,
          comment: "A performance note. The argument is the axis."
        )
      case .configurationNote(let note):
        return text(of: note)
      case let .runwayConditionNotShown(axes, inputs):
        let names = list(axes.map(\.rawValue) + inputs.map(\.rawValue))
        return String(
          localized: "What you gave for \(names) isn’t part of these lengths.",
          bundle: .module,
          comment: "A performance note. The argument lists descriptions of the runway."
        )
      default:
        preconditionFailure("\(kind) isn't about a choice")
    }
  }

  private func text(of note: ConfigurationNote) -> String {
    if let text = note.text { return text }
    let sources = list(note.sources)
    return String(
      localized: "See the manual about \(note.subject) (\(sources)).",
      bundle: .module,
      comment: "A performance note. The arguments are the subject and where the manual covers it."
    )
  }
}

// MARK: - Data

extension Message {
  private func textOfData(_ kind: PerformanceNote.Kind) -> String {
    switch kind {
      case .noFigureInWind(.headwind):
        return String(
          localized:
            "No figure in a headwind: the manual gives none, though it gives one for calm air.",
          bundle: .module,
          comment: "A performance note."
        )
      case .noFigureInWind(.tailwind):
        return String(
          localized:
            "No figure in a tailwind: the manual gives none, though it gives one for calm air.",
          bundle: .module,
          comment: "A performance note."
        )
      case .noLengthForCondition(let contamination, .notByConditionCode):
        let condition = name(of: contamination)
        return String(
          localized:
            "No length for \(condition): the manual doesn’t give this length by that code on this surface, so the dry one isn’t shown.",
          bundle: .module,
          comment: "A performance note. The argument is what is on the runway."
        )
      case let .noLengthForCondition(contamination, .prohibited(limit)):
        let condition = name(of: contamination)
        return String(
          localized:
            "No length for \(condition): the limit “\(limit)” doesn’t allow this runway, and the manual gives no length for it.",
          bundle: .module,
          comment: "A performance note. The arguments are what is on the runway and a limit’s name."
        )
      case .noClimb(.topNotAboveBottom):
        return String(
          localized: "No figure to climb: the higher altitude isn’t above the lower one.",
          bundle: .module,
          comment: "A performance note."
        )
      case .noClimb(.lessAtTop):
        return String(
          localized:
            "No figure to climb: in this weather, the manual gives less to the higher altitude than to the lower one.",
          bundle: .module,
          comment: "A performance note."
        )
      case .stillAirLength:
        return String(
          localized: "This length is for calm air. The manual gives none for this headwind.",
          bundle: .module,
          comment: "A performance note."
        )
      case let .levelRunwayLength(slope, isAdverse):
        return levelRunwayLength(slope, isAdverse: isAdverse)
      case .noFigure(_, let reason):
        return String(
          localized: "There is no figure here. \(reason)",
          bundle: .module,
          comment: "A performance note. The argument is why."
        )
      case let .offscale(direction, inputs, isExtrapolated):
        return offscale(direction, inputs, isExtrapolated: isExtrapolated)
      case let .inputHeld(variable, value, heldAt, given):
        return inputHeld(variable.rawValue, value, heldAt, given: given)
      case .computedValueHeld:
        return String(
          localized:
            "A value worked out for a figure is past those the manual prints, so the nearest printed value was used.",
          bundle: .module,
          comment: "A performance note."
        )
      case .correctionBeyondData:
        return String(
          localized: "A figure was computed beyond the data the manual prints for it.",
          bundle: .module,
          comment: "A performance note."
        )
      case let .dataNotApproved(statuses, documents):
        return notApproved(statuses, documents)
      case .valueIsBound(.upperBound):
        return String(
          localized: "The manual gives a value as an upper limit on the true one.",
          bundle: .module,
          comment: "A performance note."
        )
      case .valueIsBound:
        return String(
          localized: "The manual gives a value as a lower limit on the true one.",
          bundle: .module,
          comment: "A performance note."
        )
      case .gradientFromRate:
        return String(
          localized: "The climb gradient is derived from the rate of climb.",
          bundle: .module,
          comment: "A performance note."
        )
      case .assumed(let assumption):
        return assumed(assumption)
      case .screenHeightAssumed(let screen):
        let height = MeasurementText.text(screen, in: units.height)
        return String(
          localized: "Distances are to a height of \(height).",
          bundle: .module,
          comment: "A performance note. The argument is a height."
        )
      case .assumedDepth(let assumed):
        let depth = text(.init(value: assumed.value, unit: nil), symbol: assumed.unit.writtenSymbol)
        return String(
          localized: "A contaminant depth of \(depth) was assumed.",
          bundle: .module,
          comment: "A performance note. The argument is a depth."
        )
      case .assumedRunwayValue(let assumed):
        return String(
          localized: "The runway condition code was taken as “\(assumed.label)”.",
          bundle: .module,
          comment: "A performance note. The argument is the name of a runway condition."
        )
      default:
        preconditionFailure("\(kind) isn't about data")
    }
  }

  private func inputHeld(
    _ name: String,
    _ value: PerformanceNote.Quantity,
    _ heldAt: PerformanceNote.Quantity,
    given: PerformanceNote.Quantity?
  ) -> String {
    let (read, held) = apart(value, heldAt, of: name)
    guard let given else {
      return String(
        localized: "“\(name)” of \(read) is read at \(held).",
        bundle: .module,
        comment: "A performance note. The arguments are the input, its value and the one used."
      )
    }
    let entered = apart(given, value, of: name).value
    return String(
      localized:
        "“\(name)” of \(entered), which the manual’s corrections make \(read), is read at \(held).",
      bundle: .module,
      comment:
        "A performance note. The arguments are the input, its value, the corrected one and the one used."
    )
  }

  private func offscale(
    _ direction: PerformanceNote.Offscale,
    _ inputs: [PerformanceNote.OffscaleInput],
    isExtrapolated: Bool
  ) -> String {
    guard !inputs.isEmpty else { return offscale(direction, isExtrapolated: isExtrapolated) }
    let each = inputs.map { beyond($0, direction) }.joined(separator: "; ")
    return isExtrapolated
      ? String(
        localized: "A figure is extrapolated: \(each).",
        bundle: .module,
        comment:
          "A performance note. The argument lists inputs beyond the values the manual prints."
      )
      : String(
        localized: "\(each), so there is no figure.",
        bundle: .module,
        comment:
          "A performance note. The argument lists inputs beyond the values the manual prints."
      )
  }

  private func offscale(_ direction: PerformanceNote.Offscale, isExtrapolated: Bool) -> String {
    guard !isExtrapolated else { return extrapolated(direction) }
    return direction == .high
      ? String(
        localized: "An input is above the values the manual prints, so there is no figure.",
        bundle: .module,
        comment: "A performance note."
      )
      : String(
        localized: "An input is below the values the manual prints, so there is no figure.",
        bundle: .module,
        comment: "A performance note."
      )
  }

  private func extrapolated(_ direction: PerformanceNote.Offscale) -> String {
    direction == .high
      ? String(
        localized: "An input is above the values the manual prints, so a figure is extrapolated.",
        bundle: .module,
        comment: "A performance note."
      )
      : String(
        localized: "An input is below the values the manual prints, so a figure is extrapolated.",
        bundle: .module,
        comment: "A performance note."
      )
  }

  private func beyond(
    _ input: PerformanceNote.OffscaleInput,
    _ direction: PerformanceNote.Offscale
  ) -> String {
    let name = input.variable.rawValue
    let (read, printed) = apart(input.value, input.nearest, of: name)
    guard let given = input.given else { return beyond(name, read, printed, direction) }
    let entered = apart(given, input.value, of: name).value
    return beyond(name, entered, corrected: read, printed, direction)
  }

  private func beyond(
    _ name: String,
    _ given: String,
    _ printed: String,
    _ direction: PerformanceNote.Offscale
  ) -> String {
    direction == .high
      ? String(
        localized: "“\(name)” of \(given) is above the \(printed) the manual prints",
        bundle: .module,
        comment:
          "Part of a performance note. The arguments are the input, its value and the nearest printed."
      )
      : String(
        localized: "“\(name)” of \(given) is below the \(printed) the manual prints",
        bundle: .module,
        comment:
          "Part of a performance note. The arguments are the input, its value and the nearest printed."
      )
  }

  private func beyond(
    _ name: String,
    _ given: String,
    corrected: String,
    _ printed: String,
    _ direction: PerformanceNote.Offscale
  ) -> String {
    direction == .high
      ? String(
        localized:
          "“\(name)” of \(given), which the manual’s corrections make \(corrected), is above the \(printed) the manual prints",
        bundle: .module,
        comment:
          "Part of a performance note. The arguments are the input, its value, the corrected one and the nearest printed."
      )
      : String(
        localized:
          "“\(name)” of \(given), which the manual’s corrections make \(corrected), is below the \(printed) the manual prints",
        bundle: .module,
        comment:
          "Part of a performance note. The arguments are the input, its value, the corrected one and the nearest printed."
      )
  }

  private func notApproved(_ statuses: Set<DataStatus>, _ documents: [String]) -> String {
    let marks = list(statuses.sorted { $0.rawValue < $1.rawValue }.map(name(of:)))
    guard !documents.isEmpty else {
      return String(
        localized: "A figure comes from data marked \(marks).",
        bundle: .module,
        comment: "A performance note. The argument lists statuses of data."
      )
    }
    let titles = list(documents)
    return statuses.isEmpty
      ? String(
        localized: "A figure comes from \(titles), which isn’t approved.",
        bundle: .module,
        comment: "A performance note. The argument lists documents."
      )
      : String(
        localized: "A figure comes from data marked \(marks), in \(titles).",
        bundle: .module,
        comment: "A performance note. The arguments list statuses and documents."
      )
  }

  private func name(of status: DataStatus) -> String {
    switch status {
      case .approved:
        String(localized: "approved", bundle: .module, comment: "A status of data.")
      case .advisory:
        String(localized: "advisory", bundle: .module, comment: "A status of data.")
      case .estimated:
        String(localized: "estimated", bundle: .module, comment: "A status of data.")
      case .unverified:
        String(localized: "unverified", bundle: .module, comment: "A status of data.")
      case .upperBound:
        String(localized: "upper limit", bundle: .module, comment: "A status of data.")
      case .lowerBound:
        String(localized: "lower limit", bundle: .module, comment: "A status of data.")
      case .approximate:
        String(localized: "approximate", bundle: .module, comment: "A status of data.")
      case .superseded:
        String(localized: "superseded", bundle: .module, comment: "A status of data.")
    }
  }

  private func assumed(_ assumption: PerformanceNote.Assumption) -> String {
    switch assumption {
      case .pressureAltitudeFromFieldElevation:
        String(
          localized:
            "No altimeter setting was given, so field elevation is used as the pressure altitude.",
          bundle: .module,
          comment: "A performance note."
        )
      case .standardTemperature:
        String(
          localized: "No temperature was given, so the standard temperature is used.",
          bundle: .module,
          comment: "A performance note."
        )
      case .levelRunway:
        String(
          localized: "The runway’s slope is unknown, so it is taken as level.",
          bundle: .module,
          comment: "A performance note."
        )
      case .steadyWind:
        String(
          localized: "No gust was given, so the wind is taken as steady.",
          bundle: .module,
          comment: "A performance note."
        )
      case .undirectedWind:
        String(
          localized:
            "The wind’s direction is unknown, so no headwind or tailwind is counted.",
          bundle: .module,
          comment: "A performance note."
        )
      case .stillAir:
        String(
          localized: "No course or wind speed was given, so the climb is figured in still air.",
          bundle: .module,
          comment: "A performance note."
        )
    }
  }
}

// MARK: - Figures

extension Message {
  private func textOfFigure(_ kind: PerformanceNote.Kind) -> String {
    switch kind {
      case let .runwayConditionNotApplied(contamination, _, isFactored):
        return dryRunway(notFor: name(of: contamination), isFactored: isFactored)
      case .runwayConditionShorterThanDry(let quantity):
        let value = text(quantity)
        return String(
          localized:
            "The manual’s length for this runway, \(value), is shorter than dry. The dry one is shown.",
          bundle: .module,
          comment: "A performance note. The argument is a length."
        )
      case .runwayConditionUnchanged:
        return String(
          localized: "The manual gives the same length for this runway as for a dry one.",
          bundle: .module,
          comment: "A performance note."
        )
      case let .runwayConditionLengthSubstituted(principal, shown):
        return String(
          localized: "“\(shown.rawValue)” is shown in place of “\(principal.rawValue)”.",
          bundle: .module,
          comment: "A performance note. The arguments are names of lengths."
        )
      case .VREFAdditiveNotApplied(let added):
        let additive = MeasurementText.text(added, in: units.speed)
        return String(
          localized:
            "No reference speed, so landing lengths aren’t lengthened for the \(additive) added.",
          bundle: .module,
          comment: "A performance note. The argument is a speed."
        )
      case .VREFAdditiveApproximate:
        return String(
          localized:
            "Landing lengths are lengthened for the VREF additive by approximation (AC 91-79B).",
          bundle: .module,
          comment: "A performance note."
        )
      case .rwyCCSafetyFactorNotApplied:
        return String(
          localized:
            "Lengths for a runway condition code already carry a margin, so no safety factor is applied.",
          bundle: .module,
          comment: "A performance note."
        )
      default:
        preconditionFailure("\(kind) isn't about a figure")
    }
  }

  private func dryRunway(notFor condition: String, isFactored: Bool) -> String {
    isFactored
      ? String(
        localized:
          "Figures are for a dry runway, not \(condition), with your safety factor applied.",
        bundle: .module,
        comment: "A performance note. The argument is what is on the runway."
      )
      : String(
        localized:
          "Figures are for a dry runway, not \(condition). Apply your own factor for it.",
        bundle: .module,
        comment: "A performance note. The argument is what is on the runway."
      )
  }

  private func name(of condition: Contamination) -> String {
    switch condition {
      case .wetRunway:
        String(localized: "wet", bundle: .module, comment: "What is on a runway.")
      case .waterOrSlush:
        String(localized: "water or slush", bundle: .module, comment: "What is on a runway.")
      case .slushOrWetSnow:
        String(localized: "slush or wet snow", bundle: .module, comment: "What is on a runway.")
      case .drySnow:
        String(localized: "dry snow", bundle: .module, comment: "What is on a runway.")
      case .compactSnow:
        String(localized: "compacted snow", bundle: .module, comment: "What is on a runway.")
      case .rwyCC(let code):
        String(
          localized: "condition code \(String(code))",
          bundle: .module,
          comment: "What is on a runway. The argument is a runway condition code."
        )
    }
  }
}

// MARK: - Limits and the runway

extension Message {
  private func textOfRunway(_ kind: PerformanceNote.Kind) -> String {
    switch kind {
      case .limitExceeded(let exceedance):
        return text(of: exceedance)
      case let .crosswindAboveDemonstrated(across, strongest):
        let (crosswind, demonstrated) = apart(across, strongest, in: units.speed)
        return String(
          localized:
            "Crosswind of \(crosswind) is above the \(demonstrated) demonstrated. This isn’t an operating limit.",
          bundle: .module,
          comment: "A performance note. The arguments are the crosswind and the one demonstrated."
        )
      case let .limitNotChecked(name, reason), let .goAroundNotChecked(name, reason, _):
        return String(
          localized: "“\(name)” couldn’t be checked. \(reason)",
          bundle: .module,
          comment: "A performance note. The arguments are a limit’s name and why."
        )
      case let .lengthExceedsAvailable(length, needed, offered):
        let (required, available) = apart(needed, offered, in: units.length)
        return exceeding(length, required, available)
      case let .weightAboveLimitWeight(identity, flown, allowed):
        let (weight, limit) = apart(flown, allowed, in: units.weight)
        return String(
          localized: "Weight of \(weight) exceeds the \(limit) of “\(identity.rawValue)”.",
          bundle: .module,
          comment: "A performance note. The arguments are a weight, its limit and the limit’s name."
        )
      case .runwayNotChecked:
        return String(
          localized: "There is no length to compare with the runway.",
          bundle: .module,
          comment: "A performance note."
        )
      case .obstacleNotChecked(.takeoffLength):
        return String(
          localized:
            "The climb over the obstacle couldn’t be checked: there is no takeoff length to measure it from.",
          bundle: .module,
          comment: "A performance note."
        )
      case .obstacleNotChecked(.screenHeight):
        return String(
          localized:
            "The climb over the obstacle couldn’t be checked: the manual doesn’t say what height the takeoff length clears.",
          bundle: .module,
          comment: "A performance note."
        )
      case .obstacleWithinTakeoffDistance(let tall):
        let height = MeasurementText.text(tall, in: units.height)
        return String(
          localized: "An obstacle \(height) tall stands within the takeoff distance.",
          bundle: .module,
          comment: "A performance note. The argument is the obstacle’s height above the runway."
        )
      case let .insufficientClimbGradient(required, available):
        return climbGradient(required, available)
      case .doesNotMeetGoAroundGradient:
        return String(
          localized: "Go-around climb gradient requirement is not met.",
          bundle: .module,
          comment: "A performance note."
        )
      default:
        preconditionFailure("\(kind) isn't about the runway")
    }
  }

  private func exceeding(
    _ length: PerformanceNote.ComparedLength,
    _ required: String,
    _ available: String
  ) -> String {
    switch length {
      case .takeoffRun:
        String(
          localized: "Takeoff run of \(required) exceeds the available \(available).",
          bundle: .module,
          comment: "A performance note. The arguments are the required and available distances."
        )
      case .takeoffDistance:
        String(
          localized: "Takeoff distance of \(required) exceeds the available \(available).",
          bundle: .module,
          comment: "A performance note. The arguments are the required and available distances."
        )
      case .takeoffFieldLength:
        String(
          localized: "Takeoff field length of \(required) exceeds the available \(available).",
          bundle: .module,
          comment: "A performance note. The arguments are the required and available distances."
        )
      case .accelerateStopDistance:
        String(
          localized: "Accelerate-stop distance of \(required) exceeds the available \(available).",
          bundle: .module,
          comment: "A performance note. The arguments are the required and available distances."
        )
      case .landingRun:
        String(
          localized: "Landing run of \(required) exceeds the available \(available).",
          bundle: .module,
          comment: "A performance note. The arguments are the required and available distances."
        )
      case .landingFieldLength:
        String(
          localized: "Landing field length of \(required) exceeds the available \(available).",
          bundle: .module,
          comment: "A performance note. The arguments are the required and available distances."
        )
      case .landingDistance:
        String(
          localized: "Landing distance of \(required) exceeds the available \(available).",
          bundle: .module,
          comment: "A performance note. The arguments are the required and available distances."
        )
    }
  }

  private func levelRunwayLength(_ slope: Measurement<UnitSlope>, isAdverse: Bool) -> String {
    let steepness = abs(slope.converted(to: .ratio).value)
      .formatted(.percent.precision(.significantDigits(1...2)))
    let isUphill = slope.value > 0
    return switch (isAdverse, isUphill) {
      case (true, true):
        String(
          localized:
            "This length is for a level runway. There is no correction for the \(steepness) uphill slope, so expect the real one to be longer.",
          bundle: .module,
          comment: "A performance note. The argument is how steep the runway is."
        )
      case (true, false):
        String(
          localized:
            "This length is for a level runway. There is no correction for the \(steepness) downhill slope, so expect the real one to be longer.",
          bundle: .module,
          comment: "A performance note. The argument is how steep the runway is."
        )
      case (false, true):
        String(
          localized:
            "This length is for a level runway. It takes no credit for the \(steepness) uphill slope.",
          bundle: .module,
          comment: "A performance note. The argument is how steep the runway is."
        )
      case (false, false):
        String(
          localized:
            "This length is for a level runway. It takes no credit for the \(steepness) downhill slope.",
          bundle: .module,
          comment: "A performance note. The argument is how steep the runway is."
        )
    }
  }

  private func climbGradient(
    _ required: Measurement<UnitSlope>,
    _ available: Measurement<UnitSlope>?
  ) -> String {
    guard let available else {
      let needed = MeasurementText.text(required, in: .feetPerNauticalMile)
      return String(
        localized: "There is no climb gradient to compare with the \(needed) needed.",
        bundle: .module,
        comment: "A performance note. The argument is the gradient required."
      )
    }
    let (given, needed) = apart(available, required, in: .feetPerNauticalMile)
    return String(
      localized:
        "The takeoff climb gradient of \(given) is below the \(needed) needed to clear the obstacle.",
      bundle: .module,
      comment: "A performance note. The arguments are the climb gradient and the gradient required."
    )
  }

  private func text(of exceedance: LimitExceedance) -> String {
    switch exceedance.excess {
      case let .value(number, bound, symbol, side, _):
        let unit = PackageUnit(rawValue: symbol)
        let (value, limit) = apart(
          .init(value: number, unit: unit),
          .init(value: bound, unit: unit),
          of: exceedance.variable
        )
        guard number != bound else {
          return String(
            localized:
              "“\(exceedance.variable)” of \(value) isn’t within “\(exceedance.name)”, which excludes the limit itself.",
            bundle: .module,
            comment: "A performance note: a quantity, its value and the limit’s name."
          )
        }
        return side == .minimum
          ? String(
            localized:
              "“\(exceedance.variable)” of \(value) is below the \(limit) of “\(exceedance.name)”.",
            bundle: .module,
            comment: "A performance note: a quantity, its value, the limit and the limit’s name."
          )
          : String(
            localized:
              "“\(exceedance.variable)” of \(value) exceeds the \(limit) of “\(exceedance.name)”.",
            bundle: .module,
            comment: "A performance note: a quantity, its value, the limit and the limit’s name."
          )
      case let .selection(picked, permitted):
        let chosen = list(picked)
        let allowed = list(permitted)
        return String(
          localized:
            "“\(exceedance.name)” allows \(allowed) for “\(exceedance.variable)”, not \(chosen).",
          bundle: .module,
          comment: "A performance note: a limit’s name, what it allows, its axis and the choice."
        )
      case .undetermined(_, let reason):
        return String(
          localized: "“\(exceedance.name)” couldn’t be checked. \(reason)",
          bundle: .module,
          comment: "A performance note. The arguments are a limit’s name and why."
        )
    }
  }
}

// MARK: - Values

extension Message {
  private func list(_ items: [String]) -> String { items.joined(separator: ", ") }

  /// Two quantities that differ, written with as many decimals as tell them apart: in a unit, or in
  /// the units they are compared in where that one can't.
  private func apart<UnitType: Dimension>(
    _ value: Measurement<UnitType>,
    _ limit: Measurement<UnitType>,
    in unit: UnitType
  ) -> (value: String, limit: String) {
    let write = { (unit: UnitType) in
      { (extraDecimals: Int) in
        (
          MeasurementText.text(value, in: unit, decimals: extraDecimals),
          MeasurementText.text(limit, in: unit, decimals: extraDecimals)
        )
      }
    }
    return apart(write(unit), write(value.unit), write(UnitType.baseUnit()))
  }

  /// Two numbers of a variable that differ, written as the measurements are.
  private func apart(
    _ value: PerformanceNote.Quantity,
    _ limit: PerformanceNote.Quantity,
    of variable: String
  ) -> (value: String, limit: String) {
    apart(
      {
        (
          text(value, of: variable, extraDecimals: $0),
          text(limit, of: variable, extraDecimals: $0)
        )
      },
      { (text(value, extraDecimals: $0), text(limit, extraDecimals: $0)) }
    )
  }

  /// The first two texts that differ, each writer asked for ever more decimals, or the first ones
  /// where none do.
  private func apart(_ writers: ((_ extraDecimals: Int) -> (String, String))...)
    -> (value: String, limit: String)
  {
    let texts = writers.lazy.flatMap { write in
      (0...Self.mostExtraDecimals).lazy.map { write($0) }
    }
    return texts.first { $0 != $1 } ?? writers[0](0)
  }

  /// A number of a variable, in the units asked for where the variable has one among them.
  private func text(
    _ quantity: PerformanceNote.Quantity,
    of variable: String,
    extraDecimals: Int
  ) -> String {
    let converted: String? =
      switch Variable(rawValue: variable) {
        case .weight, .takeoffWeight, .rampWeight, .zeroFuelWeight:
          text(quantity, as: units.weight, extraDecimals)
        case .fuel: text(quantity, as: units.fuel, extraDecimals)
        case .altitude, .airportElevation: text(quantity, as: units.height, extraDecimals)
        case .headwind, .tailwind, .crosswind, .windSpeed:
          text(quantity, as: units.speed, extraDecimals)
        case .temperature: text(quantity, as: units.temperature, extraDecimals)
        default: nil
      }
    return converted ?? text(quantity, extraDecimals: extraDecimals)
  }

  private func text<UnitType: Dimension>(
    _ quantity: PerformanceNote.Quantity,
    as unit: UnitType,
    _ decimals: Int
  ) -> String? {
    guard let given = quantity.unit?.dimension as? UnitType else { return nil }
    return MeasurementText.text(
      Measurement(value: quantity.value, unit: given),
      in: unit,
      decimals: decimals
    )
  }

  /// A number in its package unit, or in the unit of a symbol, with at least two decimals allowed.
  private func text(
    _ quantity: PerformanceNote.Quantity,
    symbol: String? = nil,
    extraDecimals: Int = 0
  ) -> String {
    let decimals = 0...(2 + extraDecimals)
    let number = quantity.value.formatted(.number.precision(.fractionLength(decimals)))
    guard let symbol = symbol ?? quantity.unit?.symbol else {
      return number
    }
    return "\(number) \(symbol)"
  }
}
