import Foundation
import MeasurementKit

/// What a field's notes are raised from.
protocol ReportedFigure {
  var field: ReportField { get }
  var identity: Identity { get }
  var figures: [Figure] { get }
  var number: Value<Double> { get }
  var statuses: Set<DataStatus> { get }
  var policies: [PolicyStep] { get }
  var runwayCondition: [Figure.RunwayConditionWarning] { get }
  var assumedDepth: Measurement<Dimension>? { get }
  var assumedRunwayValue: AssumedRunwayValue? { get }
  var assumedScreen: Measurement<UnitLength>? { get }
  var noClimb: PerformanceNote.NoClimb? { get }
  var isStillAir: Bool { get }
  var uncorrectedSlope: (slope: Measurement<UnitSlope>, isAdverse: Bool)? { get }
  var windRefusal: PerformanceNote.WindDirectionAlong? { get }
  var noConditionLength: (Contamination, PerformanceNote.NoConditionLength)? { get }
  var carriesOwnMargin: Bool { get }
  var lacksSpeedForAdditive: Bool { get }
}

extension ReportFigure: ReportedFigure {}

extension ReportedFigure {
  /// Whether any figure the field rests on has a value.
  var hasFigure: Bool { figures.contains { $0.refusal == nil } }

  /// Whether the field is a length or a weight.
  private var isOfSize: Bool {
    switch field {
      case .takeoffRun, .takeoffDistance, .takeoffFieldLength, .accelerateStopDistance,
        .accelerateGoDistance, .landingRun, .landingDistance, .landingFieldLength, .limitWeights,
        .otherLengths:
        true
      default: false
    }
  }

  private var conditionKinds: [PerformanceNote.Kind] {
    var kinds = runwayCondition.map(kind(of:))
    if isOfSize, let principal = field.identity, principal != identity, number.nominal != nil {
      kinds.append(.runwayConditionLengthSubstituted(principal: principal, shown: identity))
    }
    if let assumedDepth { kinds.append(.assumedDepth(assumedDepth)) }
    if let assumedRunwayValue { kinds.append(.assumedRunwayValue(assumedRunwayValue)) }
    return kinds
  }

  /// The inputs tables and equations were read short of.
  private var heldInputs: [HeldInput] {
    figures.flatMap { figure in
      figure.held + figure.equations.sorted { $0.key < $1.key }.flatMap(\.value.clamped)
    }
  }

  /// Whether a correction was used beyond its published data, or an equation where its table is blank.
  private var isBeyondCorrectionData: Bool {
    figures.contains { figure in
      !figure.extrapolatedCorrections.isEmpty || !figure.clampedCorrections.isEmpty
        || figure.equations.values.contains(where: \.atBlankCell)
    }
  }

  private var limitKinds: [PerformanceNote.Kind] {
    figures.flatMap(\.exceeded).map { exceedance in
      switch exceedance.excess {
        case .value, .selection: .limitExceeded(exceedance)
        case .undetermined(_, let reason):
          .limitNotChecked(name: exceedance.name, reason: reason)
      }
    }
  }

  /// Everything to say beside the field that its figures say by themselves. Questions are asked by
  /// the report.
  func notes(of package: PerformancePackage, policies operatorPolicies: PerformancePolicies)
    -> [PerformanceNote]
  {
    var kinds = refusalKinds(of: package) + conditionKinds + dataKinds(of: package) + limitKinds
    kinds += policyKinds(operatorPolicies)
    return kinds.map { PerformanceNote($0, [field]) }
  }

  private func kind(of refusal: Refusal, in package: PerformancePackage) -> PerformanceNote.Kind? {
    switch refusal.kind {
      case .outsideEnvelope(let side):
        .offscale(
          side == .below ? .low : .high,
          inputs: [refusal.outsideInput].compactMap(\.self).map(package.offscaleInput),
          isExtrapolated: false
        )
      case .choiceRequired: nil
      case .noData, .limit, .unknownSelection, .contradictorySelection, .unsupportedSelection,
        .unextractedSelection, .ineffectiveSelection, .unselected, .ambiguousSelection, .invalid,
        .invalidPackage:
        refusal.missingInput.map { .missingInput(Variable(rawValue: $0)) }
          ?? .noFigure(refusal.kind, message: refusal.message)
    }
  }

  private func kind(of warning: Figure.RunwayConditionWarning) -> PerformanceNote.Kind {
    switch warning {
      case .runwayConditionNotApplied(let condition):
        .runwayConditionNotApplied(
          condition,
          isOfSize: isOfSize,
          isFactored: policies.contains { $0.kind == .safetyFactor }
        )
      case .runwayConditionShorterThanDry(let value):
        .runwayConditionShorterThanDry(
          conditionValue: .init(value: value, unit: figures.lazy.compactMap(\.unit).first)
        )
      case .runwayConditionUnchanged: .runwayConditionUnchanged
    }
  }

