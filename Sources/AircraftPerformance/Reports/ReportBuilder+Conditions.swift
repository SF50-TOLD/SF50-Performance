import Foundation
import MeasurementKit

// MARK: - Lengths the package gives on a level runway or in calm air only

extension ReportBuilder {
  /// Whether the package declares that performance worsens with less headwind and more tailwind.
  private var isHeadwindSafe: Bool {
    package.variables[Variable.headwind.rawValue]?.worse == .lower
      && package.variables[Variable.tailwind.rawValue]?.worse == .higher
  }

  /// A length as a calculation gives it, or where the package has nothing for the runway's slope,
  /// the level runway's, with the slope that isn't in it.
  func lengthFigure(_ field: ReportField, _ identity: Identity, _ read: Calculation)
    -> ReportFigure<UnitLength>
  {
    var length = lengthInWind(field, identity, read, judgingLimitsAt: read)
    guard runwayRefusal == nil, let slope = read.slope, slope.value != 0 else { return length }
    if let figure = length.figure, figure.refusal == nil {
      guard isWithoutSlope(figure, field, identity, read) else { return length }
    } else {
      guard let level = levelLength(field, identity, read, inPlaceOf: length) else { return length }
      length = level
      length.isLevelRunway = true
    }
    if slope.isAppreciable {
      length.uncorrectedSlope = (slope, isAdverse: isLengthened(identity, by: slope))
    }
    return length
  }

  /// Whether the runway's slope has no part in a length: nothing reads it, or it is one that would
  /// shorten the length and doesn't.
  private func isWithoutSlope(
    _ figure: Figure,
    _ field: ReportField,
    _ identity: Identity,
    _ read: Calculation
  ) -> Bool {
    if figure.unreadInputs.contains(.slope) { return true }
    guard let slope = read.slope, slope.isAppreciable, !isLengthened(identity, by: slope) else {
      return false
    }
    let level = lengthInWind(field, identity, read.onSlope(.level), judgingLimitsAt: read)
    return level.figure?.number == figure.number
  }

  /// Whether a slope makes a length longer. Stopping is longer downhill and accelerating uphill, so
  /// either slope may lengthen an accelerate-stop distance.
  private func isLengthened(_ identity: Identity, by slope: Measurement<UnitSlope>) -> Bool {
    identity == .takeoffAccelerateStopDistance || (phase == .takeoff) == (slope.value > 0)
  }

  /// A level runway's length in place of one refused for the runway's slope; nil where it is refused
  /// for something else, or the package gives lengths on lesser slopes the same way.
  private func levelLength(
    _ field: ReportField,
    _ identity: Identity,
    _ read: Calculation,
    inPlaceOf refused: ReportFigure<UnitLength>
  ) -> ReportFigure<UnitLength>? {
    guard let refusal = refused.figure?.refusal, refusal.mayBeForSlope, let slope = read.slope
    else {
      return nil
    }
    let level = lengthInWind(field, identity, read.onSlope(.level), judgingLimitsAt: read)
    guard level.figure?.refusal == nil || level.windRefusal != nil else { return nil }
    if slope.isAppreciable {
      let lesser = read.onSlope(slope.leastAppreciable)
      let slight = lengthInWind(field, identity, lesser, judgingLimitsAt: read)
      guard slight.figure?.refusal != nil else { return nil }
    }
    return level
  }

  /// A length as a calculation gives it, or where the package gives one only in still air: the
  /// still-air one in a headwind, where the package says a headwind is the safe side of the wind,
  /// else none, noted as refused for the wind.
  private func lengthInWind(
    _ field: ReportField,
    _ identity: Identity,
    _ read: Calculation,
    judgingLimitsAt actual: Calculation
  ) -> ReportFigure<UnitLength> {
    var length: ReportFigure<UnitLength> =
      read.inputs == actual.inputs
      ? reportFigure(field, identity, read)
      : self.length(field, identity, read, judgingLimitsAt: actual)
    guard runwayRefusal == nil, length.figure?.refusal?.kind == .noData,
      let calm = read.inStillAir
    else { return length }
    var still = self.length(field, identity, calm, judgingLimitsAt: actual)
    guard still.figure?.refusal == nil else { return length }
    let isHeadwind = read.inputs.windComponents().headwind > 0
    guard isHeadwind && isHeadwindSafe else {
      length.windRefusal = isHeadwind ? .headwind : .tailwind
      return length
    }
    still.isStillAir = true
    return still
  }

  private func length(
    _ field: ReportField,
    _ identity: Identity,
    _ read: Calculation,
    judgingLimitsAt actual: Calculation
  ) -> ReportFigure<UnitLength> {
    ReportFigure(
      field: field,
      identity: identity,
      figure: read.evaluate(identity, judgingLimitsAt: actual),
      of: read,
      context: context
    )
  }
}

// MARK: - Slope

extension Measurement where UnitType == UnitSlope {
  /// The least slope, in percent, that a length for a level runway is told apart from.
  private static let leastAppreciablePercent = 0.05

  fileprivate static let level = Self(value: 0, unit: .percent)

  fileprivate var isAppreciable: Bool {
    abs(converted(to: .percent).value) >= Self.leastAppreciablePercent
  }

  /// The least appreciable slope the same way.
  fileprivate var leastAppreciable: Self {
    Self(
      value: value < 0 ? -Self.leastAppreciablePercent : Self.leastAppreciablePercent,
      unit: .percent
    )
  }
}

extension Refusal {
  /// Whether a figure may be refused for the runway's slope.
  fileprivate var mayBeForSlope: Bool {
    switch kind {
      case .noData, .unsupportedSelection: true
      case .outsideEnvelope: outsideInput?.variable == Variable.slope.rawValue
      default: false
    }
  }
}

// MARK: - Calculations in other conditions

extension Calculation {
  /// The runway's slope, positive uphill.
  fileprivate var slope: Measurement<UnitSlope>? {
    inputs.number(of: .slope, in: UnitSlope.percent).map { .init(value: $0, unit: .percent) }
  }

  /// The calculation without wind along the runway, or nil where it has none to take away.
  fileprivate var inStillAir: Self? {
    let wind = inputs.windComponents()
    guard wind.headwind != 0 else { return nil }
    var calm = Inputs()
    for variable in [Variable.headwind, .tailwind] {
      calm.set(variable, Measurement(value: 0, unit: UnitSpeed.knots))
    }
    calm.set(.crosswind, Measurement(value: wind.crosswind, unit: UnitSpeed.knots))
    var still = self
    still.inputs = inputs.merging(calm)
    return still
  }

  /// The calculation in the conditions that a length was read for in place of the runway's.
  func inConditions(of length: ReportFigure<UnitLength>) -> Self {
    let sloped = length.isLevelRunway ? onSlope(.level) : self
    return length.isStillAir ? sloped.inStillAir ?? sloped : sloped
  }

  fileprivate func onSlope(_ slope: Measurement<UnitSlope>) -> Self {
    var sloped = self
    sloped.inputs.set(.slope, slope)
    return sloped
  }
}
