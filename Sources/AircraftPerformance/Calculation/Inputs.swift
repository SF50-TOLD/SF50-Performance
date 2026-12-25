public import Foundation

/// A calculation's inputs by variable, each with its unit.
public struct Inputs: Hashable, Sendable {
  /// The ways of saying one quantity, which ``merging(_:)`` replaces together.
  private static let groups: [Set<Variable>] = [
    [
      .headwind, .tailwind, .crosswind, .windSpeed, .windAngle, .windDirection, .runwayHeading
    ],
    [.headwindAtAltitude, .tailwindAtAltitude],
    [.temperature, .isaDeviation]
  ]

  private var values: [Variable: Value] = [:]

  /// The variables given.
  public var variables: Set<Variable> { Set(values.keys) }

  /// No inputs.
  public init() {}

  /// Gives a variable a measurement, which a calculation converts to the package's unit.
  public mutating func set<U: Dimension>(_ variable: Variable, _ measurement: Measurement<U>) {
    values[variable] = .measurement(
      Measurement<Dimension>(value: measurement.value, unit: measurement.unit)
    )
  }

  /// Gives a number to a variable the package states without a convertible unit.
  public mutating func set(_ variable: Variable, number: Double) {
    values[variable] = .number(number)
  }

  /// These inputs with `other`'s added, `other` winning.
  ///
  /// The wind counts as one input, given by its components or by its speed and direction, and so
  /// does the temperature, given as itself or as a deviation from the standard atmosphere: where
  /// `other` gives any part of one, none of this side's parts remains.
  public func merging(_ other: Self) -> Self {
    var merged = self
    for group in Self.groups where !group.isDisjoint(with: other.variables) {
      for variable in group { merged.values[variable] = nil }
    }
    merged.values.merge(other.values) { $1 }
    return merged
  }

  /// These inputs without some variables.
  func removing(_ variables: Set<Variable>) -> Self {
    var remaining = self
    for variable in variables { remaining.values[variable] = nil }
    return remaining
  }

  /// The value of a variable, or nil when it isn't given.
  public subscript(variable: Variable) -> Value? {
    get { values[variable] }
    set { values[variable] = newValue }
  }

  /// A given value.
  public enum Value: Sendable, Hashable {
    /// A quantity with its unit.
    case measurement(Measurement<Dimension>)

    /// For a variable the package states without a convertible unit, such as `rwycc` or `cg`.
    case number(Double)
  }
}

extension PerformancePackage {
  /// The inputs the package reads, in its units by variable name. One for a variable it doesn't read
  /// is left out.
  ///
  /// - Throws: A ``Refusal`` of kind ``Refusal/Kind/invalid`` for a variable the package produces or
  ///   carries, or a value that isn't in a unit it converts from.
  func converted(_ inputs: Inputs) throws(Refusal) -> [String: Double] {
    var converted = [String: Double]()
    for variable in inputs.variables.sorted() {
      let name = variable.rawValue
      let declaration = variables[name]
      guard !identityNames.contains(name), (declaration?.role ?? .input) == .input else {
        throw Refusal(.invalid, "\(name) is the package's to give, so it can't be an input")
      }
      guard let declaration, let value = inputs[variable] else { continue }
      converted[name] = try number(value, of: name, declared: declaration.units.first)
    }
    return converted
  }

  private func number(_ value: Inputs.Value, of name: String, declared: String?) throws(Refusal)
    -> Double
  {
    let unit = PackageUnit(rawValue: declared ?? Vocabulary.dimensionless)
    let dimension = dimension(of: name, in: unit)
    switch value {
      case .number(let number):
        guard dimension == nil else {
          throw Refusal(.invalid, "\(name) is a measurement in \(unit), not a bare number")
        }
        return number
      case .measurement(let measurement):
        guard let dimension,
          type(of: measurement.unit).baseUnit() == type(of: dimension).baseUnit()
        else {
          throw Refusal(
            .invalid,
            "\(name) is in \(unit), which \(measurement.unit.symbol) doesn't convert to"
          )
        }
        guard measurement.unit != dimension else { return measurement.value }
        return measurement.value(
          in: dimension,
          isDifference: isDeviation(name),
          printed: printedValues(of: name)
        )
    }
  }

  /// Whether a variable is a deviation from the standard temperature, as the derivations say.
  private func isDeviation(_ name: String) -> Bool {
    variables[name]?.derivation?.rule == .isaDeviation
      || variables.values.contains {
        $0.derivation?.rule == .temperature && $0.derivation?.sources.first == name
      }
  }
}
