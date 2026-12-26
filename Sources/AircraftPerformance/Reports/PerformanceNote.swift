public import Foundation
public import MeasurementKit

/// Something to say beside a report's figures.
public struct PerformanceNote: Sendable, Hashable {
  /// The fields that a report does without, or that ``Kind`` has another note for the want of.
  private static let sideFields: Set<ReportField> = [
    .speeds, .limitWeights, .otherLengths, .meetsGoAroundClimbGradient
  ]

  /// What the note says.
  public let kind: Kind

  /// The fields it is about; empty for a note about the whole report.
  public let fields: Set<ReportField>

  /// A name for the kind of note, which doesn't change between releases.
  public var code: String { kind.code.rawValue }

  /// Whether the note warns of something or only informs.
  public var severity: Severity {
    switch kind {
      case .choiceRequired, .missingInput, .noFigureInWind, .noLengthForCondition, .noClimb,
        .stillAirLength, .runwayConditionShorterThanDry, .assumedDepth, .correctionBeyondData,
        .valueIsBound, .limitExceeded, .crosswindAboveDemonstrated, .limitNotChecked,
        .lengthExceedsAvailable, .weightAboveLimitWeight, .runwayNotChecked, .obstacleNotChecked,
        .obstacleWithinTakeoffDistance, .insufficientClimbGradient, .doesNotMeetGoAroundGradient,
        .VREFAdditiveNotApplied:
        .warning
      case .noFigure:
        fields.isSubset(of: Self.sideFields) ? .info : .warning
      case .goAroundNotChecked(_, _, let isPublished):
        isPublished ? .warning : .info
      case .offscale(let direction, _, let isExtrapolated):
        direction == .high || isExtrapolated ? .warning : .info
      case .runwayConditionNotApplied(_, let isOfSize, _):
        isOfSize ? .warning : .info
      case .levelRunwayLength(_, let isAdverse):
        isAdverse ? .warning : .info
      case .dataNotApproved(let statuses, _):
        statuses.isDisjoint(with: [.unverified, .superseded]) ? .info : .warning
      case .assumed(let assumption):
        assumption == .undirectedWind ? .warning : .info
      case .runwayConditionUnchanged, .runwayConditionLengthSubstituted, .runwayConditionNotShown,
        .assumedRunwayValue, .inputHeld, .computedValueHeld, .configurationNote,
        .VREFAdditiveApproximate, .rwyCCSafetyFactorNotApplied, .gradientFromRate,
        .screenHeightAssumed, .choiceNotUsed,
        .inputNotUsed, .choiceOpen:
        .info
    }
  }

  /// A note about some fields, or about the whole report where there are none.
  public init(kind: Kind, fields: Set<ReportField> = []) {
    self.kind = kind
    self.fields = fields
  }

  init(_ kind: Kind, _ fields: Set<ReportField> = []) { self.init(kind: kind, fields: fields) }

  /// The notes with those of one kind made into one, about all their fields, in the order of
  /// ``Code``.
  static func merged(_ notes: [Self]) -> [Self] {
    var kinds = [Kind]()
    var fields = [Kind: Set<ReportField>]()
    for note in notes {
      if fields[note.kind] == nil { kinds.append(note.kind) }
      fields[note.kind, default: []].formUnion(note.fields)
    }
    return kinds.enumerated()
      .sorted { ($0.element.code.rank, $0.offset) < ($1.element.code.rank, $1.offset) }
      .map { Self($0.element, fields[$0.element] ?? []) }
  }

  /// How much a note matters.
  public enum Severity: String, Sendable {
    /// Something to act on before the flight, or a figure to rely on less.
    case warning
    /// How a figure came about.
    case info
  }

  /// What a note says, with the values it says it of.
  public enum Kind: Sendable, Hashable {
    /// A value must be chosen on an axis, which the package describes by `label`.
    case choiceRequired(axis: Axis, label: String, values: [AxisValue])

    /// A figure needs an input the caller hasn't given.
    case missingInput(Variable)

    /// The package gives a length in still air only, and none in this wind.
    case noFigureInWind(WindDirectionAlong)

