/// One status a figure carries, and what gave it.
public struct StatusContribution: Sendable, Hashable {
  /// The status as it describes the figure, never ``DataStatus/approved``.
  public let status: DataStatus

  /// What the status is declared on.
  public let kind: Kind

  /// The table's key, the cell's table key and inputs, or the declaration's name.
  public let name: String

  /// The contribution to a figure that falls as this one's rises: a bound becomes the other.
  var swapped: Self {
    switch status {
      case .upperBound: Self(.lowerBound, kind, name)
      case .lowerBound: Self(.upperBound, kind, name)
      default: self
    }
  }

  init(_ status: DataStatus, _ kind: Kind, _ name: String) {
    self.status = status
    self.kind = kind
    self.name = name
  }

  /// What a declaration's status contributes: nothing when it is ``DataStatus/approved``.
  static func declared(_ status: DataStatus, _ kind: Kind, _ name: String) -> Set<Self> {
    status == .approved ? [] : [Self(status, kind, name)]
  }

  /// What a status is declared on.
  public enum Kind: String, Sendable, Hashable {
    /// A whole table.
    case table

    /// One printed value.
    case cell

    /// A correction.
    case modifier

    /// A rule that makes several values into one.
    case combination

    /// A reading between two values.
    case interpolation

    /// A solution for an input.
    case solution
  }
}

extension StatusContribution {
  /// The contribution to a figure that may rise or fall as this one's rises: a bound becomes
  /// approximate.
  var eitherWay: Self {
    switch status {
      case .upperBound, .lowerBound: Self(.approximate, kind, name)
      default: self
    }
  }
}

extension QualifiedValue {
  /// What the value contributes as an operand of a result that may rise or fall with it.
  var eitherWay: Set<StatusContribution> { Set(contributions.map(\.eitherWay)) }
}

extension Set<StatusContribution> {
  /// The statuses contributed, with ``DataStatus/approximate`` in place of an upper and a lower
  /// bound together; empty for an approved figure.
  var statuses: Set<DataStatus> {
    var statuses = Set<DataStatus>(map(\.status))
    if statuses.isSuperset(of: [.upperBound, .lowerBound]) {
      statuses.subtract([.upperBound, .lowerBound])
      statuses.insert(.approximate)
    }
    return statuses
  }
}

/// A value with its unit and what gives it its statuses.
struct QualifiedValue: Sendable {
  var value: Double

  /// Its unit, or nil where the package declares none for it.
  var unit: String?

  var contributions: Set<StatusContribution>

  /// The value before corrections changed it to ``value``; nil where none did.
  var uncorrected: Double?

  init(_ value: Double, unit: String? = nil, contributions: Set<StatusContribution> = []) {
    self.value = value
    self.unit = unit
    self.contributions = contributions
  }

  /// What each factor contributes to the product of them all and `multiplier`: its statuses in the
  /// sense of the other factors' product.
  static func productContributions(_ factors: [Self], multiplier: Double)
    -> [Set<StatusContribution>]
  {
    factors.indices.map { index in
      let others = factors.indices.filter { $0 != index }.map { factors[$0].value }
      return factors[index].toward(others.reduce(multiplier, *))
    }
  }

  /// The value with `contributions` added.
  func joined(_ contributions: Set<StatusContribution>...) -> Self { joined(contributions) }

  /// The value with `contributions` added.
  func joined(_ contributions: [Set<StatusContribution>]) -> Self {
    var copy = self
    for added in contributions { copy.contributions.formUnion(added) }
    return copy
  }

  /// What the value contributes as an operand of a result that rises with it (a positive `sign`),
  /// falls as it rises (a negative one) or doesn't depend on it (zero).
  func toward(_ sign: Double) -> Set<StatusContribution> {
    if sign > 0 { return contributions }
    return sign < 0 ? Set(contributions.map(\.swapped)) : []
  }

  /// The value as the operand a `min` or `max` doesn't give, which matters only where its true figure
  /// could be the result: without the bound opposite `bound`, unless both make it approximate.
  func beside(_ bound: DataStatus) -> Self {
    let statuses = Set(contributions.map(\.status))
    guard !statuses.isSuperset(of: [.upperBound, .lowerBound]) else { return self }
    var copy = self
    copy.contributions = contributions.filter { $0.swapped.status != bound }
    return copy
  }
}

extension Combination {
  /// What each operand contributes to the result, in the sense the result moves with it. The operands
  /// a `min` or `max` takes its result from contribute as to a sum, and the others as
  /// ``QualifiedValue/beside(_:)`` gives them.
  func contributions(of operands: [QualifiedValue]) -> [Set<StatusContribution>] {
    let values = operands.map(\.value)
    switch rule {
      case .product:
        return QualifiedValue.productContributions(operands, multiplier: coefficient)
      case .difference:
        return [operands[0].toward(coefficient), operands[1].toward(-coefficient)]
      case .ratio:
        return [
          operands[0].toward(coefficient / values[1]),
          operands[1].toward(-coefficient * values[0])
        ]
      case .min:
        return contributions(of: operands, chosen: values.min(), bound: .upperBound)
      case .max:
        return contributions(of: operands, chosen: values.max(), bound: .lowerBound)
      case .sum, .trueAirspeed:
        return operands.map { $0.toward(coefficient) }
    }
  }

  private func contributions(
    of operands: [QualifiedValue],
    chosen: Double?,
    bound: DataStatus
  ) -> [Set<StatusContribution>] {
    operands.map { ($0.value == chosen ? $0 : $0.beside(bound)).toward(coefficient) }
  }
}
