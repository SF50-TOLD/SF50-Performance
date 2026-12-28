/// One correction or combination a value passed through.
public struct Contribution: Sendable, Hashable {
  /// What made the step.
  public let source: Source

  /// The identity corrected or produced.
  public let identity: Identity

  /// The input corrected, for an input correction.
  public let input: Variable?

  /// The step in words: the package's display text, or for an interpolation the printed values it
  /// lies between. A solution has its declaration's name.
  public let label: String

  /// The value before the step: the running value a correction starts from, a combination's first
  /// operand or the one it produces itself, an interpolation's lower end, and for a solution the
  /// value solved. It is nil for a limit that sets none.
  public let before: Double?

  /// The value after the step; nil for a limit that sets none.
  public let after: Double?

  /// The values on the package's axes a correction applies under; empty for any other step.
  public let conditions: Choices

  /// The kind of declaration that made a step, and its name.
  public enum Source: Sendable, Hashable {
    /// A correction, the stage it is applied in, how it changes the value and the input it scales
    /// with, if any.
    case modifier(name: String, stage: Int, operation: Operation, driver: Variable?)

    /// Several values made into one by a rule.
    case combination(name: String, rule: String)

    /// A value read between two others along a variable.
    case interpolation(name: String, variable: Variable)

    /// The input at which another figure takes a given value.
    case solution(name: String)
  }

  /// How a modifier changes a value.
  public enum Operation: String, Sendable {
    /// Adds a share of the value the correction is stated against.
    case fraction

    /// Adds an amount.
    case add

    /// Puts another value in its place.
    case replace

    /// Multiplies it.
    case scale
  }
}

extension Double {
  /// The number, or nil for the infinite one of a limit that sets none.
  var limited: Double? { isFinite ? self : nil }
}
