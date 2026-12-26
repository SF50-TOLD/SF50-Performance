public import Foundation
import MeasurementKit

/// One field of a report: what the package gives, what the operator's policies make of it, and
/// everything that must be said beside it.
public struct ReportFigure<UnitType: Dimension>: Sendable {
  /// The field.
  public let field: ReportField

  /// The identity shown: the field's own, or the condition's length that took its place.
  public private(set) var identity: Identity

  /// The package's figure before policies; nil where the aircraft doesn't define the field, and for
  /// a derived gradient.
  public private(set) var figure: Figure?

  /// Every other figure the value or its marks rest on.
  public private(set) var supporting: [Figure]

  /// What the policies did, in order.
  public private(set) var policies: [PolicyStep] = []

  /// The value shown, in the unit ``unit``.
  private(set) var number: Value<Double>

  private(set) var unit: UnitType?

  /// The height the figure was read for in place of one nothing gives, for a table that takes its
  /// screen as an input.
  var assumedScreen: Measurement<UnitLength>?

  /// The wind along the runway that the field has no figure in, where it has one in still air.
  var windRefusal: PerformanceNote.WindDirectionAlong?

  /// Why the field has no length for the runway's condition, though it may have a dry one.
  private(set) var noConditionLength: (Contamination, PerformanceNote.NoConditionLength)?

  /// Why the figure isn't one of a climb between two levels, whose value is then not shown.
  private(set) var noClimb: PerformanceNote.NoClimb?

  /// Whether the figure is the one for still air, in a headwind the package gives none for.
  var isStillAir = false

  /// Whether the figure is the one for a level runway, on a slope the package gives none for.
  var isLevelRunway = false

  /// The runway's slope, where the figure doesn't take it into account, and whether it lengthens
  /// the distance.
  var uncorrectedSlope: (slope: Measurement<UnitSlope>, isAdverse: Bool)?

  /// Whether the length takes no safety factor because it was read with a runway condition code.
  var carriesOwnMargin = false

  /// Whether a speed is flown above the reference speed that the length isn't lengthened for.
  var lacksSpeedForAdditive = false

  private var context = ReportContext()

  /// The value shown, after policies, in the package's unit.
  public var value: Value<Measurement<UnitType>> {
    number.map { value, uncertainty in
      let unit = unit.numbersUnit
      return (
        Measurement(value: value, unit: unit),
        uncertainty.map { Measurement(value: $0, unit: unit) }
      )
    }
  }

  /// The figure and those supporting it.
  public var figures: [Figure] { (figure.map { [$0] } ?? []) + supporting }

  /// Every status of the figures, with ``DataStatus/estimated`` for a derived gradient.
  public var statuses: Set<DataStatus> {
    figures.reduce(into: isDerived ? [.estimated] : []) { $0.formUnion($1.statuses) }
  }

  /// The least reliable of ``statuses``, ignoring bounds; nil without a value.
  public var worstStatus: DataStatus? {
    guard number.nominal != nil else { return nil }
    return Figure.worst(of: statuses)
  }

  /// The warnings of the figures about their runway condition, without repeats.
  public var runwayCondition: [Figure.RunwayConditionWarning] {
    figures.compactMap(\.runwayCondition).uniqued()
  }

  /// The depth of contaminant assumed for the figures, if one was.
  public var assumedDepth: Measurement<Dimension>? {
    figures.lazy.compactMap(\.assumedDepth).first
  }

  /// The value taken for the figures' runway condition code, if one was.
  public var assumedRunwayValue: AssumedRunwayValue? {
    figures.lazy.compactMap(\.assumedRunwayValue).first
  }

  /// The operating limits the figures were computed beyond, or couldn't be checked against.
  public var exceeded: [LimitExceedance] { figures.flatMap(\.exceeded).uniqued() }

  /// The inputs a table was read at its edge for.
  public var held: [HeldInput] { figures.flatMap(\.held).uniqued() }