    /// The package gives no length for the runway's condition, and the dry one can't stand in for it.
    case noLengthForCondition(Contamination, NoConditionLength)

    /// The length is the one for calm air: the package gives none for this headwind, though it may
    /// for a lighter one.
    case stillAirLength

    /// The length is the one for a level runway: the package corrects none for this slope, positive
    /// uphill. `isAdverse` says the slope lengthens the distance.
    case levelRunwayLength(slope: Measurement<UnitSlope>, isAdverse: Bool)

    /// There is no time, fuel or distance to climb between two altitudes.
    case noClimb(NoClimb)

    /// The package gives no figure.
    case noFigure(Refusal.Kind, message: String)

    /// Inputs lie beyond the values the package prints, on the side given. `isExtrapolated` says an
    /// equation was extrapolated along them; otherwise there is no figure. No inputs are named where
    /// no one input is why there is none, or where only values the package computes lie beyond.
    case offscale(Offscale, inputs: [OffscaleInput], isExtrapolated: Bool)

    /// A figure is the dry runway's. `isOfSize` says it is a length or a weight, and `isFactored`
    /// that the operator's safety factor is in it; any other factor for the condition is the
    /// caller's to apply.
    case runwayConditionNotApplied(Contamination, isOfSize: Bool, isFactored: Bool)

    /// The package gives a shorter length for the condition than for the dry runway, so the figure
    /// is the dry one.
    case runwayConditionShorterThanDry(conditionValue: Quantity)

    /// The length read for the condition is the dry one.
    case runwayConditionUnchanged

    /// The package's length for the condition is shown in place of the principal one.
    case runwayConditionLengthSubstituted(principal: Identity, shown: Identity)

    /// Values the caller gave about the runway aren't in a length.
    case runwayConditionNotShown(axes: [Axis], inputs: [Variable])

    /// A depth of contaminant was assumed.
    case assumedDepth(Measurement<Dimension>)

    /// A value was taken for the runway condition code.
    case assumedRunwayValue(AssumedRunwayValue)

    /// A table was read at its edge for an input the package holds there, or its equation no further
    /// than it describes the table. `given` is the value before the package's corrections made it
    /// `value`, where they changed it.
    case inputHeld(Variable, value: Quantity, heldAt: Quantity, given: Quantity? = nil)

    /// A value the package computes from the inputs was past the values a table or an equation is read
    /// for, and it was read at the nearest of them.
    case computedValueHeld

    /// A correction was used beyond the data printed for it, or an equation where its table is blank.
    case correctionBeyondData

    /// A figure comes from data that isn't approved.
    case dataNotApproved(Set<DataStatus>, documents: [String])

    /// The manual gives a value as a bound on the true one.
    case valueIsBound(DataStatus)

    /// A note the package has for the values chosen.
    case configurationNote(ConfigurationNote)

    /// A figure was computed beyond an operating limit.
    case limitExceeded(LimitExceedance)

    /// The wind across the runway is above the strongest the manual says was demonstrated, which is
    /// no limit.
    case crosswindAboveDemonstrated(
      crosswind: Measurement<UnitSpeed>,
      demonstrated: Measurement<UnitSpeed>
    )

    /// Whether a limit is exceeded isn't known.
    case limitNotChecked(name: String, reason: String)

    /// Whether a go-around meets its required climb gradient isn't known. `isPublished` says the
    /// package answers for the values chosen, and doesn't for the inputs.
    case goAroundNotChecked(name: String, reason: String, isPublished: Bool)

    /// A length is longer than the runway offers.
    case lengthExceedsAvailable(
      ComparedLength,
      required: Measurement<UnitLength>,
      available: Measurement<UnitLength>
    )

    /// The weight is above one the package limits the takeoff or landing to.
    case weightAboveLimitWeight(
      Identity,
      weight: Measurement<UnitMass>,
      limit: Measurement<UnitMass>
    )

    /// There is no length to compare with the runway.
    case runwayNotChecked

    /// Whether the climb clears the obstacle isn't known.
    case obstacleNotChecked(ObstacleUnknown)

