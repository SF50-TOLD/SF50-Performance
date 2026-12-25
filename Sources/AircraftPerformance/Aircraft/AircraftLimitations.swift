public import Foundation

/// A configuration's operating limits that may apply to the airframe.
public struct AircraftLimitations: Sendable, Hashable {
  /// The format's name for the strongest crosswind demonstrated.
  static let demonstratedCrosswindName = "demonstrated-crosswind"

  /// Every one of them, in the package's order.
  public let all: [OperatingLimit]

  private let aircraft: Aircraft

  init(_ aircraft: Aircraft) {
    self.aircraft = aircraft
    let admitted = Self.admitted(aircraft)
    all = admitted.map { OperatingLimit($0, of: aircraft.package) }
  }

  private static func admitted(_ aircraft: Aircraft) -> [PackageLimit] {
    (aircraft.package.limits[aircraft.configuration.rawValue] ?? [])
      .filter { $0.admits(aircraft.airframe) }
  }

  /// Those that apply under the airframe's equipment and the choices, or might, their tests on
  /// inputs aside. A limit conditioned on an unset equipment axis might apply. Every limit is given
  /// where the choices resolve to no selection.
  public func applicable(choices: Choices = [:]) -> [OperatingLimit] {
    let configuration = aircraft.configuration.rawValue
    guard
      let selection = try? aircraft.package.resolve(
        aircraft.equipment.merging(choices).evaluatorChoices,
        configuration: configuration,
        airframe: aircraft.airframe
      )
    else { return all }
    let applying = Self.admitted(aircraft).filter {
      aircraft.package.mightApply(
        $0,
        in: configuration,
        selection: selection.values,
        airframe: aircraft.airframe
      )
    }
    return applying.map { OperatingLimit($0, of: aircraft.package) }
  }

  /// The most restrictive applicable numeric limit on a variable, or nil when the package bounds
  /// none. A limit that applies only under tests on the inputs isn't counted.
  ///
  /// - Parameters:
  ///   - variable: The variable bounded.
  ///   - phase: The phase whose identities the limit must bound, or nil for any.
  ///   - choices: The values chosen on the package's axes, some of which a limit may depend on.
  public func maximum(_ variable: Variable, phase: Phase? = nil, choices: Choices = [:])
    -> OperatingLimit?
  {
    mostRestrictive(.maximum, variable, phase: phase, choices: choices)
  }

  /// The least value allowed of a variable, as ``maximum(_:phase:choices:)`` gives the greatest.
  public func minimum(_ variable: Variable, phase: Phase? = nil, choices: Choices = [:])
    -> OperatingLimit?
  {
    mostRestrictive(.minimum, variable, phase: phase, choices: choices)
  }

  private func mostRestrictive(
    _ side: OperatingLimit.Side,
    _ variable: Variable,
    phase: Phase?,
    choices: Choices
  ) -> OperatingLimit? {
    let sign: Double = side == .maximum ? 1 : -1
    return applicable(choices: choices)
      .filter { limit in
        limit.side == side && limit.bound == .variable(variable) && !limit.hasTests
          && (phase == nil || limit.identities.contains { $0.phase == phase })
      }
      .compactMap { limit -> (OperatingLimit, Double)? in
        guard case .number(let number) = limit.value else { return nil }
        return (limit, number)
      }
      .min { (sign * $0.1, $0.0.isStrict ? 0 : 1) < (sign * $1.1, $1.0.isStrict ? 0 : 1) }?
      .0
  }
}

// MARK: - Common limits

extension AircraftLimitations {
  /// The greatest takeoff weight.
  public func maxTakeoffWeight(choices: Choices = [:]) -> Measurement<UnitMass>? {
    quantity(maximum(.weight, phase: .takeoff, choices: choices))
  }

  /// The greatest landing weight that bounds a landing figure.
  ///
  /// A package may also record a landing weight that bounds none, such as one the manual lets a
  /// landing exceed under an abnormal procedure. That one isn't counted here:
  /// ``applicable(choices:)`` gives it, with no ``OperatingLimit/bound``.
  public func maxLandingWeight(choices: Choices = [:]) -> Measurement<UnitMass>? {
    quantity(maximum(.weight, phase: .landing, choices: choices))
  }

  /// The greatest ramp weight.
  public func maxRampWeight(choices: Choices = [:]) -> Measurement<UnitMass>? {
    quantity(maximum(.rampWeight, choices: choices))
  }

  /// The greatest zero fuel weight.
  public func maxZeroFuelWeight(choices: Choices = [:]) -> Measurement<UnitMass>? {
    quantity(maximum(.zeroFuelWeight, choices: choices))
  }

  /// The most fuel, where the package limits it by volume.
  public func maxFuel(choices: Choices = [:]) -> Measurement<UnitVolume>? {
    quantity(maximum(.fuel, choices: choices))
  }

  /// The greatest altitude to climb to.
  public func maxEnrouteAltitude(choices: Choices = [:]) -> Measurement<UnitLength>? {
    quantity(maximum(.altitude, phase: .climb, choices: choices))
  }

  /// The greatest tailwind in a phase.
  public func maxTailwind(_ phase: Phase, choices: Choices = [:]) -> Measurement<UnitSpeed>? {
    quantity(maximum(.tailwind, phase: phase, choices: choices))
  }

  /// The greatest crosswind in a phase.
  public func maxCrosswind(_ phase: Phase, choices: Choices = [:]) -> Measurement<UnitSpeed>? {
    quantity(maximum(.crosswind, phase: phase, choices: choices))
  }