  /// Whether a figure was read or corrected beyond the data the package prints.
  public var isOutsideData: Bool { figures.contains(where: \.isOutsideData) }

  /// The choice the field waits for, if any.
  public var question: ChoiceQuestion? {
    figures.lazy.compactMap { context.question(asked: $0.refusal, of: field) }.first
  }

  /// How the value was arrived at; nil without a value, or without a figure to break down.
  public var breakdown: Breakdown? {
    guard let value = number.nominal, !figures.isEmpty else { return nil }
    return Breakdown(
      of: identity,
      figure: figure,
      operands: isDerived ? supporting : [],
      policies: policies,
      value: value,
      unit: figure?.unit ?? context.derivedUnit,
      context: context
    )
  }

  private var isDerived: Bool { policies.contains { $0.kind == .gradientFromRate } }

  /// A field's value without a package's figure, as a preview or a test shows one.
  ///
  /// It has no statuses, warnings, question or breakdown.
  ///
  /// - Parameters:
  ///   - field: The field.
  ///   - identity: The identity shown.
  ///   - value: The value.
  public init(field: ReportField, identity: Identity, value: Value<Measurement<UnitType>>) {
    self.field = field
    self.identity = identity
    figure = nil
    supporting = []
    unit = value.nominalOrClamped?.unit
    number = value.map { ($0.value, $1?.converted(to: $0.unit).value) }
  }

  /// A package's figure as a field shows it before policies. An infinite value is none.
  init(
    field: ReportField,
    identity: Identity,
    figure: Figure?,
    uncertainty: Double? = 0,
    context: ReportContext
  ) {
    self.field = field
    self.identity = identity
    self.figure = figure
    supporting = []
    self.context = context
    number = figure.map { Value(figure: $0, uncertainty: uncertainty) } ?? .notAvailable
    unit = figure?.dimension as? UnitType
    if number.nominal != nil && unit == nil { number = .notAvailable }
  }

  /// A figure a calculation gave, with the uncertainty of the equations read for it.
  ///
  /// - Parameter start: The inputs at the segment's start, for a figure between two points.
  init(
    field: ReportField,
    identity: Identity,
    figure: Figure,
    of calculation: Calculation,
    from start: Inputs? = nil,
    context: ReportContext
  ) {
    self.init(
      field: field,
      identity: identity,
      figure: figure,
      uncertainty: calculation.uncertainty(of: figure, from: start),
      context: context
    )
  }

  /// A figure derived from others, in a unit of its own.
  init(
    field: ReportField,
    identity: Identity,
    derived number: Value<Double>,
    unit: UnitType,
    from operands: [Figure],
    context: ReportContext
  ) {
    self.field = field
    self.identity = identity
    figure = nil
    supporting = operands
    self.context = context
    self.number = number
    self.unit = unit
    if let value = number.nominal {
      policies = [PolicyStep(kind: .gradientFromRate, factor: nil, before: value, after: value)]
    }
  }

  /// Changes the value by a policy, where there is one, the uncertainty with it.
  mutating func apply(
    _ kind: PolicyStep.Kind,
    factor: Double?,
    resting operands: [Figure] = [],
    _ change: (Double) -> Double
  ) {
    guard let before = number.nominal else { return }
    let after = change(before)
    number = number.map { _, uncertainty in (after, uncertainty.map { $0 * (factor ?? 1) }) }
    policies.append(PolicyStep(kind: kind, factor: factor, before: before, after: after))
    supporting += operands
  }

  /// Takes the value away, for a figure that isn't one of a climb.
  mutating func withhold(for reason: PerformanceNote.NoClimb) {
    noClimb = reason
    number = .notAvailable
  }

  /// This field without its length, for a runway condition the dry one can't stand in for.
  func refused(_ reason: PerformanceNote.NoConditionLength, on condition: Contamination) -> Self {
    var copy = self
    copy.noConditionLength = (condition, reason)
    copy.figure = figure?.refused(
      by: Refusal(figure?.refusal?.kind ?? .noData, reason.refusalMessage)
    )
    copy.supporting = []
    copy.number = .notAvailable
    copy.isStillAir = false
    copy.isLevelRunway = false
    copy.uncorrectedSlope = nil
    return copy
  }

