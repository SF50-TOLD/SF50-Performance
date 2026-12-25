/// What a calculation does beyond an operating limit that bounds it.
public enum LimitPolicy: Sendable, Hashable {
  /// Refuse the figure.
  case refuse

  /// Give the figure and record the limit it lies beyond, or the limit that can't be determined
  /// there. A figure the package gives none of there is refused for that reason.
  case warn
}

/// An operating limit a figure was computed beyond, or couldn't be checked against.
public struct LimitExceedance: Sendable, Hashable {
  /// The limit's name, e.g. `maximum-tailwind`.
  public let name: String

  /// The variable, identity or variation axis the limit bounds, e.g. `tailwind`.
  public let variable: String

  /// How the calculation lies beyond the limit, or why that isn't known.
  public let excess: Excess

  /// The modifications the limit applies only with, sorted.
  public let requires: [String]

  /// The modifications the limit applies only without, sorted.
  public let excludes: [String]

  /// Where the manual states the limit.
  public let sources: [String]

  /// Which values a limit allows of what it bounds.
  public enum Side: String, Sendable, Hashable {
    /// Those up to the limit's number.
    case maximum

    /// Those from the limit's number up.
    case minimum

    /// Those the limit lists of a variation axis.
    case among
  }

  /// How a calculation lies beyond a limit.
  public enum Excess: Sendable, Hashable {
    /// A number beyond the limit's, both in `unit`. The `side` is ``Side/maximum`` or
    /// ``Side/minimum``, and a strict limit excludes its own number.
    case value(Double, limit: Double, unit: String, side: Side, isStrict: Bool)

    /// Values chosen on a variation axis that aren't all among those the limit allows; none is
    /// chosen where the axis is unset.
    case selection(chosen: [String], allowed: [String])

    /// Whether the bounded number lies within the limit isn't known: the limit's own value can't be
    /// determined for the calculation, or only beyond the limits on it, or the bounded identity has
    /// no value there, and the number is nil.
    case undetermined(Double?, reason: String)
  }
}
