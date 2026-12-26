import Foundation
import MeasurementKit

@testable import AircraftPerformance

/// What a report's figures say that none of its notes does.
struct NoteCoverage {
  let notes: [PerformanceNote]
  let package: PerformancePackage

  /// Each warning, exceedance and depth of a field's figures without a note about the field, and a
  /// field without a value that no note explains.
  func missing(from figures: [any ReportedFigure]) -> [String] {
    figures.flatMap(missing(from:))
  }

  /// Each field a note says a runway value was assumed for, none of whose figures carries it. A
  /// yes-or-no answer isn't among the figures.
  func unfounded(by figures: [any ReportedFigure]) -> [String] {
    notes.flatMap { note -> [String] in
      guard case .assumedRunwayValue(let said) = note.kind else { return [] }
      return note.fields.subtracting([.meetsGoAroundClimbGradient])
        .filter { field in
          !figures.contains { $0.field == field && $0.assumedRunwayValue == said }
        }
        .map { "\($0.rawValue) noted as \(said.label)" }
    }
  }

  private func missing(from figure: any ReportedFigure) -> [String] {
    let said = notes.filter { $0.fields.contains(figure.field) }
    var missing = [String]()
    let expect = { (what: String, isSaid: (PerformanceNote.Kind) -> Bool) in
      if !said.contains(where: { isSaid($0.kind) }) { missing.append("\(figure.identity) \(what)") }
    }
    for warning in figure.runwayCondition {
      expect("\(warning)") { $0.says(warning) }
    }
    for exceedance in figure.figures.flatMap(\.exceeded) {
      expect("beyond \(exceedance.name)") { $0.says(exceedance) }
    }
    if figure.assumedDepth != nil {
      expect("assumed depth") { if case .assumedDepth = $0 { true } else { false } }
    }
    if figure.assumedRunwayValue != nil {
      expect("assumed runway value") { if case .assumedRunwayValue = $0 { true } else { false } }
    }
    let clamped = figure.figures.flatMap { $0.equations.values.flatMap(\.clamped) }
    for held in figure.figures.flatMap(\.held) + clamped {
      expect("\(held.variable) read at \(held.heldAt)") {
        package.isInput(held.variable.rawValue) ? $0.says(held) : $0 == .computedValueHeld
      }
    }
    for beyond in figure.figures.flatMap({ $0.equations.values.flatMap(\.readBeyond) }) {
      expect("\(beyond.variable) beyond \(beyond.nearest)") {
        $0.says(beyond, isExtrapolated: true)
      }
    }
    for refused in figure.refusedInputs {
      expect("\(refused.variable) refused beyond \(refused.nearest)") {
        $0.says(refused, isExtrapolated: false)
      }
    }
    if figure.isStillAir {
      expect("still air") { $0 == .stillAirLength }
    }
    if let (slope, isAdverse) = figure.uncorrectedSlope, figure.number.nominal != nil {
      expect("level runway") { $0 == .levelRunwayLength(slope: slope, isAdverse: isAdverse) }
    }
    if let (condition, reason) = figure.noConditionLength {
      expect("no length for the condition") { $0 == .noLengthForCondition(condition, reason) }
    }
    if let reason = figure.noClimb {
      expect("no climb") { $0 == .noClimb(reason) }
    }
    if figure.number.nominal == nil && figure.figures.contains(where: { $0.refusal != nil }) {
      expect("no value") { $0.explainsNoValue }
    }
    return missing
  }
}

extension [PerformanceNote] {
  /// Each question without a note asking it.
  func unasked(_ questions: [ChoiceQuestion]) -> [String] {
    questions.compactMap { question in
      let asked = contains { note in
        if case .choiceRequired(question.axis, _, _) = note.kind { return true }
        return false
      }
      return asked ? nil : "\(question.axis) asked without a note"
    }
  }
}

extension PerformanceNote.Kind {
  fileprivate var explainsNoValue: Bool {
    switch self {
      case .choiceRequired, .missingInput, .noFigureInWind, .noLengthForCondition, .noFigure,
        .offscale:
        true
      default: false
    }
  }

  fileprivate func says(_ warning: Figure.RunwayConditionWarning) -> Bool {
    switch (warning, self) {
      case (.runwayConditionNotApplied(let condition), .runwayConditionNotApplied(let said, _, _)):
        condition == said
      case (.runwayConditionShorterThanDry, .runwayConditionShorterThanDry),
        (.runwayConditionUnchanged, .runwayConditionUnchanged):
        true
      default: false
    }
  }

  fileprivate func says(_ held: HeldInput) -> Bool {
    guard case let .inputHeld(variable, value, heldAt, given) = self else { return false }
    return variable == held.variable && value.value == held.value && heldAt.value == held.heldAt
      && given?.value == held.given
  }

  fileprivate func says(_ input: Refusal.OutsideInput, isExtrapolated: Bool) -> Bool {
    guard case .offscale(_, let inputs, isExtrapolated) = self else { return false }
    return inputs.contains { said in
      said.variable.rawValue == input.variable && said.value.value == input.value
        && said.nearest.value == input.nearest && said.given?.value == input.given
    }
  }

  fileprivate func says(_ exceedance: LimitExceedance) -> Bool {
    switch self {
      case .limitExceeded(let said): said == exceedance
      case .limitNotChecked(let name, _): name == exceedance.name
      default: false
    }
  }
}

extension ReportedFigure {
  /// The inputs a field without a value was refused for, where nothing else says why it has none.
  fileprivate var refusedInputs: [Refusal.OutsideInput] {
    guard number.nominal == nil, noConditionLength == nil, windRefusal == nil, noClimb == nil else {
      return []
    }
    return figures.compactMap(\.refusal?.outsideInput)
  }
}

extension TakeoffResults {
  var everyFigure: [any ReportedFigure] {
    [
      takeoffRun, takeoffDistance, takeoffFieldLength, accelerateStopDistance,
      accelerateGoDistance, takeoffClimbGradient, takeoffClimbRate
    ] as [any ReportedFigure]
      + otherLengths as [any ReportedFigure] + speeds as [any ReportedFigure]
      + limitWeights.map(\.figure) as [any ReportedFigure]
  }
}

extension LandingResults {
  var everyFigure: [any ReportedFigure] {
    [
      Vref, approachSpeed, landingRun, landingDistance, landingFieldLength, goAroundClimbGradient,
      goAroundClimbRate
    ] as [any ReportedFigure]
      + otherLengths as [any ReportedFigure] + speeds as [any ReportedFigure]
      + limitWeights.map(\.figure) as [any ReportedFigure]
  }
}
