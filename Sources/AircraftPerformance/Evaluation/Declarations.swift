import Foundation

/// Variation values by axis name, e.g. `["flaps": "50", "runway-surface": "dry-grass"]`.
typealias VariationValues = [String: String]

/// Variable values that override both the user's inputs and produced identities.
typealias Pins = [String: Double]

/// Whether a selection has every value `conditions` names.
func matches(_ conditions: VariationValues, _ selection: VariationValues) -> Bool {
  conditions.allSatisfy { selection[$0.key] == $0.value }
}

/// How far a table, modifier, combination, interpolation or solution can be relied on.
public enum DataStatus: String, Sendable, Hashable, Codable, CaseIterable {
  /// The authority-approved data.
  case approved
  /// Published by the manufacturer for guidance, not approved.
  case advisory
  /// Derived rather than printed, such as a value read off a chart the manual calls approximate.
  case estimated
  /// Not yet checked against the manual's page.
  case unverified
  /// The manual gives the value as a ceiling, so the true figure may be smaller.
  case upperBound = "upper-bound"
  /// The manual gives the value as a floor, so the true figure may be larger.
  case lowerBound = "lower-bound"
  /// The manual gives the value as an approximation.
  case approximate
  /// Printed on a page the manual's revision log lists as replaced.
  case superseded
}

/// One axis of alternatives: flaps, runway surface, equipment.
struct Variation: Sendable {
  let name: String
  let isEquipment: Bool
  let baseline: String?
  let description: String
  let values: [String: Value]

  init(name: String, entry: Manifest.Variation, selectingUnextracted: Bool = false) {
    self.name = name
    isEquipment = entry.kind == "equipment"
    baseline = entry.baseline
    description = entry.description
    values = entry.values.reduce(into: [:]) { values, element in
      values[element.key] = Value(
        name: element.key,
        label: element.value.label,
        implies: element.value.implies,
        unsupported: element.value.unsupported,
        unextracted: selectingUnextracted ? nil : element.value.unextracted
      )
    }
  }

  func value(_ name: String) throws(Refusal) -> Value {
    guard let value = values[name] else {
      throw Refusal(
        .unknownSelection,
        "\(self.name) has no value \(name.debugDescription); choose from \(values.keys.sorted())"
      )
    }
    return value
  }

  struct Value: Sendable {
    let name: String
    let label: String
    let implies: VariationValues
    let unsupported: String?
    let unextracted: String?
  }
}

/// A test a table, modifier, combination or limit needs to hold.
indirect enum Test: Sendable {
  case predicate(variable: String, comparison: Comparison, value: Double)
  case anyOf([Self])
  case selected(axis: String, value: String)

  /// The variables the test's numeric terms read.
  var variables: [String] {
    switch self {
      case .predicate(let variable, _, _): [variable]
      case .anyOf(let terms): terms.flatMap(\.variables)
      case .selected: []
    }
  }

  init(_ entry: Manifest.Test) throws(Refusal) {
    switch entry {
      case let .predicate(variable, comparison, value):
        guard let comparison = Comparison(rawValue: comparison) else {
          throw Refusal(.invalidPackage, "Unknown test operator \(comparison.debugDescription)")
        }
        self = .predicate(variable: variable, comparison: comparison, value: value)
      case .anyOf(let terms):
        self = .anyOf(try terms.map { term throws(Refusal) in try Self(term) })
      case let .selected(axis, value):
        self = .selected(axis: axis, value: value)
    }
  }

  static func list(_ entries: [Manifest.Test]?) throws(Refusal) -> [Self] {
    try (entries ?? []).map { entry throws(Refusal) in try Self(entry) }
  }

  enum Comparison: String, Sendable {
    case less = "<"
    case lessOrEqual = "<="
    case greater = ">"
    case greaterOrEqual = ">="

    func holds(_ lhs: Double, _ rhs: Double) -> Bool {
      switch self {
        case .less: lhs < rhs
        case .lessOrEqual: lhs <= rhs
        case .greater: lhs > rhs
        case .greaterOrEqual: lhs >= rhs
      }
    }
  }
}

/// How a correction's amount or share is rounded.
enum RoundingMode: String, Sendable {
  case continuous
  case nearest
  case nearestAway = "nearest-away"
  case floor
  case ceil

