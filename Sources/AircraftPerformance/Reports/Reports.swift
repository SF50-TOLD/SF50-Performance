public import Foundation
public import MeasurementKit

/// A yes-or-no figure of a report.
public struct ReportAnswer: Sendable {
  /// The field.
  public let field: ReportField

  /// The identity that answers; nil where the aircraft doesn't define the field.
  public let identity: Identity?

  /// The answer.
  public let value: Value<Bool>

  /// The package's figure.
  public let figure: Figure?

  /// Whether the package answers under the values chosen, though it may not for the inputs.
  let isPublished: Bool
}

/// A weight a takeoff or landing is limited to.
public struct LimitWeight: Sendable {
  /// The weight.
  public let figure: ReportFigure<UnitMass>

  /// Whether it limits anything.
  public let standing: Standing

  /// What a limit weight says.
  public enum Standing: Sendable, Hashable {
    /// The weight is the figure's value.
    case limits

    /// The package imposes no limit here.
    case noLimit

    /// The package gives no figure, so the limit isn't known.
    case unavailable
  }
}

/// A choice on an axis that a report's figures wait for.
public struct ChoiceQuestion: Sendable, Hashable {
  /// The axis to choose on.
  public let axis: Axis

  /// What the package calls it.
  public let label: String

  /// The values to choose from, in the order the package lists them.
  public let values: [AxisValue]

  /// Why the choice is needed.
  public let message: String

  /// The fields that wait for it.
  public let fields: Set<ReportField>

  /// The questions merged into one for each axis, sorted by axis.
  static func merged(_ questions: [Self], in context: ReportContext) -> [Self] {
    Dictionary(grouping: questions, by: \.axis).sorted { $0.key < $1.key }.map { axis, asked in
      Self(
        axis: axis,
        label: asked[0].label,
        values: context.inDeclaredOrder(Set(asked.flatMap(\.values)), of: axis),
        message: asked[0].message,
        fields: asked.reduce(into: []) { $0.formUnion($1.fields) }
      )
    }
  }
}

/// Every figure of a takeoff.
public struct TakeoffReport: Sendable {
  /// What was asked.
  public let request: RunwayRequest

  /// The figures.
  public let results: TakeoffResults

  /// The values on the package's axes the figures were computed with; nil while a question or a
  /// refusal stops them from being settled.
  public let choices: ResolvedChoices?

  /// The choices to make, one per axis, sorted by axis.
  public let questions: [ChoiceQuestion]

  /// What to say beside the figures.
  public let notes: [PerformanceNote]

  /// What clearing the obstacle requires of the takeoff climb; nil without an obstacle, a takeoff
  /// length or the height that length clears.
  public let climbRequirement: ClimbRequirement?

  /// The fields the aircraft doesn't define.
  public let unavailableFields: [ReportField]

  /// The pressure altitude of the runway.
  public let pressureAltitude: Measurement<UnitLength>
}

/// The figures of a takeoff.
public struct TakeoffResults: Sendable {
  /// The ground roll to liftoff.
  public let takeoffRun: ReportFigure<UnitLength>

  /// The distance to clear the screen.
  public let takeoffDistance: ReportFigure<UnitLength>

  /// The field length for the takeoff.
  public let takeoffFieldLength: ReportFigure<UnitLength>

  /// The distance to accelerate and stop.
  public let accelerateStopDistance: ReportFigure<UnitLength>

  /// The distance to continue on one engine.
  public let accelerateGoDistance: ReportFigure<UnitLength>

  /// The climb gradient after takeoff.
  public let takeoffClimbGradient: ReportFigure<UnitSlope>

  /// The rate of climb after takeoff.
  public let takeoffClimbRate: ReportFigure<UnitSpeed>

  /// The takeoff speeds the aircraft gives.
  public let speeds: [ReportFigure<UnitSpeed>]

  /// The weights the takeoff is limited to.
  public let limitWeights: [LimitWeight]

  /// Lengths the package gives for this runway under names of their own. One has no value where the
  /// package has it only for a dry runway, and a dry length can't stand in for the runway's condition.
  public let otherLengths: [ReportFigure<UnitLength>]

  /// The length compared with the runway beside the run: the distance over the obstacle, or the
  /// field length where the aircraft gives no distance.
  var governingLength: ReportFigure<UnitLength> {
    takeoffDistance.figure != nil ? takeoffDistance : takeoffFieldLength
  }
}

/// Every figure of a landing.
public struct LandingReport: Sendable {
  /// What was asked.
  public let request: RunwayRequest

  /// The figures.
  public let results: LandingResults

  /// The values on the package's axes the figures were computed with; nil while a question or a
  /// refusal stops them from being settled.
  public let choices: ResolvedChoices?

  /// The choices to make, one per axis, sorted by axis.
  public let questions: [ChoiceQuestion]

  /// What to say beside the figures.
  public let notes: [PerformanceNote]

  /// The fields the aircraft doesn't define.
  public let unavailableFields: [ReportField]

  /// The pressure altitude of the runway.
  public let pressureAltitude: Measurement<UnitLength>
}

/// The figures of a landing.
public struct LandingResults: Sendable {
  /// The reference speed, with any additive.
  public let Vref: ReportFigure<UnitSpeed>

  /// The approach speed.
  public let approachSpeed: ReportFigure<UnitSpeed>

  /// The ground roll from touchdown.
  public let landingRun: ReportFigure<UnitLength>

  /// The distance from the screen to a stop.
  public let landingDistance: ReportFigure<UnitLength>

  /// The field length for the landing.
  public let landingFieldLength: ReportFigure<UnitLength>

  /// Whether a go-around meets its required climb gradient.
  public let meetsGoAroundClimbGradient: ReportAnswer

  /// The climb gradient of a go-around.
  public let goAroundClimbGradient: ReportFigure<UnitSlope>

  /// The rate of climb of a go-around.
  public let goAroundClimbRate: ReportFigure<UnitSpeed>

  /// The other landing and go-around speeds the aircraft gives.
  public let speeds: [ReportFigure<UnitSpeed>]

  /// The weights the landing is limited to.
  public let limitWeights: [LimitWeight]

  /// Lengths the package gives for this runway under names of their own. One has no value where the
  /// package has it only for a dry runway, and a dry length can't stand in for the runway's condition.
  public let otherLengths: [ReportFigure<UnitLength>]

  /// The length compared with the runway beside the run: the distance over the obstacle, or the
  /// field length where the aircraft gives no distance.
  var governingLength: ReportFigure<UnitLength> {
    landingDistance.figure != nil ? landingDistance : landingFieldLength
  }
}