  /// Puts another identity's figure in the field's place, resting on the field's own.
  func substituting(_ other: Self, resting operands: [Figure]) -> Self {
    var substitute = other
    substitute.supporting = operands
    return substitute
  }

  /// The field with operating limits its figure is beyond, or that couldn't be checked, added.
  func exceeding(_ limits: [LimitExceedance]) -> Self {
    var copy = self
    copy.figure = figure?.exceeding(limits)
    return copy
  }
}

extension Value where T == Double {
  /// The number, without its uncertainty; nil for a value that gives none.
  var nominal: Double? {
    switch self {
      case .value(let value), .valueWithUncertainty(let value, _): value
      case .invalid, .notAvailable, .notAuthorized, .offscaleHigh, .offscaleLow: nil
    }
  }

  /// A package's figure: its value, or why it has none. An infinite value is none, and a value read
  /// by equation has its uncertainty where that is known.
  init(figure: Figure, uncertainty: Double?) {
    switch figure.outcome {
      case .success(let value) where !value.isFinite: self = .notAvailable
      case .success(let value) where figure.reader == .equation:
        self = uncertainty.map { .valueWithUncertainty(value, uncertainty: $0) } ?? .value(value)
      case .success(let value): self = .value(value)
      case .failure(let refusal): self.init(refusal: refusal)
    }
  }

  private init(refusal: Refusal) {
    switch refusal.kind {
      case .outsideEnvelope(.below): self = .offscaleLow(clamped: nil)
      case .outsideEnvelope(.above), .outsideEnvelope(.within): self = .offscaleHigh(clamped: nil)
      case .noData, .unsupportedSelection, .unextractedSelection, .ineffectiveSelection:
        self = .notAvailable
      case .limit, .unknownSelection, .contradictorySelection, .unselected, .choiceRequired,
        .ambiguousSelection, .invalid, .invalidPackage:
        self = .invalid
    }
  }
}

extension PerformanceNote.NoConditionLength {
  /// Why the length has no figure, as a ``Refusal`` says it.
  fileprivate var refusalMessage: String {
    switch self {
      case .notByConditionCode:
        "The package doesn't give this length by that runway condition code on this surface"
      case .prohibited(let limit):
        "The limit \(limit) doesn't allow this runway, and the package gives no length for it"
    }
  }
}

extension Figure {
  /// Whether it was read or corrected beyond the data the package prints.
  var isOutsideData: Bool {
    equations.values.contains(where: \.isOutsideData)
      || !extrapolatedCorrections.isEmpty || !clampedCorrections.isEmpty
  }
}

extension Optional where Wrapped: Dimension {
  /// The unit of a number, which is kept only with one.
  fileprivate var numbersUnit: Wrapped {
    guard let self else { preconditionFailure("A number without a unit") }
    return self
  }
}

/// What one policy did to a value.
public struct PolicyStep: Sendable, Hashable {
  /// Which policy.
  public let kind: Kind

  /// What the value was multiplied by; nil for a derivation and for what is added to a speed.
  public let factor: Double?

  /// The value before the step, in the value's unit.
  public let before: Double

  /// The value after it.
  public let after: Double

  /// The policies.
  public enum Kind: String, Sendable {
    /// A climb gradient derived from the rate of climb, where the package gives no gradient.
    case gradientFromRate = "gradient_from_rate"
    /// ``PerformancePolicies/VREFAdditive``: added to the reference speed, and lengthening a
    /// landing by twice its share of that speed.
    case VREFAdditive = "vref_additive"
    /// ``PerformancePolicies/safetyFactorDry`` or ``PerformancePolicies/safetyFactorContaminated``.
    case safetyFactor = "safety_factor"
  }
}