    /// The obstacle stands within the takeoff distance, above the screen height.
    case obstacleWithinTakeoffDistance(height: Measurement<UnitLength>)

    /// The climb gradient after takeoff doesn't clear the obstacle; `available` is nil where
    /// the package gives none.
    case insufficientClimbGradient(
      required: Measurement<UnitSlope>,
      available: Measurement<UnitSlope>?
    )

    /// A go-around doesn't meet its required climb gradient.
    case doesNotMeetGoAroundGradient

    /// The landing lengths aren't lengthened for the speed flown above the reference speed, which
    /// the package gives no value of.
    case VREFAdditiveNotApplied(Measurement<UnitSpeed>)

    /// The landing lengths are lengthened by approximation for the speed flown above the reference
    /// speed.
    case VREFAdditiveApproximate

    /// A length read with a runway condition code takes no safety factor.
    case rwyCCSafetyFactorNotApplied

    /// A climb gradient was derived from the rate of climb.
    case gradientFromRate

    /// An input was assumed.
    case assumed(Assumption)

    /// A distance was read for the greatest screen height its tables print.
    case screenHeightAssumed(Measurement<UnitLength>)

    /// A choice the caller made isn't part of a figure.
    case choiceNotUsed(Axis, ChosenValues)

    /// An input the caller gave isn't part of a figure.
    case inputNotUsed(Variable)

    /// A correction was left out because no value is chosen on an axis.
    case choiceOpen(Axis)

    var code: Code {
      switch self {
        case .choiceRequired: .choiceRequired
        case .missingInput: .missingInput
        case .noFigureInWind: .noFigureInWind
        case .noLengthForCondition: .noLengthForCondition
        case .stillAirLength: .stillAirLength
        case .levelRunwayLength: .levelRunwayLength
        case .noClimb: .noClimb
        case .noFigure: .noFigure
        case .offscale(let direction, _, _): direction == .high ? .offscaleHigh : .offscaleLow
        case .runwayConditionNotApplied: .runwayConditionNotApplied
        case .runwayConditionShorterThanDry: .runwayConditionShorterThanDry
        case .runwayConditionUnchanged: .runwayConditionUnchanged
        case .runwayConditionLengthSubstituted: .runwayConditionLengthSubstituted
        case .runwayConditionNotShown: .runwayConditionNotShown
        case .assumedDepth: .assumedDepth
        case .assumedRunwayValue: .assumedRunwayValue
        case .inputHeld: .inputHeld
        case .computedValueHeld: .computedValueHeld
        case .correctionBeyondData: .correctionBeyondData
        case .dataNotApproved: .dataNotApproved
        case .valueIsBound: .valueIsBound
        case .configurationNote: .configurationNote
        case .limitExceeded(let exceedance): Code(of: exceedance)
        case .crosswindAboveDemonstrated: .crosswindExceedsDemonstrated
        case .limitNotChecked, .goAroundNotChecked, .obstacleNotChecked: .limitNotChecked
        case .lengthExceedsAvailable(let length, _, _): Code(exceeded: length)
        case .weightAboveLimitWeight: .weightAboveLimitWeight
        case .runwayNotChecked: .runwayNotChecked
        case .obstacleWithinTakeoffDistance: .obstacleWithinTakeoffDistance
        case .insufficientClimbGradient: .insufficientClimbGradient
        case .doesNotMeetGoAroundGradient: .doesNotMeetGoAroundGradient
        case .VREFAdditiveNotApplied: .VREFAdditiveNotApplied
        case .VREFAdditiveApproximate: .VREFAdditiveApproximate
        case .rwyCCSafetyFactorNotApplied: .rwyCCSafetyFactorNotApplied
        case .gradientFromRate: .gradientFromRate
        case .assumed(let assumption): Code(of: assumption)
        case .screenHeightAssumed: .screenHeightAssumed
        case .choiceNotUsed: .choiceNotUsed
        case .inputNotUsed: .inputNotUsed
        case .choiceOpen: .choiceOpen
      }
    }
  }

