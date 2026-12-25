/// A name the package reads or produces as a variable, as its `variables` entry declares it.
struct VariableDeclaration: Sendable {
  let role: Role

  /// Every unit the package declares for it; an input has exactly one.
  let units: [String]

  /// The side on which performance worsens, or nil when it has no worse side of its own.
  let worse: WorseSide?

  /// The variable that is the opposite sense of this one.
  let opposes: String?

  /// How a calculation that doesn't give it derives it.
  let derivation: Derivation?

  init(name: String, entry: Manifest.Variable) throws(Refusal) {
    role = entry.role
    units = entry.units
    worse = entry.conservative
    opposes = entry.opposes
    derivation = try entry.derivation.map { derivation throws(Refusal) in
      try Derivation(name: name, entry: derivation)
    }
  }

  /// Who gives a variable its value.
  enum Role: String, Sendable, Decodable {
    /// The user, unless a derivation supplies it.
    case input

    /// A table, modifier, combination or solution.
    case produced

    /// A value only carried between declarations, which is never asked for or shown.
    case carried
  }

  /// A rule that derives a variable from others.
  struct Derivation: Sendable {
    let rule: Rule
    let sources: [String]

    init(name: String, entry: Manifest.Variable.Derivation) throws(Refusal) {
      guard let rule = Rule(rawValue: entry.rule) else {
        throw Refusal(
          .invalidPackage,
          "\(name) is derived by rule \(entry.rule.debugDescription), which this reader doesn't know"
        )
      }
      guard entry.of.count == rule.sourceCount else {
        throw Refusal(
          .invalidPackage,
          "\(name): a \(rule.rawValue) derivation takes \(rule.sourceCount) variables, not \(entry.of.count)"
        )
      }
      self.rule = rule
      sources = entry.of
    }

    enum Rule: String, Sendable {
      case isaDeviation = "isa-deviation"
      case temperature
      case relativeAngle = "relative-angle"
      case headwind, tailwind, crosswind, equal

      var sourceCount: Int { self == .equal ? 1 : 2 }
    }
  }
}

/// The side of a variable's values on which performance worsens.
enum WorseSide: Int, Sendable, Decodable {
  case higher = 1
  case lower = -1

  /// Whether moving toward `side` worsens performance, or `nil` within the printed values.
  func worsens(toward side: Refusal.Side) -> Bool? {
    guard side != .within else { return nil }
    return (side == .above) == (self == .higher)
  }
}

extension PerformancePackage {
  /// Whether a name is that of an input variable, rather than of a value the package computes.
  func isInput(_ name: String) -> Bool { variables[name]?.role == .input }
}