  func apply(_ value: Double) -> Double {
    switch self {
      case .continuous: value
      case .nearest: (value + 0.5).rounded(.down)
      case .nearestAway: (abs(value) + 0.5).rounded(.down) * (value.sign == .minus ? -1 : 1)
      case .floor: value.rounded(.down)
      case .ceil: value.rounded(.up)
    }
  }
}

/// The input that scales a modifier, and how.
struct Driver: Sendable {
  /// The decimal places a quotient is rounded to before it is rounded to a step, so that floating-point
  /// noise doesn't move `ceil` to the next step.
  private static let noiseScale = 1e9

  let variable: String
  let per: Double?
  let pivot: Double
  let side: String
  let clamp: (Double?, Double?)
  let rounding: RoundingMode
  let limits: (Double?, Double?)
  let unit: String?
  let roundShare: (step: Double, mode: RoundingMode)?
  let cumulative: Bool

  /// Whether the correction is published only within limits.
  var isLimited: Bool { limits.0 != nil || limits.1 != nil }

  var limitsText: String {
    switch limits {
      case (nil, let high?): "up to \(high.formatted)"
      case (let low?, nil): "from \(low.formatted)"
      case let (low?, high?): "from \(low.formatted) to \(high.formatted)"
      case (nil, nil): "without limits"
    }
  }

  init(_ entry: Manifest.Modifier.Driver) throws(Refusal) {
    guard let rounding = RoundingMode(rawValue: entry.rounding) else {
      throw Refusal(.invalidPackage, "Unknown rounding \(entry.rounding.debugDescription)")
    }
    variable = entry.variable
    per = entry.per
    pivot = entry.pivot
    side = entry.side
    clamp = (entry.clamp.first.flatMap(\.self), entry.clamp.dropFirst().first.flatMap(\.self))
    self.rounding = rounding
    limits = (entry.limits.first.flatMap(\.self), entry.limits.dropFirst().first.flatMap(\.self))
    unit = entry.unit
    if let share = entry.roundShare {
      guard let mode = RoundingMode(rawValue: share.mode) else {
        throw Refusal(.invalidPackage, "Unknown share rounding \(share.mode.debugDescription)")
      }
      roundShare = (share.step, mode)
    } else {
      roundShare = nil
    }
    cumulative = entry.cumulative ?? false
  }

  /// Whether an input value lies within the limits the correction is published for.
  func isWithin(_ value: Double) -> Bool {
    (limits.0.map { value >= $0 } ?? true) && (limits.1.map { value <= $0 } ?? true)
  }

  /// The amount the modifier's value is multiplied by, for an input value.
  func amount(_ value: Double) -> Double {
    guard let per else { return 1 }
    var offset = value - pivot
    if (side == "above" && offset < 0) || (side == "below" && offset > 0) { return 0 }
    if let low = clamp.0 { offset = max(offset, low) }
    if let high = clamp.1 { offset = min(offset, high) }
    return rounding.apply(offset / per)
  }

  /// The modifier's value times the amount, rounded as `roundShare` says.
  func share(_ value: Double, amount: Double) -> Double {
    let share = value * amount
    guard let (step, mode) = roundShare else { return share }
    let quotient = ((share / step) * Self.noiseScale).rounded(.toNearestOrEven) / Self.noiseScale
    return mode.apply(quotient) * step
  }
}

/// What a `fraction` modifier is a fraction of.
struct Basis: Sendable {
  let table: String
  let afterStage: Int?
  let pinned: Pins
}

/// A correction to a table's result or to one of its inputs.
struct Modifier: Sendable {
  static let inputTarget = "input:"

  let name: String
  let target: String
  let operation: Operation
  let value: Manifest.Scalar
  let driver: Driver?
  let basis: Basis?
  let stage: Int
  let when: VariationValues
  let `where`: [Test]
  let produces: String?
  let reference: String
  let status: DataStatus
  let documents: [String]
  let withDocuments: [String]

  /// Whether the target is an input rather than a table's result.
  var correctsInput: Bool { target.hasPrefix(Self.inputTarget) }

