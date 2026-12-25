import Foundation
import MeasurementKit
import RealModule

/// Reads the fields of one calculation, and derives what the package doesn't give.
struct FieldReader {
  let calculation: Calculation

  /// The configuration's identities.
  let identities: Set<Identity>

  /// What the figures are described with.
  let context: ReportContext

  /// Why the runway can't be described to the aircraft, which is every field's refusal.
  var refusal: Refusal?

  /// A field that reads one identity, without a figure where the aircraft doesn't define it.
  func field<UnitType: Dimension>(_ field: ReportField, _ identity: Identity)
    -> ReportFigure<UnitType>
  {
    guard identities.contains(identity) else {
      return ReportFigure(field: field, identity: identity, figure: nil, context: context)
    }
    return ReportFigure(
      field: field,
      identity: identity,
      figure: calculation.evaluate(identity, unless: refusal),
      of: calculation,
      context: context
    )
  }

  /// A phase's climb gradient: the package's, or where the aircraft defines none, the rate of climb
  /// over the true airspeed.
  ///
  /// - Parameters:
  ///   - rate: The phase's rate of climb.
  ///   - derives: Whether the operator has a gradient derived.
  func gradient(
    _ field: ReportField,
    _ identity: Identity,
    from rate: ReportFigure<UnitSpeed>,
    derives: Bool
  ) -> ReportFigure<UnitSlope> {
    guard let phase = identity.phase else {
      preconditionFailure("\(identity) is no phase's gradient")
    }
    let speed = Identity(phase, "speed-climb")
    guard !identities.contains(identity), derives, rate.figure != nil, identities.contains(speed)
    else { return self.field(field, identity) }
    return derivedGradient(field, identity, rate, over: self.field(.climbSpeed, speed))
  }

  /// The true airspeed of a climb speed at the calculation's altitude and temperature, with the
  /// speed's uncertainty in proportion.
  func trueAirspeed(of speed: ReportFigure<UnitSpeed>) -> Value<Measurement<UnitSpeed>> {
    guard let given = speed.value.nominal else { return speed.value }
    guard let kind = speed.figure?.unit?.airspeed else { return .notAvailable }
    let knots = given.converted(to: .knots).value
    return trueAirspeed(of: knots, kind).flatMap { airspeed in
      speed.value.map { _, uncertainty in
        (
          Measurement(value: airspeed, unit: .knots),
          uncertainty.map { $0.converted(to: .knots) * (airspeed / knots) }
        )
      }
    }
  }

  private func derivedGradient(
    _ field: ReportField,
    _ identity: Identity,
    _ rate: ReportFigure<UnitSpeed>,
    over speed: ReportFigure<UnitSpeed>
  ) -> ReportFigure<UnitSlope> {
    ReportFigure(
      field: field,
      identity: identity,
      derived: gradient(rate, over: speed),
      unit: .percent,
      from: [rate, speed].compactMap(\.figure),
      context: context
    )
  }

  /// The gradient in percent, or why an operand gives none. The uncertainties of the operands
  /// combine as shares of them, and there is none where one's isn't known.
  private func gradient(_ rate: ReportFigure<UnitSpeed>, over speed: ReportFigure<UnitSpeed>)
    -> Value<Double>
  {
    guard let climb = rate.number.nominal, let rateUnit = rate.unit else {
      return rate.number
    }
    guard let flown = speed.number.nominal, let speedUnit = speed.unit,
      let kind = speed.figure?.unit?.airspeed
    else { return speed.number.nominal == nil ? speed.number : .notAvailable }
    let knots = Measurement(value: flown, unit: speedUnit).converted(to: .knots).value
    switch trueAirspeed(of: knots, kind) {
      case .value(let airspeed) where airspeed > 0:
        let perKnot =
          Measurement(value: 1, unit: rateUnit).converted(to: .knots).value * 100 / airspeed
        let value = climb * perKnot
        guard rate.figure?.reader == .equation || speed.figure?.reader == .equation,
          let rateUncertainty = rate.uncertainty, let speedUncertainty = speed.uncertainty
        else { return .value(value) }
        let spread = Double.hypot(
          rateUncertainty * perKnot,
          value * speedUncertainty / flown
        )
        return .valueWithUncertainty(value, uncertainty: spread)
      case .value, .notAvailable: return .notAvailable
      default: return .invalid
    }
  }

  private func trueAirspeed(of knots: Double, _ kind: AirspeedKind) -> Value<Double> {
    switch kind {
      case .true: return .value(knots)
      case .unstated: return .notAvailable
      case .indicated, .calibrated:
        guard let altitude = calculation.inputs.number(of: .altitude, in: UnitLength.feet),
          let temperature = temperature(at: altitude),
          let airspeed = try? Atmosphere.trueAirspeed(
            calibrated: knots,
            altitude: altitude,
            altitudeUnit: "ft",
            temperature: temperature,
            temperatureUnit: "degC"
          )
        else { return .invalid }
        return .value(airspeed)
    }
  }

  /// The temperature in °C at a pressure altitude in feet: the one given, or the standard one with
  /// the deviation given.
  private func temperature(at altitude: Double) -> Double? {
    if let given = calculation.inputs.number(of: .temperature, in: UnitTemperature.celsius) {
      return given
    }
    guard case .measurement(let deviation) = calculation.inputs[.isaDeviation],
      let unit = deviation.unit as? UnitTemperature,
      let standard = try? Atmosphere.standard(
        at: altitude,
        unit: "ft",
        definition: calculation.aircraft.package.standardTemperature
      )
    else { return nil }
    return standard + (unit == .fahrenheit ? deviation.value * 5 / 9 : deviation.value)
  }
}

extension Calculation {
  /// An identity's figure, or the refusal of every one for want of the runway.
  func evaluate(_ identity: Identity, unless refusal: Refusal?) -> Figure {
    guard let refusal else { return evaluate(identity) }
    return refusing(identity, forWantOfRunway: refusal)
  }
}

extension ReportFigure {
  /// The number's uncertainty: zero for one that read no equation, and nil for one whose equations'
  /// effect on it isn't known.
  fileprivate var uncertainty: Double? {
    if case .valueWithUncertainty(_, let uncertainty) = number { return uncertainty }
    return figure?.reader == .equation ? nil : 0
  }
}
