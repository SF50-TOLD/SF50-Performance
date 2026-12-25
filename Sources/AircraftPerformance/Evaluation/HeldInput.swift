/// An input a table was read short of: at its printed edge because the package holds it there, or by
/// its equation where that stops.
public struct HeldInput: Sendable, Hashable {
  /// The table's key.
  public let table: String

  /// The identity the table gives.
  public let identity: Identity

  /// The input held.
  public let variable: Variable

  /// The value the table was to be read for: the calculation's, or what the package's corrections
  /// make of it.
  public let value: Double

  /// The value the table is read at.
  public let heldAt: Double

  /// The side of the printed values ``value`` lies on.
  public let side: Refusal.Side

  /// The calculation's value, where the package's corrections changed it to ``value``.
  public internal(set) var given: Double?
}