  /// Why the field has no value.
  private func refusalKinds(of package: PerformancePackage) -> [PerformanceNote.Kind] {
    guard number.nominal == nil else { return [] }
    if let (condition, reason) = noConditionLength {
      return [.noLengthForCondition(condition, reason)]
    }
    if let windRefusal { return [.noFigureInWind(windRefusal)] }
    if let noClimb { return [.noClimb(noClimb)] }
    return figures.compactMap(\.refusal).compactMap { kind(of: $0, in: package) }
  }

  /// The inputs equations were read beyond the printed values of, by side.
  private func extrapolationKinds(of package: PerformancePackage) -> [PerformanceNote.Kind] {
    let read = figures.flatMap { $0.equations.values.flatMap(\.readBeyond) }
    let beyond = read.uniqued().sorted {
      ($0.variable, $0.value, $0.nearest, $0.given ?? $0.value)
        < ($1.variable, $1.value, $1.nearest, $1.given ?? $1.value)
    }
    return [(Refusal.Side.above, PerformanceNote.Offscale.high), (.below, .low)]
      .compactMap { side, direction in
        let onSide = beyond.filter { $0.side == side }
        guard !onSide.isEmpty else { return nil }
        let inputs = onSide.filter { package.isInput($0.variable) }.map(package.offscaleInput)
        return .offscale(direction, inputs: inputs, isExtrapolated: true)
      }
  }

  private func dataKinds(of package: PerformancePackage) -> [PerformanceNote.Kind] {
    var kinds = extrapolationKinds(of: package)
    let held = heldInputs
    let named = held.filter { package.isInput($0.variable.rawValue) }
    kinds += named.map(package.inputHeld)
    // A held value the package computes has no name to give the reader.
    if named.count < held.count { kinds.append(.computedValueHeld) }
    if isBeyondCorrectionData { kinds.append(.correctionBeyondData) }
    let bounds: Set<DataStatus> = [.upperBound, .lowerBound]
    let marks = statuses.subtracting(bounds.union([.approved]))
    let documents = figures.flatMap(\.unapprovedDocuments).map(\.title).uniqued()
    if !marks.isEmpty || !documents.isEmpty {
      kinds.append(.dataNotApproved(marks, documents: documents))
    }
    let bounded = statuses.intersection(bounds).sorted { $0.rawValue < $1.rawValue }
    kinds += bounded.map { .valueIsBound($0) }
    if policies.contains(where: { $0.kind == .gradientFromRate }) {
      kinds.append(.gradientFromRate)
    }
    return kinds
  }

  private func policyKinds(_ operatorPolicies: PerformancePolicies) -> [PerformanceNote.Kind] {
    var kinds = [PerformanceNote.Kind]()
    if isStillAir { kinds.append(.stillAirLength) }
    if let (slope, isAdverse) = uncorrectedSlope, number.nominal != nil {
      kinds.append(.levelRunwayLength(slope: slope, isAdverse: isAdverse))
    }
    if let assumedScreen, hasFigure { kinds.append(.screenHeightAssumed(assumedScreen)) }
    if carriesOwnMargin && operatorPolicies.hasSafetyFactor {
      kinds.append(.rwyCCSafetyFactorNotApplied)
    }
    if isOfSize && policies.contains(where: { $0.kind == .VREFAdditive }) {
      kinds.append(.VREFAdditiveApproximate)
    }
    if lacksSpeedForAdditive {
      kinds.append(.VREFAdditiveNotApplied(operatorPolicies.VREFAdditive))
    }
    return kinds
  }
}

extension PerformancePackage {
  fileprivate func offscaleInput(_ input: Refusal.OutsideInput) -> PerformanceNote.OffscaleInput {
    let variable = Variable(rawValue: input.variable)
    let unit = unit(of: variable)
    return .init(
      variable: variable,
      value: .init(value: input.value, unit: unit),
      nearest: .init(value: input.nearest, unit: unit),
      given: input.given.map { .init(value: $0, unit: unit) }
    )
  }

  fileprivate func inputHeld(_ held: HeldInput) -> PerformanceNote.Kind {
    let unit = unit(of: held.variable)
    return .inputHeld(
      held.variable,
      value: .init(value: held.value, unit: unit),
      heldAt: .init(value: held.heldAt, unit: unit),
      given: held.given.map { .init(value: $0, unit: unit) }
    )
  }
}

extension PerformancePolicies {
  fileprivate var hasSafetyFactor: Bool {
    safetyFactorDry != 1 || safetyFactorContaminated != 1
  }
}