  /// The strongest crosswind the manual says was demonstrated, or nil where the package records
  /// none for the choices. It isn't a limit, which ``maxCrosswind(_:choices:)`` gives.
  public func demonstratedCrosswind(choices: Choices = [:]) -> Measurement<UnitSpeed>? {
    demonstratedCrosswinds(among: applicable(choices: choices)).compactMap { quantity($0) }.min()
  }

  /// Whether the crosswind demonstrated is another for some value of one of these axes.
  func demonstratedCrosswindDepends(on axes: Set<Axis>) -> Bool {
    demonstratedCrosswinds(among: all).contains { demonstrated in
      demonstrated.conditions.valuesByAxis.keys.contains(where: axes.contains)
    }
  }

  private func demonstratedCrosswinds(among limits: [OperatingLimit]) -> [OperatingLimit] {
    limits.filter { $0.name == Self.demonstratedCrosswindName && $0.bound == nil }
  }

  /// The least temperature in a phase.
  public func minTemperature(_ phase: Phase, choices: Choices = [:])
    -> Measurement<UnitTemperature>?
  {
    quantity(minimum(.temperature, phase: phase, choices: choices))
  }

  /// The greatest temperature in a phase.
  public func maxTemperature(_ phase: Phase, choices: Choices = [:])
    -> Measurement<UnitTemperature>?
  {
    quantity(maximum(.temperature, phase: phase, choices: choices))
  }

  /// The least airport elevation.
  public func minAirportElevation(choices: Choices = [:]) -> Measurement<UnitLength>? {
    quantity(minimum(.airportElevation, choices: choices))
  }

  /// The greatest airport elevation.
  public func maxAirportElevation(choices: Choices = [:]) -> Measurement<UnitLength>? {
    quantity(maximum(.airportElevation, choices: choices))
  }

  private func quantity<Unit: Dimension>(_ limit: OperatingLimit?) -> Measurement<Unit>? {
    guard let measurement = limit?.measurement, let unit = measurement.unit as? Unit else {
      return nil
    }
    return Measurement(value: measurement.value, unit: unit)
  }
}

/// A limit a configuration records.
public struct OperatingLimit: Sendable, Hashable {
  /// Which values the limit allows of what it bounds.
  public typealias Side = LimitExceedance.Side

  /// The limit's name, e.g. `maximum-tailwind`.
  public let name: String

  /// The limiting number, the identity whose result it is, or the values it allows of an axis.
  public let value: Value

  /// The unit of ``value``; nil for a limit on an axis.
  public let unit: PackageUnit?

  /// The values that must be chosen for it to apply.
  public let conditions: Choices

  /// What it bounds; nil for a limit recorded only.
  public let bound: Bound?

  /// The side of its value that what it bounds must stay on; nil for a limit recorded only.
  public let side: Side?

  /// Whether it excludes the value itself.
  public let isStrict: Bool

  /// The identities whose calculation it bounds.
  public let identities: Set<Identity>

  /// Whether it applies only under tests on the inputs.
  public let hasTests: Bool

  /// Whether it applies only to a calculation that gives what it bounds.
  public let appliesOnlyIfGiven: Bool

  /// The airframes it applies to, as clauses of which any one may hold; empty for every one.
  public let effectivity: [EffectivityClause]

  /// Why a recorded limit bounds nothing, when the package says.
  public let unenforcedReason: String?

  /// Where the manual states it.
  public let sources: [String]

  private let dimension: Dimension?

  /// The limiting number in its unit; nil for any other value, a unit Foundation lacks, or a
  /// percentage of anything but a slope.
  public var measurement: Measurement<Dimension>? {
    guard case .number(let number) = value, let dimension else { return nil }
    return Measurement(value: number, unit: dimension)
  }

  init(_ limit: PackageLimit, of package: PerformancePackage) {
    name = limit.name
    value =
      switch limit.value {
        case .number(let number): .number(number)
        case .identity(let identity): .identity(Identity(rawValue: identity))
        case .values(let values): .values(Set(values.map(AxisValue.init(rawValue:))))
      }
    let unit = limit.unit.isEmpty ? nil : PackageUnit(rawValue: limit.unit)
    self.unit = unit
    dimension = unit.flatMap { package.dimension(of: limit.bounds ?? limit.name, in: $0) }
    conditions = Choices(limit.conditions)
    bound = limit.bounds.map { Bound($0, of: limit) }
    side = limit.side
    isStrict = limit.isStrict
    identities = Set(limit.identities.map(Identity.init(rawValue:)))
    hasTests = !limit.where.isEmpty
    appliesOnlyIfGiven = limit.ifGiven
    effectivity = limit.clauses
    unenforcedReason = limit.unenforced
    sources = limit.sources
  }

  /// A limit's value.
  public enum Value: Sendable, Hashable {
    /// A number, in the limit's unit.
    case number(Double)

    /// The result of an identity under the calculation's selection and inputs.
    case identity(Identity)

    /// The values allowed of an axis.
    case values(Set<AxisValue>)
  }

  /// What a limit bounds.
  public enum Bound: Sendable, Hashable {
    /// An input, such as the weight.
    case variable(Variable)

    /// An axis, of which only some values are allowed.
    case axis(Axis)

    /// One of the limit's own identities, checked once it is computed.
    case result(Identity)

    fileprivate init(_ name: String, of limit: PackageLimit) {
      self =
        if limit.boundsAxis {
          .axis(Axis(rawValue: name))
        } else if limit.identities.contains(name) {
          .result(Identity(rawValue: name))
        } else {
          .variable(Variable(rawValue: name))
        }
    }
  }
}

extension Aircraft {
  /// The configuration's operating limits that may apply to the airframe.
  public var limitations: AircraftLimitations { AircraftLimitations(self) }
}
