public import Foundation

/// One identity evaluated: its value or refusal, and what it was computed from.
public struct Figure: Sendable, Hashable {
  /// The statuses from best to worst, the bounds aside.
  private static let severity: [DataStatus] = [
    .approved, .advisory, .approximate, .estimated, .superseded, .unverified
  ]

  /// What was evaluated.
  public let identity: Identity

  /// The figure, infinite for a limit that sets none, or why the package gives none.
  let outcome: Result<Double, Refusal>

  /// The figure's unit; nil for a refusal, or where the package declares none for it.
  public let unit: PackageUnit?

  /// The unit the figure converts through; nil for a refusal, or where it has none.
  let dimension: Dimension?

  /// The package's result status, exactly as the format defines it. Empty means approved.
  public let statuses: Set<DataStatus>

  /// What gave each status, sorted by what it is declared on.
  public let statusContributions: [StatusContribution]

  /// The reader that computed it.
  public let reader: TableReader

  /// The tables read by equation, by table key.
  public let equations: [String: EquationReading]

  /// A shift of each equation read, a segment's at each of its ends.
  let equationShifts: [EquationShift]

  /// The corrections applied beyond the limits they are published for, by modifier name and the side
  /// of those limits the input lies on.
  public let extrapolatedCorrections: [String: Refusal.Side]

  /// The corrections applied at a published limit, their input lying beyond it on the side that
  /// improves performance, by modifier name and side.
  public let clampedCorrections: [String: Refusal.Side]

  /// The corrections and combinations the value passed through, and those of the values it was
  /// computed from, in order.
  public let contributions: [Contribution]

  /// Inputs a table read at its printed edge because the package holds it there.
  public let held: [HeldInput]

  /// The keys of the tables read.
  public let tables: Set<String>

  /// What the manual says the printed figures of those tables assume, each thing once, as
  /// ``PrintedAssumption`` describes. Show them beside the figure.
  public let assumptions: [PrintedAssumption]

  /// The documents of the tables read, the base first.
  public let documents: [DocumentInfo]

  /// The operating limits the figure was computed beyond, or couldn't be checked against. A dry
  /// figure in place of a runway condition's has those in force on the condition too. Where the
  /// package gives no figure, they are the limits on it that the choices and inputs are beyond.
  public internal(set) var exceeded: [LimitExceedance]

  /// The depth of what covers the runway that the figure was computed for, or its operating limits
  /// checked at, in place of one the caller didn't give; nil where the caller gave it or neither
  /// depends on it. For a figure a limit refuses, it is the depth the figure would have.
  ///
  /// It is assumed only on a runway that is wet or under dry snow, where every correction the figure
  /// and those limits read it for is published for that depth alone. Say so wherever the figure is
  /// shown.
  public internal(set) var assumedDepth: Measurement<Dimension>?

  /// The value taken for the runway condition code the caller gave, where the figure was computed
  /// with it; nil for any other figure. Say so wherever the figure is shown.
  public internal(set) var assumedRunwayValue: AssumedRunwayValue?

  /// The values computed with, or nil where none could be settled.
  public internal(set) var choices: ResolvedChoices?

  /// Conditions the caller chose that this figure doesn't depend on: without them it is the same,
  /// computed from the same tables. An operating limit that reads one doesn't make the figure depend
  /// on it. A runway condition the figure is given without is among them, and so are a contaminant
  /// where only the surface it implies or its depth is read, and a value that gave way to
  /// ``Calculation/runway`` or to a dry runway.
  public internal(set) var unreadChoices: Choices

  /// Inputs the caller gave that nothing in this figure depends on, among them any that only an
  /// operating limit was checked against, and any whose value gave way to ``Calculation/runway``.
  public internal(set) var unreadInputs: Set<Variable>

  /// Axes left unset that a correction left out of this figure names. The figure stands without the
  /// correction, as the manual prints it; ``PerformancePackage/variations(in:)`` describes the axis.
  public let unsetAxes: Set<Axis>

  /// The warning to show beside a figure computed for a runway condition that isn't in it as the
  /// condition asks; nil when there is nothing to warn of.
  public internal(set) var runwayCondition: RunwayConditionWarning?

  /// The figure; nil for a refusal, and where ``isUnlimited``.
  public var value: Double? { number.flatMap(\.limited) }

  /// Whether the figure is a limit, such as a limit weight, and the package sets none here.
  public var isUnlimited: Bool { number?.isInfinite == true }

  /// The figure, infinite for a limit that sets none; nil for a refusal.
  var number: Double? { try? outcome.get() }

  /// Why there is no figure, or nil when there is one.
  public var refusal: Refusal? {
    if case .failure(let refusal) = outcome { return refusal }
    return nil
  }

  /// The figure in its unit; nil without a ``value``, for a unit with no dimension, and for a
  /// percentage that isn't a runway's slope or a climb gradient.
  public var measurement: Measurement<Dimension>? {
    guard let value, let dimension else { return nil }
    return Measurement(value: value, unit: dimension)
  }