  /// The identity of the table the modifier corrects, or whose input it corrects.
  var targetIdentity: String {
    guard correctsInput else { return target }
    let stripped = target.dropFirst(Self.inputTarget.count)
    guard let colon = stripped.lastIndex(of: ":") else { return String(stripped) }
    return String(stripped[..<colon])
  }

  /// For an input target, the input corrected.
  var targetVariable: String? {
    guard correctsInput, let colon = target.lastIndex(of: ":") else { return nil }
    return String(target[target.index(after: colon)...])
  }

  /// The identity whose result is the value, or nil for a constant.
  var valueTable: String? {
    if case .identity(let identity) = value { return identity }
    return nil
  }

  init(_ entry: Manifest.Modifier) throws(Refusal) {
    guard let operation = Operation(rawValue: entry.operation) else {
      throw Refusal(.invalidPackage, "\(entry.name): unknown operation \(entry.operation)")
    }
    if entry.target.hasPrefix(Self.inputTarget), let produces = entry.produces {
      throw Refusal(
        .invalidPackage,
        "Modifier \(entry.name) corrects an input, so it can't produce \(produces)"
      )
    }
    name = entry.name
    target = entry.target
    self.operation = operation
    value = entry.value
    driver = try entry.driver.map { driver throws(Refusal) in try Driver(driver) }
    basis = entry.basis.map { Basis(table: $0.table, afterStage: $0.afterStage, pinned: $0.pinned) }
    stage = entry.stage
    when = entry.when
    self.where = try Test.list(entry.where)
    produces = entry.produces
    reference = entry.reference
    status = try DataStatus.decoding(entry.status)
    documents = entry.documents
    withDocuments = entry.withDocuments ?? []
  }

  enum Operation: String, Sendable {
    case fraction, add, replace, scale
  }
}

/// A result the manual defines from several identities.
struct Combination: Sendable {
  let name: String
  let produces: String
  let of: [String]
  let rule: Rule
  let status: DataStatus
  let coefficient: Double
  let under: VariationValues
  let documents: [String]
  let when: VariationValues
  let `where`: [Test]

  /// Whether it combines the identity it produces, read under its `under` values.
  var readsOwnProduct: Bool { of.contains(produces) }

  init(_ entry: Manifest.Combination) throws(Refusal) {
    guard let rule = Rule(rawValue: entry.rule) else {
      throw Refusal(.invalidPackage, "\(entry.name): unknown rule \(entry.rule)")
    }
    if rule.isPairwise, entry.of.count != 2 {
      throw Refusal(
        .invalidPackage,
        "\(entry.name): a \(rule.rawValue) combines exactly two identities, not \(entry.of.count)"
      )
    }
    name = entry.name
    produces = entry.produces
    of = entry.of
    self.rule = rule
    status = try DataStatus.decoding(entry.status)
    coefficient = entry.coefficient ?? 1
    under = entry.under ?? [:]
    documents = entry.documents ?? []
    when = entry.when ?? [:]
    self.where = try Test.list(entry.where)
  }

  /// The rule's result for the identities' values, in `of` order, times the coefficient.
  func apply(_ values: [Double]) throws(Refusal) -> Double {
    guard !values.isEmpty, !values.contains(where: \.isNaN) else {
      throw Refusal(.invalid, "\(name): \(rule.rawValue) of \(values) has no value")
    }
    let result: Double
    switch rule {
      case .min: result = values.min() ?? 0
      case .max: result = values.max() ?? 0
      case .sum: result = compensatedSum(values)
      case .product: result = values.reduce(1, *)
      case .difference: result = values[0] - values[1]
      case .ratio:
        guard values[1] != 0 else {
          throw Refusal(.invalid, "\(name): \(of[1]) is zero, so the ratio has no value")
        }
        result = values[0] / values[1]
    }
    return coefficient * result
  }

  enum Rule: String, Sendable {
    case min, max, sum, difference, product, ratio

    /// Whether it combines exactly two identities, the first less or over the second.
    var isPairwise: Bool { self == .difference || self == .ratio }
  }
}

/// An identity interpolated between two values of an input that its tables are printed at.
struct Interpolation: Sendable {
  let name: String
  let identity: String
  let variable: String
  let between: (Double, Double)
  let when: VariationValues
  let status: DataStatus
  let documents: [String]
  let endsBeyondLimits: Bool

