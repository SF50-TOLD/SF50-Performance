/// What a calculation does beyond an operating limit that bounds it.
public enum LimitPolicy: Sendable, Hashable {
  /// Refuse the figure, as Data-Extraction's reference evaluator does.
  case refuse

  /// Give the figure and record the limit it lies beyond; a figure that
  /// ``TableReaderPreference/lookup`` or ``TableReaderPreference/preferEquation`` can't give there
  /// for want of data is refused for the limit, as ``refuse`` refuses it.
  case warn
}

/// An operating limit a figure was computed beyond.
public struct LimitExceedance: Sendable, Hashable {
  /// The limit's name, e.g. `maximum-tailwind`.
  public let name: String

  /// The variable the limit bounds, e.g. `tailwind`.
  public let variable: String

  /// The variable's value in the calculation.
  public let value: Double

  /// The limit's value.
  public let limit: Double

  /// The unit of ``value`` and ``limit``.
  public let unit: String

  /// Whether the limit is a `maximum` or a `minimum`, when the package says.
  public let side: String?

  /// The modifications the limit applies only with, sorted.
  public let requires: [String]

  /// The modifications the limit applies only without, sorted.
  public let excludes: [String]

  /// Where the manual states the limit.
  public let sources: [String]
}