  /// Which side of the printed values an input lies on.
  public enum Offscale: Sendable, Hashable {
    /// Above the highest value printed, or on a cell left blank.
    case high
    /// Below the lowest value printed.
    case low
  }

  /// An input beyond what the package prints.
  public struct OffscaleInput: Sendable, Hashable {
    /// The input.
    public let variable: Variable

    /// The value the manual was to be read for: the one given, or what its corrections make of it.
    public let value: Quantity

    /// The printed value, or the correction's limit, nearest ``value``.
    public let nearest: Quantity

    /// The value given, where the manual's corrections changed it to ``value``.
    public let given: Quantity?

    /// An input with its value, the nearest printed one, and the value given where that differs.
    public init(variable: Variable, value: Quantity, nearest: Quantity, given: Quantity? = nil) {
      self.variable = variable
      self.value = value
      self.nearest = nearest
      self.given = given
    }
  }

  /// A wind along the runway.
  public enum WindDirectionAlong: Sendable, Hashable {
    /// From ahead.
    case headwind
    /// From behind.
    case tailwind
  }

  /// Why a dry length can't stand in for one on the runway's condition.
  public enum NoConditionLength: Sendable, Hashable {
    /// The package gives lengths of the phase by the runway condition code, but not this length by
    /// that code on this surface.
    case notByConditionCode
    /// The operating limit of this name doesn't allow the runway.
    case prohibited(limit: String)
  }

  /// Why two altitudes have no climb between them.
  public enum NoClimb: Sendable, Hashable {
    /// The top isn't above the bottom.
    case topNotAboveBottom
    /// The package gives less to climb to the top than to the bottom, as it may where the bottom is
    /// much the warmer.
    case lessAtTop
  }

  /// A length that is compared with the runway.
  public enum ComparedLength: Sendable, Hashable, CaseIterable {
    /// ``ReportField/takeoffRun``.
    case takeoffRun
    /// ``ReportField/takeoffDistance``.
    case takeoffDistance
    /// ``ReportField/takeoffFieldLength``.
    case takeoffFieldLength
    /// ``ReportField/accelerateStopDistance``.
    case accelerateStopDistance
    /// ``ReportField/landingRun``.
    case landingRun
    /// ``ReportField/landingDistance``.
    case landingDistance
    /// ``ReportField/landingFieldLength``.
    case landingFieldLength

    /// The field that shows it.
    public var field: ReportField {
      switch self {
        case .takeoffRun: .takeoffRun
        case .takeoffDistance: .takeoffDistance
        case .takeoffFieldLength: .takeoffFieldLength
        case .accelerateStopDistance: .accelerateStopDistance
        case .landingRun: .landingRun
        case .landingDistance: .landingDistance
        case .landingFieldLength: .landingFieldLength
      }
    }

    /// The length a field shows, or nil for a field that isn't compared with the runway.
    init?(_ field: ReportField) {
      guard let length = Self.allCases.first(where: { $0.field == field }) else { return nil }
      self = length
    }
  }

  /// Why a climb can't be judged against an obstacle.
  public enum ObstacleUnknown: Sendable, Hashable {
    /// The package doesn't say what height the takeoff length clears.
    case screenHeight
    /// There is no takeoff length to measure the climb from.
    case takeoffLength
  }

  /// What is taken for an input the weather or the runway doesn't give.
  public enum Assumption: Sendable, Hashable {
    /// The field elevation is taken as the pressure altitude.
    case pressureAltitudeFromFieldElevation

    /// The temperature is the standard atmosphere's.
    case standardTemperature

    /// The runway is level.
    case levelRunway

    /// The wind doesn't gust.
    case steadyWind

    /// No component of a wind without a direction is counted.
    case undirectedWind

    /// A climb is figured without wind, for want of a course or a wind speed.
    case stillAir
  }

  /// A number of a package, in its unit.
  public struct Quantity: Sendable, Hashable {
    /// The number.
    public let value: Double

    /// The unit, or nil where the package declares none.
    public let unit: PackageUnit?

    /// A number in a package's unit.
    public init(value: Double, unit: PackageUnit?) {
      self.value = value
      self.unit = unit
    }
  }
}