  init(_ entry: Manifest.Interpolation) throws(Refusal) {
    guard entry.between.count == 2 else {
      throw Refusal(.invalidPackage, "\(entry.name): between must give two values")
    }
    name = entry.name
    identity = entry.identity
    variable = entry.variable
    between = (entry.between[0], entry.between[1])
    when = entry.when
    status = try DataStatus.decoding(entry.status)
    documents = entry.documents ?? []
    endsBeyondLimits = entry.endsBeyondLimits ?? false
  }

  /// Whether it applies in a configuration of `documents`: it names none, or one of them.
  func applies(with documents: Set<String>) -> Bool {
    self.documents.isEmpty || !documents.isDisjoint(with: self.documents)
  }

  /// Whether an input value lies strictly between the two printed values.
  func spans(_ value: Double) -> Bool { between.0 < value && value < between.1 }

  /// The result at an input value between the two printed values, from the results at each.
  func interpolate(_ value: Double, below: Double, above: Double) -> Double {
    below + (above - below) * (value - between.0) / (between.1 - between.0)
  }
}

/// The value of a user's input at which an identity reaches a target.
struct Solution: Sendable {
  let name: String
  let produces: String
  let identity: String
  let variable: String
  let target: Manifest.Scalar
  let between: (Double, Double)
  let when: VariationValues
  let status: DataStatus

  init(_ entry: Manifest.Solution) throws(Refusal) {
    guard entry.between.count == 2 else {
      throw Refusal(.invalidPackage, "\(entry.name): between must give two values")
    }
    name = entry.name
    produces = entry.produces
    identity = entry.identity
    variable = entry.variable
    target = entry.target
    between = (entry.between[0], entry.between[1])
    when = entry.when
    status = try DataStatus.decoding(entry.status)
  }
}

/// An operating limit a configuration records.
struct PackageLimit: Sendable {
  let name: String
  let value: Manifest.Scalar
  let unit: String
  let conditions: VariationValues
  let bounds: String?
  let side: String?
  let identities: [String]
  let `where`: [Test]
  let requires: Set<String>
  let excludes: Set<String>
  let sources: [String]
  let ifGiven: Bool

  /// Every modification id it is conditioned on.
  var modifications: Set<String> { requires.union(excludes) }

  init(_ entry: Manifest.Limit) throws(Refusal) {
    name = entry.name
    value = entry.value
    unit = entry.unit
    conditions = entry.conditions ?? [:]
    bounds = entry.bounds
    side = entry.side
    identities = entry.identities ?? []
    self.where = try Test.list(entry.where)
    requires = Set(entry.requires ?? [])
    excludes = Set(entry.excludes ?? [])
    sources = entry.sources
    ifGiven = entry.ifGiven ?? false
  }

  /// Whether the bounded variable's value is on the permitted side of the limit, inclusive.
  func isWithin(_ value: Double, limit: Double) -> Bool {
    side == "maximum" ? value <= limit : value >= limit
  }

  /// Whether the airframe's embodied modifications are those the limit applies to.
  func isEmbodied(_ modifications: Set<String>) -> Bool {
    requires.isSubset(of: modifications) && excludes.isDisjoint(with: modifications)
  }
}

extension DataStatus {
  static func decoding(_ rawValue: String) throws(Refusal) -> Self {
    guard let status = Self(rawValue: rawValue) else {
      throw Refusal(.invalidPackage, "Unknown status \(rawValue.debugDescription)")
    }
    return status
  }
}

/// A sum with Neumaier's compensation, which keeps the error of adding many terms near one rounding.
/// An infinite sum is returned uncompensated.
func compensatedSum(_ values: [Double]) -> Double {
  var sum = 0.0
  var compensation = 0.0
  for value in values {
    let total = sum + value
    compensation += abs(sum) >= abs(value) ? (sum - total) + value : (value - total) + sum
    sum = total
  }
  return sum.isFinite ? sum + compensation : sum
}

extension Double {
  /// The value for messages: whole numbers without a fraction, others as Swift prints them.
  var formatted: String {
    if isFinite, rounded() == self, abs(self) < 1e15 { return String(Int(self)) }
    return description
  }
}