  /// The least reliable status, ignoring bounds; ``DataStatus/approved`` when there is none, and nil
  /// for a refusal.
  public var worstStatus: DataStatus? {
    guard number != nil else { return nil }
    return Self.worst(of: statuses)
  }

  /// The documents read that aren't approved.
  public var unapprovedDocuments: [DocumentInfo] {
    documents.filter { $0.status != .approved }
  }

  /// The least reliable of some statuses, ignoring bounds; ``DataStatus/approved`` when there is
  /// none.
  static func worst(of statuses: Set<DataStatus>) -> DataStatus {
    severity.last { statuses.contains($0) } ?? .approved
  }

  /// This figure with a warning about its runway condition.
  func marked(_ warning: RunwayConditionWarning) -> Self {
    var figure = self
    figure.runwayCondition = warning
    return figure
  }

  /// Why a figure doesn't stand for its runway condition as it might be expected to.
  public enum RunwayConditionWarning: Sendable, Hashable {
    /// The figure is for a dry runway: the package gives nothing for this condition, or nothing in the
    /// figure depends on it. Any factor for it is the caller's to apply.
    case runwayConditionNotApplied(Contamination)

    /// The package gives a shorter length for the condition than for the dry runway, so the figure
    /// is the dry one.
    case runwayConditionShorterThanDry(conditionValue: Double)

    /// The length read for the condition is the dry one.
    case runwayConditionUnchanged
  }
}

/// A value taken on a runway axis for a runway condition code, without asking.
public struct AssumedRunwayValue: Sendable, Hashable {
  /// The axis it is on.
  public let axis: Axis

  /// The value.
  public let value: AxisValue

  /// Its name in words, which need not be the manual's.
  public let label: String
}

/// A range or schedule the manual prints as one result.
///
/// Its parts only mean something together: never show one end of a range alone, a value between its
/// ends, or an altitude at which a schedule crosses over.
public struct CompositeFigure: Sendable, Hashable {
  /// The composite.
  public let name: Identity

  /// Its name in words.
  public let label: String

  /// Its parts, or why the package gives none.
  public let outcome: Result<Parts, Refusal>

  /// The figures a composite is made of.
  public enum Parts: Sendable, Hashable {
    /// The result lies between two values.
    case range(low: Figure, high: Figure)

    /// An airspeed flown until a Mach number is reached. A part the manual doesn't print here is nil.
    case schedule(airspeed: Figure?, mach: Figure?)
  }
}

extension Figure {
  /// An identity's figure as the evaluator read it.
  init(
    _ identity: Identity,
    reading: Reading,
    package: PerformancePackage,
    documents: [DocumentInfo],
    assumedDepth: Measurement<Dimension>?,
    choices: ResolvedChoices,
    unreadChoices: Choices,
    unreadInputs: Set<Variable>
  ) {
    let trace = reading.trace
    let unit = reading.unit.map(PackageUnit.init(rawValue:))
    let read = Set(trace.tables.map { String($0.prefix { $0 != "/" }) })
    self.init(
      identity: identity,
      outcome: .success(reading.value),
      unit: unit,
      dimension: unit.flatMap { package.dimension(of: identity.rawValue, in: $0) },
      statuses: reading.statuses,
      statusContributions: reading.contributions.sorted {
        ($0.kind.rawValue, $0.name, $0.status.rawValue)
          < ($1.kind.rawValue, $1.name, $1.status.rawValue)
      },
      reader: reading.reader,
      equations: reading.equations,
      equationShifts: reading.equationShifts,
      extrapolatedCorrections: reading.extrapolatedCorrections,
      clampedCorrections: reading.clampedCorrections,
      contributions: trace.contributions,
      held: trace.held,
      tables: trace.tables,
      assumptions: package.assumptions(among: trace.tables),
      documents: documents.filter { read.contains($0.id) },
      exceeded: reading.exceeded,
      assumedDepth: assumedDepth,
      choices: choices,
      unreadChoices: unreadChoices,
      unreadInputs: unreadInputs,
      unsetAxes: Set(trace.axesUnset.map(Axis.init(rawValue:)))
    )
  }

  /// An identity the package gives no figure for.
  init(
    _ identity: Identity,
    refusal: Refusal,
    exceeded: [LimitExceedance] = [],
    assumedDepth: Measurement<Dimension>? = nil,
    choices: ResolvedChoices?,
    unreadInputs: Set<Variable>
  ) {
    self.init(
      identity: identity,
      outcome: .failure(refusal),
      unit: nil,
      dimension: nil,
      statuses: [],
      statusContributions: [],
      reader: .lookup,
      equations: [:],
      equationShifts: [],
      extrapolatedCorrections: [:],
      clampedCorrections: [:],
      contributions: [],
      held: [],
      tables: [],
      assumptions: [],
      documents: [],
      exceeded: exceeded,
      assumedDepth: assumedDepth,
      choices: choices,
      unreadChoices: [:],
      unreadInputs: unreadInputs,
      unsetAxes: []
    )
  }
}
